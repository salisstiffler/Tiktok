package com.ripple.server.plugins

import com.auth0.jwt.JWT
import com.auth0.jwt.algorithms.Algorithm
import com.ripple.server.config.AppConfig
import com.ripple.server.domain.ApiResponse
import io.ktor.http.HttpStatusCode
import io.ktor.server.application.Application
import io.ktor.server.application.install
import io.ktor.server.auth.Authentication
import io.ktor.server.auth.jwt.JWTPrincipal
import io.ktor.server.auth.jwt.jwt
import io.ktor.server.response.respond

const val JWT_REALM = "auth-jwt"

/** JWT 认证:access token(typ=access)走 auth-jwt realm。 */
fun Application.configureSecurity(config: AppConfig) {
    val algorithm = Algorithm.HMAC256(config.jwtSecret)

    install(Authentication) {
        jwt(JWT_REALM) {
            verifier(JWT.require(algorithm).withIssuer(config.jwtIssuer).build())
            validate { credentials ->
                val typ = credentials.payload.getClaim("typ").asString()
                val uid = credentials.payload.getClaim("uid").asString()
                if (typ == "access" && !uid.isNullOrBlank()) {
                    JWTPrincipal(credentials.payload)
                } else {
                    null
                }
            }
            challenge { _, _ ->
                call.respond(
                    HttpStatusCode.Unauthorized,
                    ApiResponse.error(1002, "unauthenticated"),
                )
            }
        }
    }
}
