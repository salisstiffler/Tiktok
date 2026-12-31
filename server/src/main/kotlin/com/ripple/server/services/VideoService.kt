package com.ripple.server.services

import com.ripple.server.domain.ForbiddenException
import com.ripple.server.domain.NotFoundException
import com.ripple.server.domain.VideoDto
import com.ripple.server.domain.VideoStatusDto
import com.ripple.server.repositories.InteractionRepository
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.VideoRepository

class VideoService(
    private val videos: VideoRepository,
    private val users: UserRepository,
    private val interactions: InteractionRepository,
    /** 阶段 8c:行为埋点(share 事件)。 */
    private val events: com.ripple.server.repositories.EventRepository? = null,
) {

    /** 详情:published 对任何人可见;未发布仅作者本人可见。 */
    fun detail(videoId: Long, viewerId: Long?): VideoDto {
        val row = videos.findById(videoId) ?: throw NotFoundException("video not found")
        val isOwner = viewerId != null && viewerId == row.authorId
        if (row.status != "published" && !isOwner) throw NotFoundException("video not found")
        if (row.status == "deleted") throw NotFoundException("video not found")
        // 阶段 7b:与作者存在拉黑关系 → 对查看者不可见
        if (viewerId != null && !isOwner && users.isBlockedBetween(viewerId, row.authorId)) {
            throw NotFoundException("video not found")
        }

        val author = users.findById(row.authorId)?.toDto() ?: throw NotFoundException("author not found")
        return row.toDto(
            author = author,
            assets = videos.listAssets(videoId).map { asset ->
                com.ripple.server.domain.VideoAssetDto(
                    variant = asset.variant,
                    playlistUrl = asset.playlistUrl,
                    width = asset.width,
                    height = asset.height,
                    bitrateKbps = asset.bitrateKbps,
                )
            },
            isLiked = viewerId != null && interactions.isLiked(viewerId, "video", videoId),
            isFavorited = viewerId != null && interactions.isFavorited(viewerId, videoId),
        )
    }

    fun status(videoId: Long, userId: Long): VideoStatusDto {
        val row = videos.findById(videoId) ?: throw NotFoundException("video not found")
        if (row.authorId != userId) throw ForbiddenException()
        return VideoStatusDto(videoId.toString(), row.status)
    }

    fun delete(videoId: Long, userId: Long) {
        val row = videos.findById(videoId) ?: throw NotFoundException("video not found")
        if (row.authorId != userId) throw ForbiddenException()
        videos.softDelete(videoId)
    }

    /** 分享埋点(阶段 3):校验视频存在且可见,计数 +1;阶段 8c 同步写 feed_events。 */
    fun share(videoId: Long, userId: Long) {
        val row = videos.findById(videoId) ?: throw NotFoundException("video not found")
        if (row.status != "published" && row.authorId != userId) throw NotFoundException("video not found")
        videos.increaseShareCount(videoId)
        runCatching { events?.recordOnce(userId, videoId, "share", 2.0) }
    }
}
