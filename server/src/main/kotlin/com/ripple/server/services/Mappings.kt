package com.ripple.server.services

import com.ripple.server.domain.UserDto
import com.ripple.server.domain.VideoAssetDto
import com.ripple.server.domain.VideoDto
import com.ripple.server.repositories.InteractionRepository
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.UserRow
import com.ripple.server.repositories.VideoRepository
import com.ripple.server.repositories.VideoRow

// 行记录 → DTO 映射(骨架期简单直接;规模化后改批量加载避免 N+1)

internal fun UserRow.toDto(
    isFollowed: Boolean = false,
    isBlocked: Boolean = false,
    blockedByMe: Boolean = false,
    blockedMe: Boolean = false,
): UserDto = UserDto(
    id = id.toString(),
    username = username,
    nickname = nickname,
    avatarUrl = avatarUrl,
    bio = bio,
    followerCount = followerCount,
    followingCount = followingCount,
    isFollowed = isFollowed,
    isBlocked = isBlocked,
    blockedByMe = blockedByMe,
    blockedMe = blockedMe,
    status = status,
    teenMode = teenMode,
)

internal fun VideoRow.toDto(
    author: UserDto,
    assets: List<VideoAssetDto> = emptyList(),
    isLiked: Boolean = false,
    isFavorited: Boolean = false,
): VideoDto = VideoDto(
    id = id.toString(),
    author = author,
    description = description,
    status = status,
    durationMs = durationMs,
    coverUrl = coverUrl,
    likeCount = likeCount,
    commentCount = commentCount,
    shareCount = shareCount,
    favoriteCount = favoriteCount,
    createdAt = createdAt,
    assets = assets,
    isLiked = isLiked,
    isFavorited = isFavorited,
)

/**
 * 视频行 → 完整 DTO(作者 + 就绪转码产物 + 观看者互动状态)。
 * FeedService / SearchService 共用。TODO(性能): 批量加载消除 N+1(阶段 3 遗留)。
 */
internal fun videoRowToFullDto(
    row: VideoRow,
    users: UserRepository,
    videos: VideoRepository,
    interactions: com.ripple.server.repositories.InteractionRepository,
    viewerId: Long?,
): VideoDto {
    val author = users.findById(row.authorId)?.toDto()
        ?: throw com.ripple.server.domain.NotFoundException("author not found")
    return row.toDto(
        author = author,
        assets = videos.listAssets(row.id).map { asset ->
            VideoAssetDto(
                variant = asset.variant,
                playlistUrl = asset.playlistUrl,
                width = asset.width,
                height = asset.height,
                bitrateKbps = asset.bitrateKbps,
            )
        },
        isLiked = viewerId != null && interactions.isLiked(viewerId, "video", row.id),
        isFavorited = viewerId != null && interactions.isFavorited(viewerId, row.id),
    )
}
