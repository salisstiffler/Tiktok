package com.ripple.server.services

import com.ripple.server.config.AppConfig
import com.ripple.server.domain.CreateLiveRequest
import com.ripple.server.domain.ForbiddenException
import com.ripple.server.domain.LiveChatMessage
import com.ripple.server.domain.LiveDto
import com.ripple.server.domain.LiveEventRequest
import com.ripple.server.domain.NotFoundException
import com.ripple.server.plugins.LiveChatGateway
import com.ripple.server.repositories.LiveRepository
import com.ripple.server.repositories.UserRepository
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/**
 * 直播服务(阶段 6 信令;阶段 9 接入 SRS 流媒体):
 * - 直播元数据管理(开播/下播/广场/详情)与信令事件(点赞/评论计数);
 * - 推流/拉流地址指向 SRS:RTMP 推流 + HLS 拉流(m3u8),见 AppConfig.srs*;
 * - streaming 标记来自 SrsClient 查询 SRS API;SRS 不可达时降级为 false,不影响元数据接口;
 * - 在线人数为内存计数(开发);生产应接 Redis(见 ADR-017);
 * - 弹幕(阶段 6b;阶段 6d 持久化):经 [LiveChatGateway] 先落库再 WS 广播,历史回放读库。
 */
class LiveService(
    private val lives: LiveRepository,
    private val users: UserRepository,
    private val srs: SrsClient,
    private val config: AppConfig,
    private val chatGateway: LiveChatGateway,
    private val replayRecorder: ReplayRecorder,
) {
    /** 直播间在线人数(内存,开发模式)。 */
    private val viewers = ConcurrentHashMap<Long, AtomicLong>()

    fun create(anchorId: Long, request: CreateLiveRequest): LiveDto {
        // 阶段 7f:青少年模式禁止开播
        if (users.isTeenMode(anchorId)) throw ForbiddenException("teen mode: live is disabled")
        require(request.title.trim().length in 1..128) { "title must be 1-128 characters" }
        val row = lives.create(anchorId, request.title)
        viewers[row.id] = AtomicLong(1) // 主播自己
        // 阶段 8d:开播即后台录制(拉 SRS FLV),流断开后自动生成回放
        replayRecorder.record(row.id, row.streamKey)
        return row.toDto(anchor = anchorId, includeStream = true, streaming = false)
    }

    /** 直播广场:进行中的直播(streaming 来自 SRS 一次性批量查询)。 */
    fun squares(limit: Int): List<LiveDto> {
        val liveKeys = srs.liveStreamKeys()
        return lives.listLiving(limit).map { row ->
            row.toDto(anchor = row.anchorId, includeStream = false, streaming = liveKeys.contains(row.streamKey))
        }
    }

    /** 直播详情;请求者是主播本人时附带 RTMP 推流参数(仅主播可见)。 */
    fun detail(liveId: Long, requesterId: Long): LiveDto {
        val row = lives.findById(liveId) ?: throw NotFoundException("live not found")
        return row.toDto(
            anchor = row.anchorId,
            includeStream = requesterId == row.anchorId,
            streaming = srs.isLive(row.streamKey),
        )
    }

    /** 观众进入直播间:计数 +1,返回当前在线人数。 */
    fun join(liveId: Long): Long {
        lives.findById(liveId) ?: throw NotFoundException("live not found")
        val count = viewers.computeIfAbsent(liveId) { AtomicLong(0) }.incrementAndGet()
        lives.bumpViewerPeak(liveId, count.toInt())
        return count
    }

    /** 只读当前在线人数(客户端轮询刷新用,不计数)。 */
    fun viewerCount(liveId: Long): Long {
        lives.findById(liveId) ?: throw NotFoundException("live not found")
        return viewers[liveId]?.get() ?: 0L
    }

    fun leave(liveId: Long): Long =
        viewers.computeIfAbsent(liveId) { AtomicLong(0) }.updateAndGet { (it - 1).coerceAtLeast(0) }

    /** 直播间互动事件(点赞/礼物占位/评论计数由 REST 承担)。 */
    fun event(liveId: Long, userId: Long, request: LiveEventRequest): Long {
        val row = lives.findById(liveId) ?: throw NotFoundException("live not found")
        when (request.type) {
            "like" -> {
                likeCounts.computeIfAbsent(liveId) { AtomicLong(0) }.addAndGet(request.count.coerceIn(1, 1000))
            }
            "gift" -> {
                // 阶段 9 商业化预留:礼物仅计数,不接支付
                giftCounts.computeIfAbsent(liveId) { AtomicLong(0) }.addAndGet(request.count.coerceIn(1, 10000))
            }
            else -> throw com.ripple.server.domain.BadRequestException("invalid live event type")
        }
        return viewers[row.id]?.get() ?: 0L
    }

    fun end(liveId: Long, userId: Long) {
        val row = lives.findById(liveId) ?: throw NotFoundException("live not found")
        if (row.anchorId != userId) throw ForbiddenException()
        lives.end(liveId)
        viewers.remove(liveId)
    }

    // ---- 弹幕(阶段 6b)----

    /** 校验直播存在且在进行中(弹幕 WS 入房用)。 */
    fun requireLiving(liveId: Long) {
        val row = lives.findById(liveId) ?: throw NotFoundException("live not found")
        if (row.status != "living") throw com.ripple.server.domain.BadRequestException("live not living")
    }

    /** 同用户同房间弹幕限速(简单防刷屏):500ms 一条。 */
    private val lastChatAt = ConcurrentHashMap<String, Long>()

    /** 弹幕历史(REST 兜底 / 新连接初始化)。 */
    fun chatHistory(liveId: Long, limit: Int): List<LiveChatMessage> {
        lives.findById(liveId) ?: throw NotFoundException("live not found")
        return chatGateway.historyOf(liveId, limit)
    }

    /**
     * 发送弹幕:校验直播在进行中 + 内容长度 + 限速,组装消息后广播。
     * 返回的消息即广播内容(发送方经 WS 回显,无需单独 echo)。
     */
    suspend fun sendChat(liveId: Long, userId: Long, content: String): LiveChatMessage {
        val row = lives.findById(liveId) ?: throw NotFoundException("live not found")
        if (row.status != "living") throw com.ripple.server.domain.BadRequestException("live not living")
        val text = content.trim()
        if (text.length !in 1..200) throw com.ripple.server.domain.BadRequestException("content must be 1-200 characters")
        val key = "$liveId:$userId"
        val now = System.currentTimeMillis()
        val last = lastChatAt[key]
        if (last != null && now - last < 500) throw com.ripple.server.domain.BadRequestException("too fast")
        lastChatAt[key] = now
        val user = users.findById(userId)?.toDto() ?: throw NotFoundException("user not found")
        val message = LiveChatMessage(
            id = "", // 阶段 6d:落库后由数据库 id 回填(见 LiveChatGateway.broadcast)
            userId = userId.toString(),
            username = user.username,
            nickname = user.nickname,
            content = text,
            createdAt = now,
        )
        // 阶段 6d:先落库再广播;返回持久化后的消息(含数据库 id)
        return chatGateway.broadcast(liveId, message)
    }

    /** 下播收尾:广播 live-ended 并清理房间(WS 网关 + 限速表)。 */
    suspend fun endWithChatClose(liveId: Long, userId: Long) {
        end(liveId, userId)
        chatGateway.closeRoom(liveId)
        lastChatAt.keys.removeIf { it.startsWith("$liveId:") }
    }

    private val likeCounts = ConcurrentHashMap<Long, AtomicLong>()
    private val giftCounts = ConcurrentHashMap<Long, AtomicLong>()

    fun likeCountOf(liveId: Long): Long = likeCounts[liveId]?.get() ?: 0L

    private fun com.ripple.server.repositories.LiveRow.toDto(
        anchor: Long,
        includeStream: Boolean,
        streaming: Boolean,
    ): LiveDto {
        val anchorUser = users.findById(anchor)?.toDto()
            ?: throw NotFoundException("anchor not found")
        return LiveDto(
            id = id.toString(),
            anchor = anchorUser,
            title = title,
            status = status,
            viewerCount = if (status == "living") viewers[id]?.get() ?: 0 else 0,
            likeCount = likeCounts[id]?.get() ?: 0,
            streamKey = if (includeStream) streamKey else null,
            // 阶段 9:SRS 真实推拉流地址(RTMP 推流 + HLS 拉流)
            rtmpUrl = if (includeStream) "rtmp://${config.srsRtmpHost}/live/$streamKey" else null,
            playUrl = if (status == "living") "http://${config.srsHttpHost}/live/$streamKey.m3u8" else null,
            streaming = streaming,
            replayUrl = replayUrl,
            startedAt = startedAt,
            endedAt = endedAt,
        )
    }
}