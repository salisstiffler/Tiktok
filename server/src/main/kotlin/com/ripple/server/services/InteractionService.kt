package com.ripple.server.services

import com.ripple.server.domain.CommentDto
import com.ripple.server.domain.NotFoundException
import com.ripple.server.domain.ForbiddenException
import com.ripple.server.domain.BadRequestException
import com.ripple.server.repositories.InteractionRepository
import com.ripple.server.repositories.UserRepository
import com.ripple.server.repositories.VideoRepository

class InteractionService(
    private val interactions: InteractionRepository,
    private val videos: VideoRepository,
    private val users: UserRepository,
    private val notifications: NotificationService? = null,
    /** 阶段 8c:行为埋点(交互成功时写入 feed_events,供推荐系统聚合)。 */
    private val events: com.ripple.server.repositories.EventRepository? = null,
) {

    /** 埋点兜底:失败只记日志,绝不影响交互主流程。 */
    private fun track(userId: Long, videoId: Long?, type: String, weight: Double) {
        runCatching { events?.recordOnce(userId, videoId, type, weight) }
    }

    fun likeVideo(userId: Long, videoId: Long): Long {
        val count = interactions.likeVideo(userId, videoId)
        if (count < 0) throw NotFoundException("video not found")
        track(userId, videoId, "like", 3.0)
        // 阶段 7:点赞 → 视频作者收到通知(重复点赞不重复通知,靠 Likes 唯一约束天然去重后仍可能重复;
        // 开发模式接受,生产用"首次点赞才通知"的返回标志优化)
        videos.findById(videoId)?.let { v ->
            notifications?.notifyIfNeeded(
                recipientId = v.authorId,
                actorId = userId,
                type = "like",
                targetType = "video",
                targetId = videoId,
                videoId = videoId,
            )
        }
        return count
    }

    fun unlikeVideo(userId: Long, videoId: Long): Long {
        val count = interactions.unlikeVideo(userId, videoId)
        if (count < 0) throw NotFoundException("video not found")
        return count
    }

    fun favorite(userId: Long, videoId: Long): Long {
        val count = interactions.favorite(userId, videoId)
        if (count < 0) throw NotFoundException("video not found")
        track(userId, videoId, "favorite", 3.0)
        return count
    }

    fun unfavorite(userId: Long, videoId: Long): Long {
        val count = interactions.unfavorite(userId, videoId)
        if (count < 0) throw NotFoundException("video not found")
        return count
    }

    fun listComments(videoId: Long, limit: Int, cursor: String?): List<CommentDto> {
        videos.findById(videoId) ?: throw NotFoundException("video not found")
        return interactions.listTopLevelComments(videoId, limit, cursor).map { it.toDto() }
    }

    fun createComment(userId: Long, videoId: Long, content: String, parentId: Long?): CommentDto {
        require(content.isNotBlank() && content.length <= 1000) { "comment must be 1-1000 characters" }
        val video = videos.findById(videoId) ?: throw NotFoundException("video not found")
        if (parentId != null) {
            interactions.getComment(parentId) ?: throw NotFoundException("parent comment not found")
        }
        val id = interactions.createComment(videoId, userId, content.trim(), parentId)
        val row = interactions.getComment(id) ?: throw NotFoundException("comment not found")
        track(userId, videoId, "comment", 4.0)
        // 阶段 7:评论 → 通知视频作者;若为回复,同时通知被回复者
        notifications?.notifyIfNeeded(
            recipientId = video.authorId,
            actorId = userId,
            type = "comment",
            targetType = "video",
            targetId = videoId,
            videoId = videoId,
            content = content.trim().take(140),
        )
        if (parentId != null) {
            interactions.getComment(parentId)?.let { parent ->
                if (parent.userId != video.authorId) {
                    notifications?.notifyIfNeeded(
                        recipientId = parent.userId,
                        actorId = userId,
                        type = "comment",
                        targetType = "comment",
                        targetId = parentId,
                        videoId = videoId,
                        content = content.trim().take(140),
                    )
                }
            }
        }
        return row.toDto()
    }

    fun deleteComment(userId: Long, commentId: Long) {
        val comment = interactions.getComment(commentId) ?: throw NotFoundException("comment not found")
        val video = videos.findById(comment.videoId) ?: throw NotFoundException("video not found")
        if (userId != comment.userId && userId != video.authorId) throw ForbiddenException()
        interactions.deleteComment(commentId)
    }

    fun likeComment(userId: Long, commentId: Long): Long {
        val count = interactions.likeComment(userId, commentId)
        if (count < 0) throw NotFoundException("comment not found")
        // 阶段 7:评论被赞 → 评论作者收到通知
        interactions.getComment(commentId)?.let { c ->
            notifications?.notifyIfNeeded(
                recipientId = c.userId,
                actorId = userId,
                type = "like",
                targetType = "comment",
                targetId = commentId,
                videoId = c.videoId,
            )
        }
        return count
    }

    fun report(userId: Long, targetType: String, targetId: Long, reason: String) {
        require(targetType in setOf("video", "comment", "user", "live")) { "invalid target type" }
        require(reason.isNotBlank() && reason.length <= 1000) { "invalid reason" }
        interactions.report(userId, targetType, targetId, reason)
    }

    // 阶段 8c:like/comment/favorite 已写入 feed_events(见 track 调用);share 在 VideoService.share。

    private fun com.ripple.server.repositories.CommentRow.toDto(): CommentDto {
        val author = users.findById(userId)?.toDto()
            ?: throw NotFoundException("author not found")
        return CommentDto(
            id = id.toString(),
            videoId = videoId.toString(),
            author = author,
            parentId = parentId?.toString(),
            content = content,
            likeCount = likeCount,
            replyCount = replyCount,
            createdAt = createdAt,
        )
    }
}
