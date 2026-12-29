package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.CreateLiveRequest
import com.ripple.server.domain.LiveEventRequest
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.post

/**
 * 直播路由(阶段 6,开发模式占位):
 * - GET  /live/squares:直播广场(进行中的直播)
 * - POST /live:开播(返回 streamKey/推流地址,真实推拉流服务接入见架构文档 §3.6)
 * - GET  /live/{id}:直播间详情 + 进入计数
 * - POST /live/{id}/events:直播间互动事件(like/gift 计数)
 * - POST /live/{id}/end:下播(仅主播)
 * TODO(生产): SRS/nginx-rtmp 推拉流、Redis 在线状态、鉴权拉流地址。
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
        // 进入直播间:在线计数 +1(观众视角);主播详情也经此路径
        val viewers = services.liveService.join(id)
        val dto = services.liveService.detail(id)
        call.respond(ApiResponse.success(com.ripple.server.domain.LiveDetailDto(dto, viewers)))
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
        services.liveService.end(id, call.currentUserId())
        call.respond(ApiResponse.success(Unit))
    }
}