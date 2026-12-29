package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.services.AppServices
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.post

/**
 * 通知路由(阶段 7):
 * - GET /notifications:通知列表(游标分页,type 可选 like|comment|follow|system)
 * - GET /notifications/unread-count:未读数(客户端角标轮询;生产改推送)
 * - POST /notifications/{id}/read:单条已读
 * - POST /notifications/read-all:全部已读
 * TODO(生产): APNs/FCM 推送接入,见 docs/03-roadmap.md 阶段 7。
 */
fun Route.notificationRoutes(services: AppServices) {
    get("/notifications") {
        val type = call.request.queryParameters["type"]?.trim()?.takeIf { it.isNotEmpty() }
        val userId = call.currentUserId()
        val page = services.notificationService.list(userId, call.limitParam(), call.cursorParam())
        // 类型过滤在内存中完成(单用户通知量有限;量大后改仓库层过滤)
        val items = if (type == null) page.items else page.items.filter { it.type == type }
        call.respond(ApiResponse.success(com.ripple.server.domain.PageDto(items, page.nextCursor)))
    }

    get("/notifications/unread-count") {
        call.respond(ApiResponse.success(mapOf("count" to services.notificationService.unreadCount(call.currentUserId()))))
    }

    post("/notifications/{id}/read") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid notification id")
        services.notificationService.markRead(call.currentUserId(), id)
        call.respond(ApiResponse.success(Unit))
    }

    post("/notifications/read-all") {
        services.notificationService.markAllRead(call.currentUserId())
        call.respond(ApiResponse.success(Unit))
    }
}