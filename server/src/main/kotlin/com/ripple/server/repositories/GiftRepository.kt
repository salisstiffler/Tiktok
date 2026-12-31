package com.ripple.server.repositories

import com.ripple.server.db.Gifts
import com.ripple.server.db.LiveGifts
import com.ripple.server.db.Users
import com.ripple.server.domain.BadRequestException
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class GiftRow(
    val id: Long,
    val name: String,
    val icon: String,
    val coinPrice: Int,
    val sortOrder: Int,
    val enabled: Boolean,
)

fun ResultRow.toGiftRow(): GiftRow = GiftRow(
    id = this[Gifts.id],
    name = this[Gifts.name],
    icon = this[Gifts.icon],
    coinPrice = this[Gifts.coinPrice],
    sortOrder = this[Gifts.sortOrder],
    enabled = this[Gifts.enabled],
)

/** 礼物仓储(阶段 6c):目录查询 + 钱包原子扣减 + 发送记录。 */
class GiftRepository {

    /** 上架礼物目录,按 sort_order 升序。 */
    fun listEnabled(): List<GiftRow> = transaction {
        Gifts.selectAll().where { Gifts.enabled eq true }
            .orderBy(Gifts.sortOrder to SortOrder.ASC)
            .map { it.toGiftRow() }
    }

    fun findById(id: Long): GiftRow? =
        transaction { Gifts.selectAll().where { Gifts.id eq id }.limit(1).firstOrNull()?.toGiftRow() }

    fun balanceOf(userId: Long): Long = transaction {
        Users.selectAll().where { Users.id eq userId }.limit(1)
            .firstOrNull()?.get(Users.coinBalance) ?: 0L
    }

    /** 充值(演示):直接入账。生产应接支付回调,幂等入账(订单号唯一约束)。 */
    fun recharge(userId: Long, amount: Long) = transaction {
        Users.update({ Users.id eq userId }) {
            with(SqlExpressionBuilder) { it[Users.coinBalance] = Users.coinBalance + amount }
        }
    }

    /**
     * 发送礼物(单事务):原子扣减发送方余额 → 写入记录 → 入账主播。
     * 余额不足时条件 UPDATE 影响 0 行,抛 [BadRequestException](不产生部分写入)。
     */
    fun sendGift(
        liveId: Long,
        senderId: Long,
        receiverId: Long,
        giftId: Long,
        count: Int,
        coinTotal: Long,
    ): Long = transaction {
        val deducted = Users.update({ (Users.id eq senderId) and (Users.coinBalance greaterEq coinTotal) }) {
            with(SqlExpressionBuilder) { it[Users.coinBalance] = Users.coinBalance - coinTotal }
        }
        if (deducted == 0) throw BadRequestException("insufficient coin balance")
        LiveGifts.insert {
            it[LiveGifts.liveId] = liveId
            it[LiveGifts.senderId] = senderId
            it[LiveGifts.receiverId] = receiverId
            it[LiveGifts.giftId] = giftId
            it[LiveGifts.giftCount] = count
            it[LiveGifts.coinTotal] = coinTotal.toInt()
            it[LiveGifts.createdAt] = System.currentTimeMillis()
        }
        Users.update({ Users.id eq receiverId }) {
            with(SqlExpressionBuilder) { it[Users.coinBalance] = Users.coinBalance + coinTotal }
        }
        balanceOf(senderId)
    }
}