package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.DeviceDto
import com.ripple.server.domain.RegisterDeviceRequest
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.delete
import io.ktor.server.routing.get
import io.ktor.server.routing.post

/**
 * 推送设备路由(阶段 8b):
 * - POST /devices/register:注册/刷新设备令牌(platform: android|ios|web)
 * - GET /devices:当前用户的设备列表
 * - DELETE /devices/{id}:注销设备
 *
 * 令牌由客户端 Firebase Messaging / APNs 获取后上报;
 * 服务端仅存储与分发(见 PushDispatcher),不做令牌合法性校验(生产应校验 FCM 注册响应)。
 */
fun Route.deviceRoutes(services: AppServices) {
    post("/devices/register") {
        val request = call.receive<RegisterDeviceRequest>()
        val platform = request.platform.trim().lowercase()
        if (platform !in setOf("android", "ios", "web")) {
            throw BadRequestException("platform must be android|ios|web")
        }
        val token = request.pushToken.trim()
        if (token.isEmpty() || token.length > 512) {
            throw BadRequestException("pushToken invalid")
        }
        val row = services.deviceRepository.upsert(call.currentUserId(), platform, token)
        call.respond(
            ApiResponse.success(
                DeviceDto(
                    id = row.id.toString(),
                    platform = row.platform,
                    createdAt = row.createdAt,
                    updatedAt = row.updatedAt,
                ),
            ),
        )
    }

    get("/devices") {
        val items = services.deviceRepository.listForUser(call.currentUserId()).map {
            DeviceDto(
                id = it.id.toString(),
                platform = it.platform,
                createdAt = it.createdAt,
                updatedAt = it.updatedAt,
            )
        }
        call.respond(ApiResponse.success(items))
    }

    delete("/devices/{id}") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw BadRequestException("invalid device id")
        val deleted = services.deviceRepository.delete(call.currentUserId(), id)
        if (!deleted) {
            throw com.ripple.server.domain.NotFoundException("device not found")
        }
        call.respond(ApiResponse.success(Unit))
    }
}