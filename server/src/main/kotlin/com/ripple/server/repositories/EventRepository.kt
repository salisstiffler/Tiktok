package com.ripple.server.repositories

import com.ripple.server.db.FeedEvents
import org.jetbrains.exposed.sql.Op
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction

data class FeedEventRow(
    val id: Long,
    val userId: Long,
    val videoId: Long?,
    val eventType: String,
    val weight: Double,
    val createdAt: Long,
)

fun ResultRow.toFeedEventRow(): FeedEventRow = FeedEventRow(
    id = this[FeedEvents.id],
    userId = this[FeedEvents.userId],
    videoId = this[FeedEvents.videoId],
    eventType = this[FeedEvents.eventType],
    weight = this[FeedEvents.weight],
    createdAt = this[FeedEvents.createdAt],
)

/**
 * 行为埋点仓储(阶段 8c):feed_events 表。
 * - view/finish:客户端上报(POST /feed/events),按 用户+视频+类型 幂等;
 * - like/comment/favorite/follow/share:服务端在交互成功时写入(同样幂等)。
 * 推荐系统以此表为唯一行为事实源(兴趣向量 + CF 矩阵都从这里聚合)。
 */
class EventRepository {

    /** 幂等写入:同一 用户+视频+类型 只记一次(重复交互不累加,避免刷量)。返回是否新写入。 */
    fun recordOnce(userId: Long, videoId: Long?, eventType: String, weight: Double): Boolean = transaction {
        val op = if (videoId == null) {
            Op.build {
                (FeedEvents.userId eq userId) and (FeedEvents.videoId.isNull()) and (FeedEvents.eventType eq eventType)
            }
        } else {
            Op.build {
                (FeedEvents.userId eq userId) and (FeedEvents.videoId eq videoId) and (FeedEvents.eventType eq eventType)
            }
        }
        val exists = FeedEvents.selectAll().where(op).limit(1).firstOrNull() != null
        if (!exists) {
            FeedEvents.insert {
                it[FeedEvents.userId] = userId
                it[FeedEvents.videoId] = videoId
                it[FeedEvents.eventType] = eventType
                it[FeedEvents.weight] = weight
                it[FeedEvents.createdAt] = System.currentTimeMillis()
            }
        }
        !exists
    }

    /** 用户在某时间窗内的全部事件(按时间倒序),供兴趣向量聚合。 */
    fun recentForUser(userId: Long, sinceMs: Long): List<FeedEventRow> = transaction {
        FeedEvents.selectAll()
            .where { (FeedEvents.userId eq userId) and (FeedEvents.createdAt greaterEq sinceMs) }
            .orderBy(FeedEvents.createdAt to SortOrder.DESC)
            .map { it.toFeedEventRow() }
    }

    /** 用户交互过的视频 id 集合(排除已看过的,避免推荐重复)。 */
    fun touchedVideoIds(userId: Long, sinceMs: Long): Set<Long> = transaction {
        FeedEvents.selectAll()
            .where { (FeedEvents.userId eq userId) and (FeedEvents.createdAt greaterEq sinceMs) }
            .mapNotNull { it[FeedEvents.videoId] }
            .toSet()
    }

    /**
     * CF 矩阵:视频 → 交互用户集合(时间窗内,含全部事件类型)。
     * 数据量大时应离线物化;当前规模(单机演示)直接聚合,上限见 MAX_MATRIX_VIDEOS。
     */
    fun videoUserMatrix(sinceMs: Long, maxVideos: Int = 2000): Map<Long, Set<Long>> = transaction {
        val rows = FeedEvents.selectAll()
            .where { (FeedEvents.createdAt greaterEq sinceMs) and (FeedEvents.videoId.isNotNull()) }
            .mapNotNull { row ->
                val vid = row[FeedEvents.videoId]
                vid?.let { it to row[FeedEvents.userId] }
            }
        rows.groupBy({ it.first }, { it.second })
            .mapValues { (_, users) -> users.toSet() }
            .entries
            .sortedByDescending { it.value.size }
            .take(maxVideos)
            .associate { it.key to it.value }
    }
}