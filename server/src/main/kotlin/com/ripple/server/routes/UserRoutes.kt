package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.UpdateProfileRequest
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.delete
import io.ktor.server.routing.get
import io.ktor.server.routing.patch
import io.ktor.server.routing.post

/** Ktor 3:路径参数经 call.parameters 读取(与查询参数合并)。 */
private fun io.ktor.server.application.ApplicationCall.userPathId(): Long =
    parameters["id"]?.toLongOrNull() ?: throw BadRequestException("invalid user id")

fun Route.userRoutes(services: AppServices) {
    get("/users/me") {
        call.respond(ApiResponse.success(services.userService.profile(call.currentUserId(), null)))
    }

    // 阶段 7e:数据导出(个人信息可携带权;同步 JSON,限量见 DataExportService)
    get("/users/me/export") {
        call.respond(ApiResponse.success(services.dataExportService.export(call.currentUserId())))
    }

    // 阶段 7f:青少年模式开关(enable 设 4 位 PIN;disable 校验 PIN)
    post("/users/me/teen-mode") {
        val request = call.receive<com.ripple.server.domain.TeenModeRequest>()
        val enabled = services.teenModeService.toggle(call.currentUserId(), request.action, request.pin)
        call.respond(ApiResponse.success(mapOf("teenMode" to enabled.toString())))
    }

    patch("/users/me") {
        val request = call.receive<UpdateProfileRequest>()
        services.userService.updateProfile(call.currentUserId(), request)
        call.respond(ApiResponse.success(services.userService.profile(call.currentUserId(), null)))
    }

    get("/users/{id}") {
        val id = call.userPathId()
        val viewerId = runCatching { call.currentUserId() }.getOrNull()
        call.respond(ApiResponse.success(services.userService.profile(id, viewerId)))
    }

    get("/users/{id}/videos") {
        val id = call.userPathId()
        val viewerId = runCatching { call.currentUserId() }.getOrNull()
        call.respond(ApiResponse.success(services.userService.videosOf(id, viewerId, call.limitParam())))
    }

    post("/users/{id}/follow") {
        services.userService.follow(call.currentUserId(), call.userPathId())
        call.respond(ApiResponse.success(mapOf("isFollowed" to true)))
    }

    delete("/users/{id}/follow") {
        services.userService.unfollow(call.currentUserId(), call.userPathId())
        call.respond(ApiResponse.success(mapOf("isFollowed" to false)))
    }

    get("/users/{id}/followers") {
        call.respond(ApiResponse.success(services.userService.followers(call.userPathId(), call.limitParam())))
    }

    get("/users/{id}/following") {
        call.respond(ApiResponse.success(services.userService.following(call.userPathId(), call.limitParam())))
    }

    // ---------- 阶段 7b:拉黑 ----------

    get("/users/me/blocks") {
        call.respond(ApiResponse.success(services.userService.listBlocked(call.currentUserId(), call.limitParam())))
    }

    // 阶段 7c:拉了我的用户列表
    get("/users/me/blocked-me") {
        call.respond(ApiResponse.success(services.userService.listBlockedMe(call.currentUserId(), call.limitParam())))
    }

    post("/users/{id}/block") {
        services.userService.block(call.currentUserId(), call.userPathId())
        call.respond(ApiResponse.success(mapOf("isBlocked" to true)))
    }

    delete("/users/{id}/block") {
        services.userService.unblock(call.currentUserId(), call.userPathId())
        call.respond(ApiResponse.success(mapOf("isBlocked" to false)))
    }
}