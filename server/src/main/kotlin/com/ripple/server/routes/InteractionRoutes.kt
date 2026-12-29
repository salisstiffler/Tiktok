package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.CreateCommentRequest
import com.ripple.server.domain.ReportRequest
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.delete
import io.ktor.server.routing.get
import io.ktor.server.routing.post

/** Ktor 3:路径参数经 call.parameters 读取(与查询参数合并)。 */
private fun io.ktor.server.application.ApplicationCall.commentPathId(): Long =
    parameters["id"]?.toLongOrNull()
        ?: throw com.ripple.server.domain.BadRequestException("invalid comment id")

fun Route.interactionRoutes(services: AppServices) {
    // ---- 点赞 ----
    post("/videos/{id}/like") {
        val count = services.interactionService.likeVideo(call.currentUserId(), call.videoPathId())
        call.respond(ApiResponse.success(mapOf("likeCount" to count)))
    }
    delete("/videos/{id}/like") {
        val count = services.interactionService.unlikeVideo(call.currentUserId(), call.videoPathId())
        call.respond(ApiResponse.success(mapOf("likeCount" to count)))
    }

    // ---- 收藏 ----
    post("/videos/{id}/favorite") {
        val count = services.interactionService.favorite(call.currentUserId(), call.videoPathId())
        call.respond(ApiResponse.success(mapOf("favoriteCount" to count)))
    }
    delete("/videos/{id}/favorite") {
        val count = services.interactionService.unfavorite(call.currentUserId(), call.videoPathId())
        call.respond(ApiResponse.success(mapOf("favoriteCount" to count)))
    }

    // ---- 评论 ----
    get("/videos/{id}/comments") {
        val limit = call.limitParam()
        val cursor = call.cursorParam()
        call.respond(ApiResponse.success(services.interactionService.listComments(call.videoPathId(), limit, cursor)))
    }
    post("/videos/{id}/comments") {
        val request = call.receive<CreateCommentRequest>()
        val parentId = request.parentId?.toLongOrNull()
        call.respond(
            ApiResponse.success(
                services.interactionService.createComment(
                    userId = call.currentUserId(),
                    videoId = call.videoPathId(),
                    content = request.content,
                    parentId = parentId,
                )
            )
        )
    }
    delete("/comments/{id}") {
        services.interactionService.deleteComment(call.currentUserId(), call.commentPathId())
        call.respond(ApiResponse.success(mapOf("ok" to true)))
    }
    post("/comments/{id}/like") {
        val count = services.interactionService.likeComment(call.currentUserId(), call.commentPathId())
        call.respond(ApiResponse.success(mapOf("likeCount" to count)))
    }

    // ---- 举报 ----
    post("/reports") {
        val request = call.receive<ReportRequest>()
        val targetId = request.targetId.toLongOrNull()
            ?: throw com.ripple.server.domain.BadRequestException("invalid target id")
        services.interactionService.report(call.currentUserId(), request.targetType, targetId, request.reason)
        call.respond(ApiResponse.success(mapOf("ok" to true)))
    }
}