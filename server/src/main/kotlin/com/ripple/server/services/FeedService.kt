package com.ripple.server.services

import com.ripple.server.domain.PageDto
import com.ripple.server.domain.VideoAssetDto
import com.ripple.server.domain.VideoDto
import com.ripple.server.repositories.InteractionRepository
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.VideoRepository

/**
 * Feed 服务(P0,阶段 8c 个性化):
 * - following: 关注流,时间倒序
 * - forYou: 登录用户走推荐(CF 召回 + 在线重排,见 RecommendationService);
 *   冷启动(无行为数据)或未登录回退热度排序
 * - trending: 热门榜(公开,无个性化)
 */
class FeedService(
    private val videos: VideoRepository,
    private val users: UserRepository,
    private val interactions: InteractionRepository,
    private val recommendation: RecommendationService? = null,
) {

    fun following(userId: Long, limit: Int, cursor: String?): PageDto<VideoDto> {
        val blocked = users.blockedUserIdSet(userId) // 阶段 7b:过滤拉黑关系(双向)
        val page = videos.followingFeed(userId, limit, cursor)
        val items = page.items.filter { it.authorId !in blocked }.map { toFullDto(it, userId) }
        return PageDto(items, page.nextCursor)
    }

    fun forYou(userId: Long?, limit: Int, cursor: String?): PageDto<VideoDto> {
        val rec = recommendation // 局部变量:智能转换在 lambda 内也有效
        val blocked = userId?.let { users.blockedUserIdSet(it) }
        if (userId != null && rec != null && blocked != null) {
            val ranked = runCatching { rec.rank(userId, limit, cursor) }.getOrNull()
            if (ranked != null) {
                // 推荐流:返回排名结果;冷启动(ranked == null)回退热度流
                val items = ranked.items.filter { it.authorId !in blocked }.map { toFullDto(it, userId) }
                return PageDto(items, ranked.nextCursor)
            }
        }
        val page = videos.forYou(limit, cursor)
        val items = if (blocked != null) {
            page.items.filter { it.authorId !in blocked }
        } else {
            page.items
        }.map { toFullDto(it, userId) }
        return PageDto(items, page.nextCursor)
    }

    fun trending(limit: Int, cursor: String?): PageDto<VideoDto> = forYou(null, limit, cursor)

    /** 供 SearchService 等复用:行记录 → 完整 DTO。 */
    fun toFullDto(row: com.ripple.server.repositories.VideoRow, viewerId: Long?): VideoDto =
        videoRowToFullDto(row, users, videos, interactions, viewerId)
}
