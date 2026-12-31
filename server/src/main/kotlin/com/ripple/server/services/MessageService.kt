package com.ripple.server.services

import com.ripple.server.domain.ConversationDto
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.ForbiddenException
import com.ripple.server.domain.MessageDto
import com.ripple.server.domain.NotFoundException
import com.ripple.server.repositories.MessageRepository
import com.ripple.server.repositories.UserRepository

/**
 * 私信服务(阶段 5):单聊会话 + 消息 + 已读。
 * 实时性:WebSocket 推送(见 ChatGateway),REST 拉取兜底;
 * 多实例部署时经 Redis Pub/Sub 广播(见架构文档 §3.4,当前单实例内存路由即可)。
 */
class MessageService(
    private val messages: MessageRepository,
    private val users: UserRepository,
    /** 实时推送回调(由 ChatGateway 注入,suspend);推送失败不影响发送成功语义。 */
    var pushHandler: (suspend (recipientId: Long, message: MessageDto) -> Unit)? = null,
) {

    /** 打开(或创建)与某用户的单聊会话。 */
    fun openConversation(myId: Long, peerId: Long): ConversationDto {
        if (peerId == myId) throw BadRequestException("cannot chat with yourself")
        users.findById(peerId) ?: throw NotFoundException("user not found")
        // 阶段 7b:任一方向拉黑 → 拒绝新建/进入会话
        if (users.isBlockedBetween(myId, peerId)) {
            throw ForbiddenException("cannot chat with a blocked user")
        }
        val cid = messages.findDirectConversation(myId, peerId)
            ?: messages.createDirectConversation(myId, peerId)
        return conversationDto(cid, myId)
    }

    fun listConversations(myId: Long, limit: Int): List<ConversationDto> =
        messages.listMyConversations(myId, limit).map { s ->
            ConversationDto(
                id = s.conversationId.toString(),
                type = "direct",
                peer = users.findById(s.peerId)?.toDto(),
                lastMessage = s.lastContent,
                unreadCount = s.unread,
                updatedAt = s.lastAt,
            )
        }

    fun requireMembership(conversationId: Long, userId: Long) {
        if (!messages.isMember(conversationId, userId)) throw ForbiddenException()
    }

    fun listMessages(conversationId: Long, myId: Long, limit: Int, before: Long?): List<MessageDto> {
        requireMembership(conversationId, myId)
        return messages.listMessages(conversationId, limit, before).map { it.toDto() }
    }

    /** 发消息:落库 + 标记发送方已读 + 实时推送对端(在线可达)。 */
    suspend fun sendMessage(conversationId: Long, senderId: Long, contentType: String, content: String): MessageDto {
        requireMembership(conversationId, senderId)
        // 阶段 7f:青少年模式禁止发送私信
        if (users.isTeenMode(senderId)) throw ForbiddenException("teen mode: messaging is disabled")
        if (contentType !in setOf("text", "image")) throw BadRequestException("invalid content type")
        if (content.isBlank() || content.length > 4096) throw BadRequestException("invalid content")
        // 阶段 7b:发送前拦截拉黑关系(先拉黑后仍可收旧会话历史,但不能再发)
        messages.peerOf(conversationId, senderId)?.let { peerId ->
            if (users.isBlockedBetween(senderId, peerId)) {
                throw ForbiddenException("blocked: cannot send messages")
            }
        }
        val row = messages.sendMessage(conversationId, senderId, contentType, content)
        messages.markRead(conversationId, senderId) // 发送方视角已读
        val dto = row.toDto()
        messages.peerOf(conversationId, senderId)?.let { peerId ->
            pushHandler?.invoke(peerId, dto)
        }
        return dto
    }

    fun markRead(conversationId: Long, userId: Long) {
        requireMembership(conversationId, userId)
        messages.markRead(conversationId, userId)
    }

    private fun conversationDto(cid: Long, myId: Long): ConversationDto {
        val summaries = messages.listMyConversations(myId, 100).firstOrNull { it.conversationId == cid }
        val peer = summaries?.let { users.findById(it.peerId)?.toDto() }
        return ConversationDto(
            id = cid.toString(),
            type = "direct",
            peer = peer,
            lastMessage = summaries?.lastContent,
            unreadCount = summaries?.unread ?: 0L,
            updatedAt = summaries?.lastAt ?: 0L,
        )
    }

    private fun com.ripple.server.repositories.MessageRow.toDto(): MessageDto = MessageDto(
        id = id.toString(),
        conversationId = conversationId.toString(),
        senderId = senderId.toString(),
        contentType = contentType,
        content = content,
        createdAt = createdAt,
    )
}