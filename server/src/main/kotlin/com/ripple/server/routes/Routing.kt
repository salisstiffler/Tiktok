package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.plugins.JWT_REALM
import com.ripple.server.services.AppServices
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.server.application.Application
import io.ktor.server.application.call
import io.ktor.server.auth.authenticate
import io.ktor.server.response.respond
import io.ktor.server.response.respondText
import io.ktor.server.routing.Route
import io.ktor.server.routing.get
import io.ktor.server.routing.options
import io.ktor.server.routing.route
import io.ktor.server.routing.routing

fun Application.configureRouting(services: AppServices) {
    routing {
        // Ktor 3 的 CORS 插件对 PUT/DELETE 等方法的预检(OPTIONS)存在缺陷:
        // 即使目标路由存在也直接回 403(3.0.3 与 3.2.5 均已实测复现)。
        // 在路由层统一应答预检:回显 Origin、放行请求方法与头;
        // 真实请求(非预检)的 CORS 响应头仍由 CORS 插件补充。
        options("{...}") {
            val origin = call.request.headers[HttpHeaders.Origin]
            val requestedMethod = call.request.headers["Access-Control-Request-Method"]
            if (origin.isNullOrBlank() || requestedMethod.isNullOrBlank()) {
                // 非浏览器预检的普通 OPTIONS 请求:按未匹配处理
                call.respondText("", status = HttpStatusCode.NotFound)
                return@options
            }
            call.response.headers.append(HttpHeaders.AccessControlAllowOrigin, origin)
            call.response.headers.append(HttpHeaders.Vary, HttpHeaders.Origin)
            call.response.headers.append("Access-Control-Allow-Methods", requestedMethod)
            val requestedHeaders = call.request.headers["Access-Control-Request-Headers"]
            call.response.headers.append(
                HttpHeaders.AccessControlAllowHeaders,
                requestedHeaders ?: "content-type,authorization",
            )
            call.response.headers.append("Access-Control-Max-Age", "86400")
            call.respondText("", status = HttpStatusCode.OK)
        }

        // 健康检查(公开,负载均衡/编排探活)
        get("/health") {
            call.respond(ApiResponse.success(mapOf("status" to "ok", "version" to "0.1.0")))
        }

        // 媒体代理(公开;S3 流式转发,支持 Range)。生产环境应换 CDN/预签名 GET。
        mediaRoutes(services)

        route("/api/v1") {
            // ---- 公开 ----
            authPublicRoutes(services)
            adminRoutes(services, services.appConfig) // 阶段 7d:管理端(X-Admin-Key 鉴权,不走 JWT)
            commerceRoutes(services)                  // 阶段 9:电商/广告(公开只读框架)
            get("/feed/trending") {
                val limit = call.limitParam()
                val cursor = call.cursorParam()
                call.respond(ApiResponse.success(services.feedService.trending(limit, cursor)))
            }

            // ---- 需要登录 ----
            authenticate(JWT_REALM) {
                authProtectedRoutes(services)
                userRoutes(services)
                videoRoutes(services)
                feedRoutes(services)
                interactionRoutes(services)
                searchRoutes(services)      // 阶段 4:搜索与话题
                messageRoutes(services)     // 阶段 5:私信 REST
                mediaUploadRoutes(services) // 阶段 5b:私信图片上传
                liveRoutes(services)        // 阶段 6:直播(开发模式)
                giftRoutes(services)        // 阶段 6c:礼物与钱包
                notificationRoutes(services) // 阶段 7:通知
                deviceRoutes(services)       // 阶段 8b:推送设备
                eventRoutes(services)        // 阶段 8c:行为埋点
                clientMetricsRoutes(services) // 阶段 8 · L166:客户端体验指标上报(APM)
            }
        }

        // 阶段 5:私信 WebSocket(独立鉴权:查询参数 token,不走 JWT 插件)
        chatSocketRoutes(services)
        // 阶段 6b:直播弹幕 WebSocket(同独立鉴权:/api/v1/ws/live?token=***)
        liveChatSocketRoutes(services)
    }
}

internal fun io.ktor.server.application.ApplicationCall.limitParam(default: Int = 20, max: Int = 50): Int =
    request.queryParameters["limit"]?.toIntOrNull()?.coerceIn(1, max) ?: default

fun io.ktor.server.application.ApplicationCall.cursorParam(): String? =
    request.queryParameters["cursor"]?.takeIf { it.isNotBlank() }
