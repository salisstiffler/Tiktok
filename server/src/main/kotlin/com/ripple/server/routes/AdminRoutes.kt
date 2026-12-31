package com.ripple.server.routes

import com.ripple.server.config.AppConfig
import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BanRequest
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.ForbiddenException
import com.ripple.server.services.AppServices
import io.ktor.server.application.ApplicationCall
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.post
import io.ktor.server.routing.route

/**
 * 管理端(阶段 7d):账号封禁/解封。
 * 鉴权:请求头 `X-Admin-Key` 必须与服务端 ADMIN_API_KEY 一致(留空则整体禁用);
 * 生产环境必须覆盖默认开发密钥,并建议用网络层(IP 白名单/内网)进一步限制该端点。
 */
fun Route.adminRoutes(services: AppServices, config: AppConfig) {
    route("/admin") {
        post("/users/{id}/ban") {
            requireAdminKey(call, config)
            val id = call.longPathParam("id")
            val request = call.receive<BanRequest>()
            call.respond(ApiResponse.success(services.adminService.ban(id, request.reason)))
        }

        post("/users/{id}/unban") {
            requireAdminKey(call, config)
            val id = call.longPathParam("id")
            call.respond(ApiResponse.success(services.adminService.unban(id)))
        }
    }
}

private suspend fun requireAdminKey(call: ApplicationCall, config: AppConfig) {
    val expected = config.adminApiKey
    if (expected.isBlank()) throw ForbiddenException("admin access disabled")
    val provided = call.request.headers["X-Admin-Key"]
    if (provided.isNullOrBlank() || provided != expected) throw ForbiddenException("invalid admin key")
}

private fun ApplicationCall.longPathParam(name: String): Long =
    parameters[name]?.toLongOrNull() ?: throw BadRequestException("invalid $name")