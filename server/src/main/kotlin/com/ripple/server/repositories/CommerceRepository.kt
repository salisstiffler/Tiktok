package com.ripple.server.repositories

import com.ripple.server.db.Ads
import com.ripple.server.db.Products
import com.ripple.server.domain.AdDto
import com.ripple.server.domain.ProductDto
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction

/**
 * 电商/广告仓储(阶段 9 框架预留):商品目录与广告位的只读查询。
 * 本阶段不提供写入(卖家入驻/下单/结算为后续演进,见 docs/05-commerce-ads.md)。
 */
class CommerceRepository {

    /** 商品列表(可选按分类过滤),按创建时间倒序。 */
    fun listProducts(category: String?, limit: Int): List<ProductDto> = transaction {
        val query = if (category.isNullOrBlank()) {
            Products.selectAll().where { Products.enabled eq true }
        } else {
            Products.selectAll().where { (Products.enabled eq true) and (Products.category eq category) }
        }
        query.orderBy(Products.createdAt to SortOrder.DESC).limit(limit).map { it.toProductDto() }
    }

    fun findProduct(id: Long): ProductDto? =
        transaction {
            Products.selectAll().where { (Products.id eq id) and (Products.enabled eq true) }
                .limit(1).firstOrNull()?.toProductDto()
        }

    /**
     * 广告投放:返回指定广告位的启用广告,按权重降序。
     * 框架阶段为确定性返回;生产应做加权随机 + 频控 + 竞价(见设计文档)。
     */
    fun serveAds(placement: String, limit: Int): List<AdDto> = transaction {
        Ads.selectAll().where { (Ads.enabled eq true) and (Ads.placement eq placement) }
            .orderBy(Ads.weight to SortOrder.DESC)
            .limit(limit)
            .map { it.toAdDto() }
    }
}

private fun ResultRow.toProductDto(): ProductDto = ProductDto(
    id = this[Products.id].toString(),
    title = this[Products.title],
    description = this[Products.description],
    priceCents = this[Products.priceCents],
    currency = this[Products.currency],
    imageUrl = this[Products.imageUrl],
    landingUrl = this[Products.landingUrl],
    category = this[Products.category],
)

private fun ResultRow.toAdDto(): AdDto = AdDto(
    id = this[Ads.id].toString(),
    advertiserName = this[Ads.advertiserName],
    title = this[Ads.title],
    imageUrl = this[Ads.imageUrl],
    landingUrl = this[Ads.landingUrl],
    placement = this[Ads.placement],
)