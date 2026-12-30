package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.FeedEventBatchRequest
import com.ripple.server.domain.FeedEventBatchResponse
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.post

/**
 * 行为埋点路由(阶段 8c):
 * - POST /feed/events:批量上报观看事件(view/finish),按 用户+视频+类型 幂等。
 *
 * like/comment/favorite/follow/share 等交互事件由服务端在对应接口内自动写入,
 * 客户端无需重复上报。埋点失败不影响交互主流程(调用方 runCatching 兜底)。
 */
fun Route.eventRoutes(services: AppServices) {
    post("/feed/events") {
        val request = call.receive<FeedEventBatchRequest>()
        if (request.events.isEmpty() || request.events.size > 20) {
            throw BadRequestException("events must contain 1-20 items")
        }
        val userId = call.currentUserId()

        // 校验 videoId 合法且存在(防垃圾数据污染 CF 矩阵)
        val videoIds = request.events.mapNotNull { it.videoId.toLongOrNull() }
        if (videoIds.any { it <= 0 }) throw BadRequestException("invalid videoId")
        val existing = services.videoRepository.existingIds(videoIds.toSet())

        var accepted = 0
        for (e in request.events) {
            val vid = e.videoId.toLongOrNull() ?: continue
            if (vid !in existing) continue
            val type = e.type.trim().lowercase()
            if (type !in setOf("view", "finish")) continue
            val progress = e.progress ?: 0.0
            if (progress < 0.0 || progress > 1.0) continue
            val dwell = e.dwellMs ?: 0L
            if (dwell < 0) continue
            val weight = if (type == "finish") 2.0 else 1.0
            if (services.eventRepository.recordOnce(userId, vid, type, weight)) accepted++
        }
        call.respond(ApiResponse.success(FeedEventBatchResponse(accepted = accepted)))
    }
}