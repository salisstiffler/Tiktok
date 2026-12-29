package com.ripple.server.repositories

import com.ripple.server.db.ConversationMembers
import com.ripple.server.db.Conversations
import com.ripple.server.db.Messages
import com.ripple.server.db.Users
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.not
import org.jetbrains.exposed.sql.or
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class ConversationRow(
    val id: Long,
    val type: String,
    val createdAt: Long,
)

data class MessageRow(
    val id: Long,
    val conversationId: Long,
    val senderId: Long,
    val contentType: String,
    val content: String,
    val createdAt: Long,
)

fun ResultRow.toMessageRow(): MessageRow = MessageRow(
    id = this[Messages.id],
    conversationId = this[Messages.conversationId],
    senderId = this[Messages.senderId],
    contentType = this[Messages.contentType],
    content = this[Messages.content],
    createdAt = this[Messages.createdAt],
)

/** 会话摘要:会话行 + 最后一条消息 + 我的未读数(供会话列表)。 */
data class ConversationSummary(
    val conversationId: Long,
    val peerId: Long,
    val lastContent: String?,
    val lastAt: Long,
    val unread: Long,
)

/** 私信仓储(阶段 5):单聊会话 + 消息 + 已读。 */
class MessageRepository {

    /** 查找两个用户之间已存在的单聊会话 id(必须双方都是成员)。 */
    fun findDirectConversation(userA: Long, userB: Long): Long? = transaction {
        val memberIds = ConversationMembers.selectAll()
            .where { (ConversationMembers.userId eq userA) or (ConversationMembers.userId eq userB) }
            .map { it[ConversationMembers.conversationId] }
            .distinct()
        memberIds.firstOrNull { cid ->
            val members = ConversationMembers.selectAll()
                .where { ConversationMembers.conversationId eq cid }
                .map { it[ConversationMembers.userId] }
                .toSet()
            userA in members && userB in members
        }
    }

    /** 创建单聊会话(双方各一条成员记录)。 */
    fun createDirectConversation(userA: Long, userB: Long): Long = transaction {
        val now = System.currentTimeMillis()
        val cid = Conversations.insert {
            it[Conversations.type] = "direct"
            it[Conversations.createdAt] = now
        }[Conversations.id]
        listOf(userA, userB).forEach { uid ->
            ConversationMembers.insert {
                it[ConversationMembers.conversationId] = cid
                it[ConversationMembers.userId] = uid
                it[ConversationMembers.lastReadAt] = now
            }
        }
        cid
    }

    fun isMember(conversationId: Long, userId: Long): Boolean = transaction {
        ConversationMembers.selectAll()
            .where { (ConversationMembers.conversationId eq conversationId) and (ConversationMembers.userId eq userId) }
            .limit(1).firstOrNull() != null
    }

    /** 会话对端用户 id(单聊)。 */
    fun peerOf(conversationId: Long, userId: Long): Long? = transaction {
        ConversationMembers.selectAll().where { ConversationMembers.conversationId eq conversationId }
            .map { it[ConversationMembers.userId] }
            .firstOrNull { it != userId }
    }

    /** 我加入的所有会话(按最后活跃排序),含最后一条消息与未读数。 */
    fun listMyConversations(userId: Long, limit: Int): List<ConversationSummary> = transaction {
        val myIds = ConversationMembers.selectAll().where { ConversationMembers.userId eq userId }
            .map { it[ConversationMembers.conversationId] }
        myIds.mapNotNull { cid ->
            val peerId = peerOf(cid, userId) ?: return@mapNotNull null
            val lastMsg = Messages.selectAll()
                .where { Messages.conversationId eq cid }
                .orderBy(Messages.id to SortOrder.DESC)
                .limit(1).firstOrNull()
            val lastRead = ConversationMembers.selectAll()
                .where { (ConversationMembers.conversationId eq cid) and (ConversationMembers.userId eq userId) }
                .limit(1).firstOrNull()?.get(ConversationMembers.lastReadAt) ?: 0L
            val unread = lastMsg?.let { m ->
                Messages.selectAll()
                    .where {
                        (Messages.conversationId eq cid) and not(Messages.senderId eq userId) and
                            (Messages.createdAt greater lastRead)
                    }.count()
            } ?: 0L
            ConversationSummary(
                conversationId = cid,
                peerId = peerId,
                lastContent = lastMsg?.let { m -> if (m[Messages.contentType] == "text") m[Messages.content] else "[图片]" },
                lastAt = lastMsg?.get(Messages.createdAt) ?: 0L,
                unread = unread,
            )
        }.sortedByDescending { maxOf(it.lastAt, 0L) }.take(limit)
    }

    /** 发消息并返回消息行。 */
    fun sendMessage(conversationId: Long, senderId: Long, contentType: String, content: String): MessageRow = transaction {
        val now = System.currentTimeMillis()
        val mid = Messages.insert {
            it[Messages.conversationId] = conversationId
            it[Messages.senderId] = senderId
            it[Messages.contentType] = contentType
            it[Messages.content] = content
            it[Messages.status] = "sent"
            it[Messages.createdAt] = now
        }[Messages.id]
        Messages.selectAll().where { Messages.id eq mid }.limit(1).first().toMessageRow()
    }

    /** 拉取会话消息(id 倒序,cursor=更小 id);返回按时间正序。 */
    fun listMessages(conversationId: Long, limit: Int, cursor: Long?): List<MessageRow> = transaction {
        val op = with(SqlExpressionBuilder) {
            if (cursor != null) {
                (Messages.conversationId eq conversationId) and (Messages.id less cursor)
            } else {
                Messages.conversationId eq conversationId
            }
        }
        Messages.selectAll().where(op)
            .orderBy(Messages.id to SortOrder.DESC)
            .limit(limit)
            .map { it.toMessageRow() }
            .reversed()
    }

    /** 标记已读:更新成员 lastReadAt 为当前时间。 */
    fun markRead(conversationId: Long, userId: Long) = transaction {
        ConversationMembers.update(
            { (ConversationMembers.conversationId eq conversationId) and (ConversationMembers.userId eq userId) }
        ) {
            it[ConversationMembers.lastReadAt] = System.currentTimeMillis()
        }
    }
}