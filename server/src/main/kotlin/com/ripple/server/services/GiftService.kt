package com.ripple.server.services

import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.GiftDto
import com.ripple.server.domain.LiveChatMessage
import com.ripple.server.domain.NotFoundException
import com.ripple.server.domain.SendGiftResponse
import com.ripple.server.plugins.LiveChatGateway
import com.ripple.server.repositories.GiftRepository
import com.ripple.server.repositories.LiveRepository
import com.ripple.server.repositories.UserRepository

/**
 * 礼物与钱包服务(阶段 6c):
 * - 目录:[GiftRepository.listEnabled](内存目录小,每次查库即可;可加缓存);
 * - 发送:校验直播在进行中、礼物上架、数量 1..99、余额充足(原子扣减,见仓库),
 *   写入发送记录后,以礼物弹幕形式经 [LiveChatGateway] 广播给房间全部在线用户;
 * - 充值:演示接口(直接入账);生产接支付渠道回调 + 订单幂等(见 ADR-018 后续)。
 */
class GiftService(
    private val gifts: GiftRepository,
    private val lives: LiveRepository,
    private val users: UserRepository,
    private val chatGateway: LiveChatGateway,
) {
    fun catalog(): List<GiftDto> = gifts.listEnabled().map {
        GiftDto(id = it.id.toString(), name = it.name, icon = it.icon, coinPrice = it.coinPrice)
    }

    fun balance(userId: Long): Long = gifts.balanceOf(userId)

    /** 充值(演示):金额 1..1,000,000。 */
    fun recharge(userId: Long, amount: Long): Long {
        if (amount !in 1..1_000_000) throw BadRequestException("amount must be 1-1000000")
        gifts.recharge(userId, amount)
        return gifts.balanceOf(userId)
    }

    /**
     * 发送礼物:返回广播的礼物弹幕 + 发送方新余额。
     * 弹幕 content 为"送达 {icon} {name} x{count}",客户端按 giftName 渲染礼物样式。
     */
    suspend fun send(liveId: Long, senderId: Long, giftId: String, count: Int): SendGiftResponse {
        // 阶段 7f:青少年模式禁止发送礼物
        if (users.isTeenMode(senderId)) throw BadRequestException("teen mode: gifting is disabled")
        val live = lives.findById(liveId) ?: throw NotFoundException("live not found")
        if (live.status != "living") throw BadRequestException("live not living")
        if (live.anchorId == senderId) throw BadRequestException("cannot send gift to yourself")
        val gift = gifts.findById(giftId.toLongOrNull() ?: throw BadRequestException("invalid gift id"))
            ?: throw NotFoundException("gift not found")
        if (!gift.enabled) throw BadRequestException("gift not available")
        if (count !in 1..99) throw BadRequestException("count must be 1-99")
        val cost = gift.coinPrice.toLong() * count
        val balance = gifts.sendGift(liveId, senderId, live.anchorId, gift.id, count, cost)
        val sender = users.findById(senderId)
            ?: throw NotFoundException("sender not found")
        val message = LiveChatMessage(
            id = "", // 阶段 6d:落库后由数据库 id 回填(见 LiveChatGateway.broadcast)
            userId = senderId.toString(),
            username = sender.username,
            nickname = sender.nickname,
            content = "送达 ${gift.icon} ${gift.name} x$count",
            createdAt = System.currentTimeMillis(),
            giftName = gift.name,
            giftIcon = gift.icon,
            giftCount = count,
        )
        // 阶段 6d:礼物弹幕同样先落库再广播;返回持久化后的消息
        val persisted = chatGateway.broadcast(liveId, message)
        return SendGiftResponse(persisted, balance)
    }
}