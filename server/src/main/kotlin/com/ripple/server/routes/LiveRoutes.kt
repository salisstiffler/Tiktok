package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.CreateLiveRequest
import com.ripple.server.domain.LiveChatSendRequest
import com.ripple.server.domain.LiveEventRequest
import com.ripple.server.domain.UnauthorizedException
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.post
import io.ktor.server.websocket.DefaultWebSocketServerSession
import io.ktor.server.websocket.webSocket
import io.ktor.websocket.Frame
import io.ktor.websocket.close
import kotlinx.serialization.json.jsonObject

/**
 * 直播路由(阶段 6 信令;阶段 9 接入 SRS 推拉流;阶段 6b 弹幕):
 * - GET  /live/squares:直播广场(进行中的直播,streaming 标记来自 SRS)
 * - POST /live:开播(返回 streamKey + RTMP 推流地址,主播用 OBS/ffmpeg 推流)
 * - GET  /live/{id}:直播间详情 + 进入计数(playUrl 为 HLS 拉流地址)
 * - GET  /live/{id}/messages:弹幕历史(REST 兜底;实时走 /ws/live)
 * - POST /live/{id}/events:直播间互动事件(like/gift 计数)
 * - POST /live/{id}/end:下播(仅主播;同时广播 live-ended 给弹幕房间)
 * TODO(生产): 拉流鉴权(防链接盗用)、Redis 在线状态、直播回放。
 */
fun Route.liveRoutes(services: AppServices) {
    get("/live/squares") {
        call.respond(ApiResponse.success(services.liveService.squares(call.limitParam(30))))
    }

    post("/live") {
        val request = call.receive<CreateLiveRequest>()
        call.respond(ApiResponse.success(services.liveService.create(call.currentUserId(), request)))
    }

    get("/live/{id}") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid live id")
        // 进入直播间:在线计数 +1(观众视角);主播详情也经此路径。
        // ?refresh=1 为轮询刷新:只读详情与人数,不重复计数。
        val refresh = call.request.queryParameters["refresh"] == "1"
        val viewers = if (refresh) {
            services.liveService.viewerCount(id)
        } else {
            services.liveService.join(id)
        }
        val dto = services.liveService.detail(id, call.currentUserId())
        call.respond(ApiResponse.success(com.ripple.server.domain.LiveDetailDto(dto, viewers)))
    }

    get("/live/{id}/messages") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid live id")
        // 弹幕历史(REST 兜底):实时弹幕走 /api/v1/ws/live;历史仅内存最近 50 条。
        val limit = call.limitParam(50, 200)
        call.respond(ApiResponse.success(services.liveService.chatHistory(id, limit)))
    }

    post("/live/{id}/messages") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid live id")
        // 弹幕发送(REST 兜底):WS 不可用时使用;成功即广播,发送方按 id 去重。
        val request = call.receive<LiveChatSendRequest>()
        val message = services.liveService.sendChat(id, call.currentUserId(), request.content)
        call.respond(ApiResponse.success(message))
    }

    post("/live/{id}/events") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid live id")
        val request = call.receive<LiveEventRequest>()
        val viewers = services.liveService.event(id, call.currentUserId(), request)
        call.respond(ApiResponse.success(mapOf("viewers" to viewers)))
    }

    post("/live/{id}/end") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid live id")
        // 下播同时关闭弹幕房间:广播 live-ended 并断开全部 WS 连接(阶段 6b)。
        services.liveService.endWithChatClose(id, call.currentUserId())
        call.respond(ApiResponse.success(Unit))
    }
}

/**
 * 直播弹幕 WebSocket(阶段 6b):独立于 authenticate 块注册(同私信 WS,见 [chatSocketRoutes])。
 * - 连接:`ws(s)://<host>/api/v1/ws/live?token=<accessToken>&liveId=<id>`
 * - 客户端 → `{"type":"chat","content":"..."}` / `{"type":"ping"}`
 * - 服务端 → `{"type":"connected","liveId":"...","history":[...]}`(入房即发最近 50 条)
 *            `{"type":"chat","data":{...}}`(广播)/ `{"type":"error","data":{"message":"..."}}`
 *            `{"type":"live-ended"}`(主播下播,随后服务端关闭连接)
 * 多实例部署时广播应经 Redis Pub/Sub(见架构文档 §3.4)。
 */
fun Route.liveChatSocketRoutes(services: AppServices) {
    webSocket("/api/v1/ws/live") {
        val userId = authenticateWs(services, call.request.queryParameters["token"])
        val liveId = call.request.queryParameters["liveId"]?.toLongOrNull()
        if (liveId == null) {
            runCatching { send(Frame.Text("""{"type":"error","data":{"message":"invalid liveId"}}""")) }
            close()
            return@webSocket
        }
        val joined = runCatching { services.liveService.requireLiving(liveId) }.isSuccess
        if (!joined) {
            runCatching { send(Frame.Text("""{"type":"error","data":{"message":"live not available"}}""")) }
            close()
            return@webSocket
        }
        services.liveChatGateway.register(liveId, this)
        runCatching {
            send(Frame.Text("""{"type":"connected","liveId":"$liveId","history":${services.liveChatGateway.historyJson(liveId)}}"""))
        }
        try {
            for (frame in incoming) {
                if (frame is Frame.Text) {
                    handleLiveChatFrame(services, userId, liveId, this, String(frame.data, Charsets.UTF_8))
                }
            }
        } catch (_: Exception) {
            // 连接断开(含客户端关闭/异常),统一在 finally 清理
        } finally {
            services.liveChatGateway.unregister(liveId, this)
        }
    }
}

/** 处理一条弹幕 WebSocket 帧:chat(广播)与 ping(心跳)。错误经 error 帧回给发送方。 */
private suspend fun handleLiveChatFrame(
    services: AppServices,
    userId: Long,
    liveId: Long,
    session: DefaultWebSocketServerSession,
    text: String,
) {
    runCatching {
        val obj = wsJson.parseToJsonElement(text).jsonObject
        when (obj.str("type")) {
            "chat" -> services.liveService.sendChat(liveId, userId, obj.str("content").orEmpty())
            "ping" -> session.send(Frame.Text("""{"type":"pong"}"""))
            else -> throw IllegalArgumentException("unknown frame type")
        }
    }.onFailure { e ->
        val msg = (e.message ?: "error").replace("\"", "'")
        runCatching { session.send(Frame.Text("""{"type":"error","data":{"message":"$msg"}}""")) }
    }
}