package com.ripple.server.routes

import com.ripple.server.domain.LoginRequest
import com.ripple.server.domain.RefreshRequest
import com.ripple.server.domain.RegisterRequest
import com.ripple.server.domain.SmsLoginRequest
import com.ripple.server.domain.SmsSendRequest
import com.ripple.server.services.AppServices
import io.ktor.server.application.ApplicationCall
import io.ktor.server.auth.jwt.JWTPrincipal
import io.ktor.server.auth.principal
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.post
import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.UnauthorizedException

/** 从 JWT principal 取当前用户 id;未认证抛 1002。 */
fun ApplicationCall.currentUserId(): Long =
    principal<JWTPrincipal>()?.payload?.getClaim("uid")?.asString()?.toLongOrNull()
        ?: throw UnauthorizedException()

fun Route.authPublicRoutes(services: AppServices) {
    post("/auth/sms/send") {
        val request = call.receive<SmsSendRequest>()
        // TODO(阶段1): 接入短信服务商 + Redis 限流(1/min, 10/day)与验证码存储
        require(request.phone.matches(Regex("^\\+?\\d{6,15}$"))) { "invalid phone number" }
        call.respond(ApiResponse.success(mapOf("sent" to true)))
    }

    post("/auth/sms/login") {
        val request = call.receive<SmsLoginRequest>()
        call.respond(ApiResponse.success(services.authService.smsLogin(request.phone, request.code)))
    }

    post("/auth/register") {
        val request = call.receive<RegisterRequest>()
        call.respond(ApiResponse.success(services.authService.register(request.email, request.password)))
    }

    post("/auth/login") {
        val request = call.receive<LoginRequest>()
        call.respond(ApiResponse.success(services.authService.login(request.identifier, request.password)))
    }

    post("/auth/refresh") {
        val request = call.receive<RefreshRequest>()
        call.respond(ApiResponse.success(services.authService.refresh(request.refreshToken)))
    }
}

fun Route.authProtectedRoutes(services: AppServices) {
    post("/auth/logout") {
        val request = call.receive<RefreshRequest>()
        services.authService.logout(request.refreshToken)
        call.respond(ApiResponse.success(mapOf("ok" to true)))
    }

    get("/auth/me") {
        call.respond(ApiResponse.success(services.userService.profile(call.currentUserId(), null)))
    }
}
