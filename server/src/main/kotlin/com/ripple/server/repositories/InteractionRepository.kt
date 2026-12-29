package com.ripple.server.repositories

import com.ripple.server.db.Comments
import com.ripple.server.db.Favorites
import com.ripple.server.db.Likes
import com.ripple.server.db.ModerationReports
import com.ripple.server.db.Videos
import org.jetbrains.exposed.sql.Op
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.deleteWhere
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.insertIgnore
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class CommentRow(
    val id: Long,
    val videoId: Long,
    val userId: Long,
    val parentId: Long?,
    val content: String,
    val likeCount: Long,
    val replyCount: Long,
    val status: String,
    val createdAt: Long,
)

fun ResultRow.toCommentRow(): CommentRow = CommentRow(
    id = this[Comments.id],
    videoId = this[Comments.videoId],
    userId = this[Comments.userId],
    parentId = this[Comments.parentId],
    content = this[Comments.content],
    likeCount = this[Comments.likeCount],
    replyCount = this[Comments.replyCount],
    status = this[Comments.status],
    createdAt = this[Comments.createdAt],
)

class InteractionRepository {

    // ---------- 点赞 ----------

    fun likeVideo(userId: Long, videoId: Long): Long = transaction {
        if (Videos.selectAll().where { Videos.id eq videoId }.limit(1).firstOrNull() == null) {
            return@transaction -1L // 视频不存在
        }
        val inserted = Likes.insertIgnore {
            it[Likes.userId] = userId
            it[Likes.targetType] = "video"
            it[Likes.targetId] = videoId
            it[Likes.createdAt] = System.currentTimeMillis()
        }
        if (inserted.insertedCount > 0) {
            Videos.update({ Videos.id eq videoId }) {
                with(SqlExpressionBuilder) {
                    it[Videos.likeCount] = Videos.likeCount + 1L
                }
            }
        }
        Videos.selectAll().where { Videos.id eq videoId }.first()[Videos.likeCount]
    }

    fun unlikeVideo(userId: Long, videoId: Long): Long = transaction {
        val deleted = Likes.deleteWhere {
            Op.build {
                (Likes.userId eq userId) and (Likes.targetType eq "video") and (Likes.targetId eq videoId)
            }
        }
        if (deleted > 0) {
            Videos.update({ Videos.id eq videoId }) {
                with(SqlExpressionBuilder) {
                    it[Videos.likeCount] = Videos.likeCount - 1L
                }
            }
        }
        Videos.selectAll().where { Videos.id eq videoId }.first()[Videos.likeCount]
    }

    fun likeComment(userId: Long, commentId: Long): Long = transaction {
        if (Comments.selectAll().where { Comments.id eq commentId }.limit(1).firstOrNull() == null) {
            return@transaction -1L
        }
        val inserted = Likes.insertIgnore {
            it[Likes.userId] = userId
            it[Likes.targetType] = "comment"
            it[Likes.targetId] = commentId
            it[Likes.createdAt] = System.currentTimeMillis()
        }
        if (inserted.insertedCount > 0) {
            Comments.update({ Comments.id eq commentId }) {
                with(SqlExpressionBuilder) {
                    it[Comments.likeCount] = Comments.likeCount + 1L
                }
            }
        }
        Comments.selectAll().where { Comments.id eq commentId }.first()[Comments.likeCount]
    }

    fun isLiked(userId: Long, targetType: String, targetId: Long): Boolean =
        transaction {
            Likes.selectAll().where {
                (Likes.userId eq userId) and (Likes.targetType eq targetType) and (Likes.targetId eq targetId)
            }.limit(1).firstOrNull() != null
        }

    // ---------- 收藏 ----------

    fun favorite(userId: Long, videoId: Long): Long = transaction {
        if (Videos.selectAll().where { Videos.id eq videoId }.limit(1).firstOrNull() == null) return@transaction -1L
        val inserted = Favorites.insertIgnore {
            it[Favorites.userId] = userId
            it[Favorites.videoId] = videoId
            it[Favorites.createdAt] = System.currentTimeMillis()
        }
        if (inserted.insertedCount > 0) {
            Videos.update({ Videos.id eq videoId }) {
                with(SqlExpressionBuilder) {
                    it[Videos.favoriteCount] = Videos.favoriteCount + 1L
                }
            }
        }
        Videos.selectAll().where { Videos.id eq videoId }.first()[Videos.favoriteCount]
    }

    fun unfavorite(userId: Long, videoId: Long): Long = transaction {
        val deleted = Favorites.deleteWhere {
            Op.build {
                (Favorites.userId eq userId) and (Favorites.videoId eq videoId)
            }
        }
        if (deleted > 0) {
            Videos.update({ Videos.id eq videoId }) {
                with(SqlExpressionBuilder) {
                    it[Videos.favoriteCount] = Videos.favoriteCount - 1L
                }
            }
        }
        Videos.selectAll().where { Videos.id eq videoId }.first()[Videos.favoriteCount]
    }

    fun isFavorited(userId: Long, videoId: Long): Boolean =
        transaction {
            Favorites.selectAll().where { (Favorites.userId eq userId) and (Favorites.videoId eq videoId) }
                .limit(1).firstOrNull() != null
        }

    // ---------- 评论 ----------

    fun createComment(videoId: Long, userId: Long, content: String, parentId: Long?): Long =
        transaction {
            val now = System.currentTimeMillis()
            val id = Comments.insert {
                it[Comments.videoId] = videoId
                it[Comments.userId] = userId
                it[Comments.parentId] = parentId
                it[Comments.content] = content
                it[Comments.status] = "visible"
                it[Comments.createdAt] = now
            }[Comments.id]
            if (parentId == null) {
                Videos.update({ Videos.id eq videoId }) {
                    with(SqlExpressionBuilder) {
                        it[Videos.commentCount] = Videos.commentCount + 1L
                    }
                }
            } else {
                Comments.update({ Comments.id eq parentId }) {
                    with(SqlExpressionBuilder) {
                        it[Comments.replyCount] = Comments.replyCount + 1L
                    }
                }
            }
            id
        }

    fun deleteComment(commentId: Long) = transaction {
        val row = Comments.selectAll().where { Comments.id eq commentId }.limit(1).firstOrNull()
            ?: return@transaction
        if (row[Comments.status] == "deleted") return@transaction // 幂等:已删除不再重复扣减
        Comments.update({ Comments.id eq commentId }) { it[Comments.status] = "deleted" }
        // 同步计数器,避免删除后计数虚高
        val parentId = row[Comments.parentId]
        if (parentId == null) {
            Videos.update({ Videos.id eq row[Comments.videoId] }) {
                with(SqlExpressionBuilder) {
                    it[Videos.commentCount] = Videos.commentCount - 1L
                }
            }
        } else {
            Comments.update({ Comments.id eq parentId }) {
                with(SqlExpressionBuilder) {
                    it[Comments.replyCount] = Comments.replyCount - 1L
                }
            }
        }
    }

    fun getComment(commentId: Long): CommentRow? =
        transaction { Comments.selectAll().where { Comments.id eq commentId }.limit(1).firstOrNull()?.toCommentRow() }

    fun listTopLevelComments(videoId: Long, limit: Int, cursor: String?): List<CommentRow> =
        transaction {
            val base = Op.build {
                (Comments.videoId eq videoId) and
                    Comments.parentId.isNull() and
                    (Comments.status eq "visible")
            }
            val op = cursor?.toLongOrNull()?.let { ts ->
                base and Op.build { Comments.createdAt less ts }
            } ?: base
            Comments.selectAll().where(op)
                .orderBy(Comments.createdAt to SortOrder.DESC, Comments.id to SortOrder.DESC)
                .limit(limit)
                .map { it.toCommentRow() }
        }

    // ---------- 举报 ----------

    fun report(reporterId: Long, targetType: String, targetId: Long, reason: String) = transaction {
        ModerationReports.insert {
            it[ModerationReports.reporterId] = reporterId
            it[ModerationReports.targetType] = targetType
            it[ModerationReports.targetId] = targetId
            it[ModerationReports.reason] = reason
            it[ModerationReports.status] = "open"
            it[ModerationReports.createdAt] = System.currentTimeMillis()
        }
        Unit
    }
}