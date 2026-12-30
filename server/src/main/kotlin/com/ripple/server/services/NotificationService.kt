package com.ripple.server.services

import com.ripple.server.domain.NotificationDto
import com.ripple.server.domain.PageDto
import com.ripple.server.domain.UserDto
import com.ripple.server.repositories.DeviceRepository
import com.ripple.server.repositories.NotificationRepository
import com.ripple.server.repositories.UserRepository
import org.slf4j.LoggerFactory

/**
 * 通知服务(阶段 7):
 * - 互动触发写入(点赞/评论/关注,由 InteractionService/UserService 调用)
 * - 列表(游标分页)/ 已读 / 未读数
 * 阶段 8b:写入后向接收者已注册设备分发推送(经 [PushDispatcher];
 * 开发实现仅打日志,生产接 FCM/APNs 后应改为异步队列分发)。
 */
class NotificationService(
    private val notifications: NotificationRepository,
    private val users: UserRepository,
    private val devices: DeviceRepository,
    private val pushDispatcher: PushDispatcher,
) {

    private val log = LoggerFactory.getLogger(javaClass)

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
        dispatchPush(recipientId, actorId, type, content)
    }

    /** 推送分发:失败仅记日志,不影响通知落库主流程。 */
    private fun dispatchPush(recipientId: Long, actorId: Long, type: String, content: String?) {
        runCatching {
            if (devices.tokensForUser(recipientId).isEmpty()) return
            val actorName = users.findById(actorId)?.nickname ?: "有人"
            val (title, body) = when (type) {
                "like" -> "赞" to "$actorName 赞了你的内容"
                "comment" -> "评论" to "$actorName 评论了你"
                "follow" -> "关注" to "$actorName 关注了你"
                else -> "通知" to (content ?: "你有一条新通知")
            }
            pushDispatcher.dispatch(recipientId, title, body)
        }.onFailure {
            log.warn("push dispatch failed for user=$recipientId: ${it.message}")
        }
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