package com.ripple.server.services

import com.ripple.server.config.AppConfig
import com.ripple.server.domain.CreateLiveRequest
import com.ripple.server.domain.ForbiddenException
import com.ripple.server.domain.LiveDto
import com.ripple.server.domain.LiveEventRequest
import com.ripple.server.domain.NotFoundException
import com.ripple.server.repositories.LiveRepository
import com.ripple.server.repositories.UserRepository
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/**
 * 直播服务(阶段 6 信令;阶段 9 接入 SRS 流媒体):
 * - 直播元数据管理(开播/下播/广场/详情)与信令事件(点赞/评论计数);
 * - 推流/拉流地址指向 SRS:RTMP 推流 + HLS 拉流(m3u8),见 AppConfig.srs*;
 * - streaming 标记来自 SrsClient 查询 SRS API;SRS 不可达时降级为 false,不影响元数据接口;
 * - 在线人数为内存计数(开发);生产应接 Redis(见 ADR-017)。
 */
class LiveService(
    private val lives: LiveRepository,
    private val users: UserRepository,
    private val srs: SrsClient,
    private val config: AppConfig,
) {
    /** 直播间在线人数(内存,开发模式)。 */
    private val viewers = ConcurrentHashMap<Long, AtomicLong>()

    fun create(anchorId: Long, request: CreateLiveRequest): LiveDto {
        require(request.title.trim().length in 1..128) { "title must be 1-128 characters" }
        val row = lives.create(anchorId, request.title)
        viewers[row.id] = AtomicLong(1) // 主播自己
        return row.toDto(anchor = anchorId, includeStream = true, streaming = false)
    }

    /** 直播广场:进行中的直播(streaming 来自 SRS 一次性批量查询)。 */
    fun squares(limit: Int): List<LiveDto> {
        val liveKeys = srs.liveStreamKeys()
        return lives.listLiving(limit).map { row ->
            row.toDto(anchor = row.anchorId, includeStream = false, streaming = liveKeys.contains(row.streamKey))
        }
    }

    fun detail(liveId: Long): LiveDto {
        val row = lives.findById(liveId) ?: throw NotFoundException("live not found")
        return row.toDto(
            anchor = row.anchorId,
            includeStream = false,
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
            startedAt = startedAt,
            endedAt = endedAt,
        )
    }
}