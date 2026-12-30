package com.ripple.server.services

import com.ripple.server.db.Follows
import com.ripple.server.repositories.EventRepository
import com.ripple.server.repositories.VideoRepository
import com.ripple.server.repositories.VideoRow
import com.ripple.server.repositories.toVideoRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.sqrt

/**
 * 推荐服务(阶段 8c):兴趣向量 → ItemCF 召回 → 在线重排。
 *
 * 流程:
 * 1. 兴趣向量:近 30 天 feed_events,按 7 天半衰期时间衰减聚合(视频维度)。
 * 2. 召回:候选池 = 近 30 天已发布视频 + 关注作者的全部已发布视频;
 *    排除用户交互过的视频;ItemCF 相似度 = |U_p∩U_c| / sqrt(|U_p|·|U_c|),
 *    用正样本视频(兴趣 Top20)对候选加权求和。
 * 3. 重排:0.6·CF + 0.25·热度(log1p 互动加权和) + 0.15·新近度(exp 衰减);
 *    关注作者视频 ×1.3  boosts。
 * 4. 冷启动(无行为数据)返回 null,由 FeedService 回退热度流。
 *
 * 游标:"v:{videoId}"。每次请求重算排名(数据规模小),按游标 id 定位续页;
 * id 已不在排名中(如被删)则从头开始。生产规模应离线物化矩阵 + 缓存排名。
 */
class RecommendationService(
    private val videos: VideoRepository,
    private val events: EventRepository,
) {

    companion object {
        private const val WINDOW_MS = 30L * 24 * 3600 * 1000 // 兴趣窗口 30 天
        private const val HALF_LIFE_DAYS = 7.0 // 时间衰减半衰期
        private const val CANDIDATE_CAP = 500
        private const val POSITIVE_TOP_N = 20 // 参与 CF 的正样本视频数上限
        private const val RECENCY_DAYS = 7.0
    }

    /** 返回排名后的视频行 + 游标;冷启动返回 null。 */
    fun rank(userId: Long, limit: Int, cursor: String?): RankedFeed? = transaction {
        val now = System.currentTimeMillis()
        val since = now - WINDOW_MS

        // 1) 兴趣向量(时间衰减)
        val userEvents = events.recentForUser(userId, since).filter { it.videoId != null }
        if (userEvents.isEmpty()) return@transaction null
        val interest = HashMap<Long, Double>()
        for (e in userEvents) {
            val vid = e.videoId ?: continue
            val ageDays = (now - e.createdAt).toDouble() / 86400000.0
            val decay = exp(-ageDays * ln(2.0) / HALF_LIFE_DAYS)
            interest[vid] = (interest[vid] ?: 0.0) + e.weight * decay
        }

        // 2) 候选池:近 30 天已发布 + 关注作者全部已发布;排除已交互过的
        val followedIds = Follows.selectAll()
            .where { Follows.followerId eq userId }
            .map { it[Follows.followeeId] }
            .toSet()
        val touched = events.touchedVideoIds(userId, since)
        val pool = videoPool(since, followedIds, touched, now)
        if (pool.isEmpty()) return@transaction null

        // 3) ItemCF:矩阵 videoId → 用户集合
        val matrix = events.videoUserMatrix(since)
        val positives = interest.entries.sortedByDescending { it.value }.take(POSITIVE_TOP_N)
        val cfScores = HashMap<Long, Double>()
        for (c in pool) {
            val uC = matrix[c.id] ?: continue
            var score = 0.0
            for (p in positives) {
                val uP = matrix[p.key] ?: continue
                val inter = uP.count { it in uC }.toDouble()
                if (inter <= 0) continue
                val sim = inter / sqrt(uP.size.toDouble() * uC.size)
                score += sim * p.value
            }
            if (score > 0) cfScores[c.id] = score
        }

        // 4) 归一化 + 重排
        val popRaw = pool.associateWith { v ->
            ln(1.0 + v.likeCount + 2.0 * v.commentCount + 3.0 * v.favoriteCount + 2.0 * v.shareCount)
        }
        val popMax = popRaw.values.maxOrNull() ?: 1.0
        val cfMax = cfScores.values.maxOrNull() ?: 0.0
        val ranked = pool
            .map { v ->
                val cf = (cfScores[v.id] ?: 0.0) / if (cfMax > 0) cfMax else 1.0
                val pop = popRaw.getValue(v) / if (popMax > 0) popMax else 1.0
                val ageDays = ((now - v.createdAt).coerceAtLeast(0)).toDouble() / 86400000.0
                val recency = exp(-ageDays / RECENCY_DAYS)
                var score = 0.6 * cf + 0.25 * pop + 0.15 * recency
                if (v.authorId in followedIds) score *= 1.3 // 关注作者加权
                v to score
            }
            .sortedWith(compareByDescending<Pair<VideoRow, Double>> { it.second }.thenByDescending { it.first.id })

        // 5) 游标定位:"v:{videoId}"
        val startIdx = cursor?.removePrefix("v:")?.toLongOrNull()
            ?.let { vid -> ranked.indexOfFirst { it.first.id == vid } }
            ?.plus(1)
            ?: 0
        if (startIdx >= ranked.size) return@transaction RankedFeed(emptyList(), null)
        val page = ranked.drop(startIdx).take(limit + 1)
        val items = page.take(limit)
        val hasMore = page.size > limit
        val next = if (hasMore) "v:${items.last().first.id}" else null
        RankedFeed(items.map { it.first }, next)
    }

    /** 候选池:时间窗内已发布 ∪ 关注作者已发布,排除已交互,限量。 */
    private fun videoPool(
        since: Long,
        followedIds: Set<Long>,
        touched: Set<Long>,
        now: Long,
    ): List<VideoRow> = transaction {
        val base = com.ripple.server.db.Videos.selectAll()
            .where { com.ripple.server.db.Videos.status eq "published" }
            .orderBy(com.ripple.server.db.Videos.createdAt to SortOrder.DESC)
            .limit(CANDIDATE_CAP * 2)
            .map { it.toVideoRow() }
        base.filter { v ->
            v.id !in touched && (v.createdAt >= since || v.authorId in followedIds)
        }.take(CANDIDATE_CAP)
    }

    data class RankedFeed(val items: List<VideoRow>, val nextCursor: String?)
}