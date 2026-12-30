package com.ripple.server.routes

import com.auth0.jwt.JWT
import com.auth0.jwt.algorithms.Algorithm
import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.CreateConversationRequest
import com.ripple.server.domain.MessageDto
import com.ripple.server.domain.SendMessageRequest
import com.ripple.server.domain.UnauthorizedException
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.post
import io.ktor.server.routing.route
import io.ktor.server.websocket.DefaultWebSocketServerSession
import io.ktor.server.websocket.webSocket
import io.ktor.websocket.Frame
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject

/**
 * 私信路由(阶段 5):
 * - REST:会话列表/创建会话/消息拉取/发送(离线兜底)/已读
 * - WebSocket:/api/v1/ws/chat?token=<accessToken> 实时收发(见 [chatSocketRoutes])
 *   协议:客户端 → {"type":"send","conversationId":"...","content":"..."}
 *        服务端 → {"type":"message","data":{...}} / {"type":"error","data":{"message":"..."}}
 * 多实例部署时推送应经 Redis Pub/Sub(见架构文档 §3.4)。
 */
fun Route.messageRoutes(services: AppServices) {
    route("/conversations") {
        get {
            call.respond(
                ApiResponse.success(services.messageService.listConversations(call.currentUserId(), call.limitParam(30)))
            )
        }
        post {
            val request = call.receive<CreateConversationRequest>()
            val peerId = request.peerId.toLongOrNull()
                ?: throw com.ripple.server.domain.BadRequestException("invalid peerId")
            call.respond(ApiResponse.success(services.messageService.openConversation(call.currentUserId(), peerId)))
        }
    }

    route("/conversations/{id}") {
        // 消息列表与发送:保持阶段 0 契约(/conversations/{id}/messages),避免客户端改动
        get("/messages") {
            val id = call.convId()
            services.messageService.requireMembership(id, call.currentUserId())
            val before = call.request.queryParameters["before"]?.toLongOrNull()
            call.respond(
                ApiResponse.success(services.messageService.listMessages(id, call.currentUserId(), call.limitParam(50), before))
            )
        }
        post("/messages") {
            val id = call.convId()
            val request = call.receive<SendMessageRequest>()
            val message = services.messageService.sendMessage(id, call.currentUserId(), request.contentType, request.content)
            call.respond(ApiResponse.success(message))
        }
        post("/read") {
            val id = call.convId()
            services.messageService.markRead(id, call.currentUserId())
            call.respond(ApiResponse.success(Unit))
        }
    }
}

/**
 * WebSocket 实时通道:独立于 authenticate 块注册(JWT 插件不适合 WS 握手,
 * 鉴权在路由内用查询参数 token 手动完成,见 [authenticateWs])。
 */
fun Route.chatSocketRoutes(services: AppServices) {
    webSocket("/api/v1/ws/chat") {
        val userId = authenticateWs(services, call.request.queryParameters["token"])
        services.chatGateway.register(userId, this)
        runCatching { send(Frame.Text("""{"type":"connected","data":{"userId":"$userId"}}""")) }
        try {
            for (frame in incoming) {
                if (frame is Frame.Text) handleWsFrame(services, userId, this, String(frame.data, Charsets.UTF_8))
            }
        } catch (_: Exception) {
            // 连接断开(含客户端关闭/异常),统一在 finally 清理
        } finally {
            services.chatGateway.unregister(userId, this)
        }
    }
}

/** Ktor 3:路径参数经 call.parameters 读取。 */
private fun io.ktor.server.application.ApplicationCall.convId(): Long =
    parameters["id"]?.toLongOrNull()
        ?: throw com.ripple.server.domain.BadRequestException("invalid conversation id")

/** 处理一条客户端 WebSocket 帧:目前仅支持 send 与 ping。 */
private suspend fun handleWsFrame(
    services: AppServices,
    userId: Long,
    session: DefaultWebSocketServerSession,
    text: String,
) {
    runCatching {
        val obj = wsJson.parseToJsonElement(text).jsonObject
        when (obj.str("type")) {
            "send" -> {
                val cid = obj.str("conversationId")?.toLongOrNull()
                val content = obj.str("content").orEmpty()
                val ctype = obj.str("contentType") ?: "text"
                if (cid == null || content.isBlank()) throw IllegalArgumentException("bad frame")
                val message = services.messageService.sendMessage(cid, userId, ctype, content)
                // 回显给发送方的其他在线会话(多端同步);客户端按消息 id 去重
                services.chatGateway.pushEcho(userId, message)
            }
            "ping" -> session.send(Frame.Text("""{"type":"pong"}"""))
            else -> throw IllegalArgumentException("unknown frame type")
        }
    }.onFailure { e ->
        val msg = (e.message ?: "error").replace("\"", "'")
        runCatching { session.send(Frame.Text("""{"type":"error","data":{"message":"$msg"}}""")) }
    }
}

internal val wsJson = Json { ignoreUnknownKeys = true }

internal fun JsonObject.str(key: String): String? =
    (this[key] as? JsonPrimitive)?.contentOrNull

internal val JsonPrimitive.contentOrNull: String?
    get() = if (isString) content else toString()

/** WebSocket 握手鉴权:查询参数 token(JWT access token),失败抛异常由调用方断开。 */
internal fun authenticateWs(services: AppServices, token: String?): Long {
    if (token.isNullOrBlank()) throw UnauthorizedException("missing token")
    return runCatching {
        val config = services.appConfig
        val verifier = JWT.require(Algorithm.HMAC256(config.jwtSecret)).withIssuer(config.jwtIssuer).build()
        val payload = verifier.verify(token)
        val typ = payload.getClaim("typ").asString()
        val uid = payload.getClaim("uid").asString()
        if (typ != "access" || uid.isNullOrBlank()) throw UnauthorizedException("invalid token")
        uid.toLong()
    }.getOrElse { throw UnauthorizedException("invalid token") }
}