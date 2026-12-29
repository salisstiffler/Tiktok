package com.ripple.server.plugins

import com.ripple.server.domain.ApiResponse
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.serialization.kotlinx.json.json
import io.ktor.server.application.Application
import io.ktor.server.application.install
import io.ktor.server.plugins.calllogging.CallLogging
import io.ktor.server.plugins.compression.Compression
import io.ktor.server.plugins.contentnegotiation.ContentNegotiation
import io.ktor.server.plugins.defaultheaders.DefaultHeaders
import io.ktor.server.plugins.statuspages.StatusPages
import io.ktor.server.websocket.WebSockets
import io.ktor.server.response.respond
import com.ripple.server.domain.ApiException
import kotlinx.serialization.json.Json

/** HTTP 基础插件:序列化、CORS、压缩、日志、统一错误处理。 */
fun Application.configureHttpPlugins() {
    // CORS:Ktor 3 的 CORS 插件对 PUT/DELETE 预检(OPTIONS)存在缺陷——即使目标路由存在
    // 也直接回 403(3.0.3 与 3.2.5 均已实测复现),故不再使用该插件,改为等价的手动方案:
    //   1) 真实请求:这里的静态 Access-Control-Allow-Origin: *(与原 anyHost() 通配配置等价);
    //   2) 预检请求:由 Routing.kt 的 options("{...}") 路由统一应答。
    // TODO(生产): 改为域名白名单,勿用通配。
    install(DefaultHeaders) {
        header(HttpHeaders.AccessControlAllowOrigin, "*")
    }

    install(CallLogging)

    install(Compression)

    // 阶段 5:WebSocket(私信实时通道 /ws/chat,鉴权在路由层用 token 查询参数完成)
    install(WebSockets) {
        pingPeriodMillis = 30_000
        timeoutMillis = 90_000
    }

    install(ContentNegotiation) {
        json(
            Json {
                ignoreUnknownKeys = true
                encodeDefaults = true
                explicitNulls = false
            }
        )
    }

    install(StatusPages) {
        exception<ApiException> { call, cause ->
            if (!call.response.isCommitted) {
                call.respond(cause.httpStatus, ApiResponse.error(cause.code, cause.message))
            }
        }
        // Ktor 原生异常(如请求体反序列化失败)→ 400,不再落入 5000
        exception<io.ktor.server.plugins.BadRequestException> { call, cause ->
            call.application.environment.log.warn("Bad request in ${call.request.local.uri}: ${cause.message}", cause)
            if (!call.response.isCommitted) {
                call.respond(HttpStatusCode.BadRequest, ApiResponse.error(1001, "invalid request body"))
            }
        }
        // 服务层参数校验(require)→ 400 业务错误,而非 500
        exception<IllegalArgumentException> { call, cause ->
            if (!call.response.isCommitted) {
                call.respond(HttpStatusCode.BadRequest, ApiResponse.error(1001, cause.message ?: "invalid request"))
            }
        }
        exception<Throwable> { call, cause ->
            call.application.environment.log.error("Unhandled exception in ${call.request.local.uri}", cause)
            if (!call.response.isCommitted) {
                call.respond(
                    HttpStatusCode.InternalServerError,
                    ApiResponse.error(5000, "internal server error"),
                )
            }
        }
    }
}
