package com.ripple.server.routes

import com.ripple.server.domain.ApiResponse
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.NotFoundException
import com.ripple.server.services.AppServices
import io.ktor.server.response.respond
import io.ktor.server.routing.Route
import io.ktor.server.routing.get

/**
 * 电商/广告路由(阶段 9 框架预留,公开只读):
 * - GET /products:商品目录(?category= 过滤,?limit= 分页)
 * - GET /products/{id}:商品详情
 * - GET /ads:广告投放(?placement=feed|profile|live,?limit=)
 * TODO(生产): 卖家入驻/商品管理、购物车/订单/结算、广告竞价/频控、feed 广告注入与商品卡片挂载。
 */
fun Route.commerceRoutes(services: AppServices) {
    get("/products") {
        val category = call.request.queryParameters["category"]?.takeIf { it.isNotBlank() }
        val limit = call.limitParam()
        call.respond(ApiResponse.success(services.commerceService.listProducts(category, limit)))
    }

    get("/products/{id}") {
        val id = call.parameters["id"]?.toLongOrNull()
            ?: throw BadRequestException("invalid product id")
        val product = services.commerceService.findProduct(id)
            ?: throw NotFoundException("product not found")
        call.respond(ApiResponse.success(product))
    }

    get("/ads") {
        val placement = call.request.queryParameters["placement"]?.takeIf { it.isNotBlank() } ?: "feed"
        val limit = call.limitParam(default = 5, max = 20)
        call.respond(ApiResponse.success(services.commerceService.serveAds(placement, limit)))
    }
}