package com.ripple.server.services

import com.ripple.server.domain.NotificationDto
import com.ripple.server.domain.PageDto
import com.ripple.server.domain.UserDto
import com.ripple.server.repositories.NotificationRepository
import com.ripple.server.repositories.UserRepository

/**
 * 通知服务(阶段 7):
 * - 互动触发写入(点赞/评论/关注,由 InteractionService/UserService 调用)
 * - 列表(游标分页)/ 已读 / 未读数
 * 推送(APNs/FCM)留待生产接入,见 docs/03-roadmap.md 阶段 7。
 */
class NotificationService(
    private val notifications: NotificationRepository,
    private val users: UserRepository,
) {

    /** 写入通知;给自己产生的互动不通知(actor == 接收者时跳过)。 */
    fun notifyIfNeeded(
        recipientId: Long,
        actorId: Long?,
        type: String,
        targetType: String? = null,
        targetId: Long? = null,
        videoId: Long? = null,
        content: String? = null,
    ) {
        if (actorId == null || actorId == recipientId) return
        notifications.insert(recipientId, actorId, type, targetType, targetId, videoId, content)
    }

    fun list(userId: Long, limit: Int, cursor: String?): PageDto<NotificationDto> {
        val (rows, next) = notifications.listForUser(userId, limit, cursor)
        return PageDto(rows.map { it.toDto() }, next)
    }

    fun markRead(userId: Long, id: Long) = notifications.markRead(userId, id)

    fun markAllRead(userId: Long) = notifications.markAllRead(userId)

    fun unreadCount(userId: Long): Long = notifications.unreadCount(userId)

    private fun com.ripple.server.repositories.NotificationRow.toDto(): NotificationDto {
        val actor = actorId?.let { users.findById(it) }?.toDto()
            ?: UserDto(id = "0", username = "system", nickname = "系统通知")
        return NotificationDto(
            id = id.toString(),
            type = type,
            actor = actor,
            targetType = targetType,
            targetId = targetId?.toString(),
            videoId = videoId?.toString(),
            content = content,
            read = read,
            createdAt = createdAt,
        )
    }
}