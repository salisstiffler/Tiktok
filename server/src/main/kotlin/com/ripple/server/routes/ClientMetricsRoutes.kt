package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.services.ClientMetricBatchRequest
import com.ripple.server.services.ClientMetricBatchResponse
import com.ripple.server.services.AppServices
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.post

/**
 * 客户端体验指标上报(阶段 8 · L166 闭环):
 * - POST /metrics/client:批量上报首帧/冷启动等时延样本(需登录)。
 *
 * 校验:批次 1-50 条;单条类型白名单(first_frame/cold_start/stall/app_launch)、
 * 值 0..600000ms,非法单条跳过(不计入 accepted),空批次/超量批次 400。
 * 样本进内存收集器,聚合分位数经 GET /admin/metrics 的 clientPerformance 组暴露。
 */
fun Route.clientMetricsRoutes(services: AppServices) {
    post("/metrics/client") {
        val request = call.receive<ClientMetricBatchRequest>()
        if (request.events.isEmpty() || request.events.size > 50) {
            throw BadRequestException("events must contain 1-50 items")
        }
        var accepted = 0
        for (e in request.events) {
            if (services.clientMetricsCollector.record(e.type.trim().lowercase(), e.value)) accepted++
        }
        call.respond(ApiResponse.success(ClientMetricBatchResponse(accepted = accepted)))
    }
}