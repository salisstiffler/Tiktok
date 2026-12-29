package com.ripple.server.services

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
 * 直播服务(阶段 6,开发模式):
 * - 直播元数据管理(开播/下播/广场/详情)与信令事件(点赞/评论计数);
 * - 在线人数为内存计数(开发);生产应接 Redis + 真实推拉流服务;
 * - TODO(生产): RTMP 推流(SRS/nginx-rtmp)+ HTTP-FLV/WebRTC 拉流 + 转码分发,
 *   rtmpUrl/playUrl 届时指向真实媒体服务器(见架构文档 §3.6)。
 */
class LiveService(
    private val lives: LiveRepository,
    private val users: UserRepository,
) {
    /** 直播间在线人数(内存,开发模式)。 */
    private val viewers = ConcurrentHashMap<Long, AtomicLong>()

    fun create(anchorId: Long, request: CreateLiveRequest): LiveDto {
        require(request.title.trim().length in 1..128) { "title must be 1-128 characters" }
        val row = lives.create(anchorId, request.title)
        viewers[row.id] = AtomicLong(1) // 主播自己
        return row.toDto(anchor = anchorId, includeStream = true)
    }

    /** 直播广场:进行中的直播。 */
    fun squares(limit: Int): List<LiveDto> =
        lives.listLiving(limit).map { row ->
            row.toDto(anchor = row.anchorId, includeStream = false)
        }

    fun detail(liveId: Long): LiveDto {
        val row = lives.findById(liveId) ?: throw NotFoundException("live not found")
        return row.toDto(anchor = row.anchorId, includeStream = false)
    }

    /** 观众进入直播间:计数 +1,返回当前在线人数。 */
    fun join(liveId: Long): Long {
        lives.findById(liveId) ?: throw NotFoundException("live not found")
        val count = viewers.computeIfAbsent(liveId) { AtomicLong(0) }.incrementAndGet()
        lives.bumpViewerPeak(liveId, count.toInt())
        return count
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

    private fun com.ripple.server.repositories.LiveRow.toDto(anchor: Long, includeStream: Boolean): LiveDto {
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
            // TODO(生产): 指向真实媒体服务器(SRS);开发模式仅占位契约
            rtmpUrl = if (includeStream) "rtmp://localhost:1935/live/$streamKey" else null,
            playUrl = if (status == "living") "http://localhost:8088/live/$streamKey.flv" else null,
            startedAt = startedAt,
            endedAt = endedAt,
        )
    }
}