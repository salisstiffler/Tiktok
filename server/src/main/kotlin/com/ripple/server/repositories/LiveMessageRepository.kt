package com.ripple.server.repositories

import com.ripple.server.db.LiveMessages
import com.ripple.server.domain.LiveChatMessage
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction

/**
 * 弹幕仓储(阶段 6d):发送时落库 + 历史回放查询。
 * id 由数据库 BIGSERIAL 生成,广播前回填到 [LiveChatMessage.id],保证 REST/WS 各通道 id 一致。
 */
class LiveMessageRepository {

    /** 写入一条弹幕,返回数据库生成的 id。 */
    fun insert(liveId: Long, message: LiveChatMessage): Long = transaction {
        LiveMessages.insert {
            it[LiveMessages.liveId] = liveId
            it[LiveMessages.userId] = message.userId.toLong()
            it[LiveMessages.username] = message.username
            it[LiveMessages.nickname] = message.nickname
            it[LiveMessages.content] = message.content
            it[giftName] = message.giftName
            it[giftIcon] = message.giftIcon
            it[giftCount] = message.giftCount
            it[createdAt] = message.createdAt
        }[LiveMessages.id]
    }

    /** 房间历史(按时间正序),最近 limit 条。 */
    fun listRecent(liveId: Long, limit: Int): List<LiveChatMessage> = transaction {
        LiveMessages.selectAll().where { LiveMessages.liveId eq liveId }
            .orderBy(LiveMessages.createdAt to SortOrder.DESC)
            .limit(limit)
            .map { it.toChatMessage() }
            .reversed()
    }
}

private fun ResultRow.toChatMessage(): LiveChatMessage = LiveChatMessage(
    id = this[LiveMessages.id].toString(),
    userId = this[LiveMessages.userId].toString(),
    username = this[LiveMessages.username],
    nickname = this[LiveMessages.nickname],
    content = this[LiveMessages.content],
    createdAt = this[LiveMessages.createdAt],
    giftName = this[LiveMessages.giftName],
    giftIcon = this[LiveMessages.giftIcon],
    giftCount = this[LiveMessages.giftCount],
)