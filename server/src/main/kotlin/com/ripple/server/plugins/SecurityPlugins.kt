package com.ripple.server.plugins

import com.auth0.jwt.JWT
import com.auth0.jwt.algorithms.Algorithm
import com.ripple.server.config.AppConfig
import com.ripple.server.domain.ApiResponse
import com.ripple.server.services.AppServices
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.server.application.Application
import io.ktor.server.application.install
import io.ktor.server.auth.Authentication
import io.ktor.server.auth.jwt.JWTPrincipal
import io.ktor.server.auth.jwt.jwt
import io.ktor.server.response.respond

const val JWT_REALM = "auth-jwt"

/**
 * JWT 认证:access token(typ=access)走 auth-jwt realm。
 * 封禁校验(阶段 7d):每个已认证请求查一次 users.status——被封用户立即 403/2002,
 * 已签发的 access token 无需等待过期即失效;规模化后可用 Redis 缓存降查询开销。
 */
fun Application.configureSecurity(config: AppConfig, services: AppServices) {
    val algorithm = Algorithm.HMAC256(config.jwtSecret)
    val verifier = JWT.require(algorithm).withIssuer(config.jwtIssuer).build()

    install(Authentication) {
        jwt(JWT_REALM) {
            verifier(verifier)
            validate { credentials ->
                val typ = credentials.payload.getClaim("typ").asString()
                val uid = credentials.payload.getClaim("uid").asString()
                val uidLong = uid?.toLongOrNull()
                if (typ == "access" && uidLong != null && !services.userRepository.isBanned(uidLong)) {
                    JWTPrincipal(credentials.payload)
                } else {
                    null
                }
            }
            challenge { _, _ ->
                // 区分"未登录"与"已被封禁":手动验签后查封禁状态
                val header = call.request.headers[HttpHeaders.Authorization]
                val banned = header?.removePrefix("Bearer ")?.takeIf { it.isNotBlank() }?.let { token ->
                    runCatching {
                        val payload = verifier.verify(token)
                        val uid = payload.getClaim("uid").asString()?.toLongOrNull()
                        val typ = payload.getClaim("typ").asString()
                        uid != null && typ == "access" && services.userRepository.isBanned(uid)
                    }.getOrDefault(false)
                } ?: false
                if (banned) {
                    call.respond(
                        HttpStatusCode.Forbidden,
                        ApiResponse.error(2002, "account banned"),
                    )
                } else {
                    call.respond(
                        HttpStatusCode.Unauthorized,
                        ApiResponse.error(1002, "unauthenticated"),
                    )
                }
            }
        }
    }
}
