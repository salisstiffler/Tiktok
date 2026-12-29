package com.ripple.server.services

import com.ripple.server.domain.PageDto
import com.ripple.server.domain.VideoAssetDto
import com.ripple.server.domain.VideoDto
import com.ripple.server.repositories.InteractionRepository
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.VideoRepository

/**
 * Feed 服务(P0):
 * - following: 关注流,时间倒序
 * - forYou: 推荐流,热度分排序(Redis ZSET 实时热度在阶段 3 接入,当前用库内计数)
 * - trending: 热门榜(公开,无个性化)
 */
class FeedService(
    private val videos: VideoRepository,
    private val users: UserRepository,
    private val interactions: InteractionRepository,
) {

    fun following(userId: Long, limit: Int, cursor: String?): PageDto<VideoDto> {
        val page = videos.followingFeed(userId, limit, cursor)
        return PageDto(page.items.map { toFullDto(it, userId) }, page.nextCursor)
    }

    fun forYou(userId: Long?, limit: Int, cursor: String?): PageDto<VideoDto> {
        val page = videos.forYou(limit, cursor)
        return PageDto(page.items.map { toFullDto(it, userId) }, page.nextCursor)
    }

    fun trending(limit: Int, cursor: String?): PageDto<VideoDto> = forYou(null, limit, cursor)

    /** 供 SearchService 等复用:行记录 → 完整 DTO。 */
    fun toFullDto(row: com.ripple.server.repositories.VideoRow, viewerId: Long?): VideoDto =
        videoRowToFullDto(row, users, videos, interactions, viewerId)
}
