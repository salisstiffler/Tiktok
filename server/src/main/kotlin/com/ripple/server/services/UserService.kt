package com.ripple.server.services

import com.ripple.server.domain.PageDto
import com.ripple.server.domain.UpdateProfileRequest
import com.ripple.server.domain.UserDto
import com.ripple.server.domain.VideoDto
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.ForbiddenException
import com.ripple.server.domain.NotFoundException
import com.ripple.server.repositories.InteractionRepository
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.VideoRepository

class UserService(
    private val users: UserRepository,
    private val videos: VideoRepository,
    private val interactions: InteractionRepository,
    private val notifications: NotificationService? = null,
    /** 阶段 8c:行为埋点(follow 事件,视频维度无关,videoId 传 null)。 */
    private val events: com.ripple.server.repositories.EventRepository? = null,
) {

    fun profile(id: Long, viewerId: Long?): UserDto {
        val user = users.findById(id) ?: throw NotFoundException("user not found")
        val isFollowed = viewerId != null && viewerId != id && users.isFollowing(viewerId, id)
        // 阶段 7b:任一方向拉黑 → 主页标记不可见(客户端隐藏视频/关注/私信入口)
        val isBlocked = viewerId != null && viewerId != id && users.isBlockedBetween(viewerId, id)
        // 阶段 7c:方向细分(客户端据此展示不同横幅文案)
        val blockedByMe = viewerId != null && viewerId != id && users.isBlockedBy(viewerId, id)
        val blockedMe = viewerId != null && viewerId != id && users.isBlockedBy(id, viewerId)
        return user.toDto(isFollowed, isBlocked, blockedByMe, blockedMe)
    }

    fun updateProfile(userId: Long, request: UpdateProfileRequest) {
        request.nickname?.let {
            require(it.isNotBlank() && it.length <= 64) { "nickname must be 1-64 characters" }
        }
        request.bio?.let { require(it.length <= 500) { "bio too long (max 500)" } }
        users.updateProfile(userId, request.nickname, request.bio, request.avatarUrl)
    }

    fun follow(viewerId: Long, targetId: Long) {
        if (viewerId == targetId) throw BadRequestException("cannot follow yourself")
        val target = users.findById(targetId) ?: throw NotFoundException("user not found")
        if (!users.isFollowing(viewerId, targetId)) {
            users.follow(viewerId, targetId)
            // 阶段 8c:埋点 follow 事件(推荐系统做关注作者加权;videoId 无关传 null)
            runCatching { events?.recordOnce(viewerId, null, "follow", 5.0) }
            // 阶段 7:被关注者收到"新粉丝"通知
            notifications?.notifyIfNeeded(
                recipientId = target.id,
                actorId = viewerId,
                type = "follow",
                targetType = "user",
                targetId = viewerId,
            )
        }
    }

    fun unfollow(viewerId: Long, targetId: Long) {
        users.unfollow(viewerId, targetId)
    }

    fun followers(userId: Long, limit: Int): PageDto<UserDto> {
        val rows = users.listFollowers(userId, limit)
        return PageDto(rows.map { it.toDto() }, null)
    }

    fun following(userId: Long, limit: Int): PageDto<UserDto> {
        val rows = users.listFollowing(userId, limit)
        return PageDto(rows.map { it.toDto() }, null)
    }

    fun videosOf(userId: Long, viewerId: Long?, limit: Int): PageDto<VideoDto> {
        val author = users.findById(userId)?.toDto() ?: throw NotFoundException("user not found")
        // 阶段 7b:与查看者存在拉黑 → 视频列表对查看者不可见(返回空)
        if (viewerId != null && viewerId != userId && users.isBlockedBetween(viewerId, userId)) {
            return PageDto(emptyList(), null)
        }
        val rows = videos.listByAuthor(userId, limit)
        val items = rows.map { row ->
            row.toDto(
                author = author,
                isLiked = viewerId != null && interactions.isLiked(viewerId, "video", row.id),
            )
        }
        return PageDto(items, null)
    }

    // ---------- 阶段 7b:拉黑 ----------

    /** 拉黑(幂等);拉黑后双方内容互不可见、私信拒绝。 */
    fun block(viewerId: Long, targetId: Long) {
        if (viewerId == targetId) throw BadRequestException("cannot block yourself")
        users.findById(targetId) ?: throw NotFoundException("user not found")
        users.block(viewerId, targetId)
    }

    fun unblock(viewerId: Long, targetId: Long) {
        users.unblock(viewerId, targetId)
    }

    /** 我拉黑的用户列表。 */
    fun listBlocked(viewerId: Long, limit: Int): PageDto<UserDto> {
        val rows = users.listBlocked(viewerId, limit)
        return PageDto(rows.map { it.toDto() }, null)
    }

    /** 拉了我的用户列表(阶段 7c)。 */
    fun listBlockedMe(viewerId: Long, limit: Int): PageDto<UserDto> {
        val rows = users.listBlockedMe(viewerId, limit)
        return PageDto(rows.map { it.toDto() }, null)
    }
}
