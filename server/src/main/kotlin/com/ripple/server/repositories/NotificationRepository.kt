package com.ripple.server.repositories

import com.ripple.server.db.Notifications
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.or
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class NotificationRow(
    val id: Long,
    val userId: Long,
    val actorId: Long?,
    val type: String,
    val targetType: String?,
    val targetId: Long?,
    val videoId: Long?,
    val content: String?,
    val read: Boolean,
    val createdAt: Long,
)

fun ResultRow.toNotificationRow(): NotificationRow = NotificationRow(
    id = this[Notifications.id],
    userId = this[Notifications.userId],
    actorId = this[Notifications.actorId],
    type = this[Notifications.type],
    targetType = this[Notifications.targetType],
    targetId = this[Notifications.targetId],
    videoId = this[Notifications.videoId],
    content = this[Notifications.content],
    read = this[Notifications.read],
    createdAt = this[Notifications.createdAt],
)

/** 通知仓储(阶段 7):写入 + 游标分页 + 已读标记 + 未读数。 */
class NotificationRepository {

    fun insert(
        userId: Long,
        actorId: Long?,
        type: String,
        targetType: String?,
        targetId: Long?,
        videoId: Long?,
        content: String?,
    ) = transaction {
        Notifications.insert {
            it[Notifications.userId] = userId
            it[Notifications.actorId] = actorId
            it[Notifications.type] = type
            it[Notifications.targetType] = targetType
            it[Notifications.targetId] = targetId
            it[Notifications.videoId] = videoId
            it[Notifications.content] = content
            it[Notifications.read] = false
            it[Notifications.createdAt] = System.currentTimeMillis()
        }
    }

    /** 游标分页:cursor = "created_at:id",键集分页避免深翻页。 */
    fun listForUser(userId: Long, limit: Int, cursor: String?): Pair<List<NotificationRow>, String?> = transaction {
        val base = org.jetbrains.exposed.sql.Op.build { Notifications.userId eq userId }
        val op = cursor?.split(":")?.takeIf { it.size == 2 }?.let { (ts, id) ->
            val t = ts.toLongOrNull() ?: return@let null
            val i = id.toLongOrNull() ?: return@let null
            org.jetbrains.exposed.sql.Op.build {
                (Notifications.createdAt less t) or
                    ((Notifications.createdAt eq t) and (Notifications.id less i))
            }
        } ?: base

        val rows = Notifications.selectAll().where(op)
            .orderBy(Notifications.createdAt to SortOrder.DESC, Notifications.id to SortOrder.DESC)
            .limit(limit + 1)
            .map { it.toNotificationRow() }
        val hasMore = rows.size > limit
        val items = rows.take(limit)
        val next = if (hasMore) {
            val last = items.last()
            "${last.createdAt}:${last.id}"
        } else null
        items to next
    }

    fun markRead(userId: Long, notificationId: Long) = transaction {
        Notifications.update({ (Notifications.id eq notificationId) and (Notifications.userId eq userId) }) {
            it[Notifications.read] = true
        }
    }

    fun markAllRead(userId: Long) = transaction {
        Notifications.update({ (Notifications.userId eq userId) and (Notifications.read eq false) }) {
            with(SqlExpressionBuilder) { it[Notifications.read] = true }
        }
    }

    fun unreadCount(userId: Long): Long = transaction {
        Notifications.selectAll()
            .where { (Notifications.userId eq userId) and (Notifications.read eq false) }
            .count()
    }
}