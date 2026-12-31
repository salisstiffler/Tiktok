package com.ripple.server.services

import com.ripple.server.domain.AdDto
import com.ripple.server.domain.ProductDto
import com.ripple.server.repositories.CommerceRepository

/**
 * 电商/广告服务(阶段 9 框架预留):当前为仓储的薄封装,统一由路由层调用。
 * 后续演进(购物车/订单/结算、广告竞价/频控/feed 广告注入)将在此层编排。
 */
class CommerceService(private val commerceRepository: CommerceRepository) {

    fun listProducts(category: String?, limit: Int): List<ProductDto> =
        commerceRepository.listProducts(category, limit)

    fun findProduct(id: Long): ProductDto? = commerceRepository.findProduct(id)

    fun serveAds(placement: String, limit: Int): List<AdDto> =
        commerceRepository.serveAds(placement, limit)
}