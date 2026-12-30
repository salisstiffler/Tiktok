package com.ripple.server.repositories

import com.ripple.server.db.VideoAssets
import com.ripple.server.db.Videos
import org.jetbrains.exposed.sql.Op
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.or
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class VideoRow(
    val id: Long,
    val authorId: Long,
    val description: String,
    val status: String,
    val durationMs: Long,
    val coverUrl: String?,
    val likeCount: Long,
    val commentCount: Long,
    val shareCount: Long,
    val favoriteCount: Long,
    val createdAt: Long,
)

fun ResultRow.toVideoRow(): VideoRow = VideoRow(
    id = this[Videos.id],
    authorId = this[Videos.authorId],
    description = this[Videos.description],
    status = this[Videos.status],
    durationMs = this[Videos.durationMs],
    coverUrl = this[Videos.coverUrl],
    likeCount = this[Videos.likeCount],
    commentCount = this[Videos.commentCount],
    shareCount = this[Videos.shareCount],
    favoriteCount = this[Videos.favoriteCount],
    createdAt = this[Videos.createdAt],
)

data class FeedPage(
    val items: List<VideoRow>,
    val nextCursor: String?,
)

data class VideoAssetRow(
    val variant: String,
    val playlistUrl: String,
    val width: Int,
    val height: Int,
    val bitrateKbps: Int,
)

class VideoRepository {

    fun findById(id: Long): VideoRow? =
        transaction { Videos.selectAll().where { Videos.id eq id }.limit(1).firstOrNull()?.toVideoRow() }

    /** 批量筛选存在的视频 id(阶段 8c:埋点事件校验,防垃圾数据)。 */
    fun existingIds(ids: Set<Long>): Set<Long> = transaction {
        if (ids.isEmpty()) return@transaction emptySet()
        Videos.selectAll().where { Videos.id inList ids }.map { it[Videos.id] }.toSet()
    }

    fun create(
        authorId: Long,
        description: String,
        durationMs: Long,
        status: String = "processing",
        sourceKey: String? = null,
    ): Long {
        val now = System.currentTimeMillis()
        return transaction {
            Videos.insert {
                it[Videos.authorId] = authorId
                it[Videos.description] = description
                it[Videos.status] = status
                it[Videos.durationMs] = durationMs
                it[Videos.createdAt] = now
                if (sourceKey != null) it[Videos.sourceKey] = sourceKey
                if (status == "published") it[Videos.publishedAt] = now
            }[Videos.id]
        }
    }

    fun setStatus(id: Long, status: String) = transaction {
        Videos.update({ Videos.id eq id }) {
            it[Videos.status] = status
            if (status == "published") it[Videos.publishedAt] = System.currentTimeMillis()
        }
    }

    fun softDelete(id: Long) = transaction {
        Videos.update({ Videos.id eq id }) { it[Videos.status] = "deleted" }
    }

    fun listByAuthor(authorId: Long, limit: Int): List<VideoRow> = transaction {
        Videos.selectAll().where { (Videos.authorId eq authorId) and (Videos.status eq "published") }
            .orderBy(Videos.createdAt to SortOrder.DESC)
            .limit(limit)
            .map { it.toVideoRow() }
    }

    /** 就绪转码产物(含分辨率/码率,供客户端选择清晰度)。 */
    fun listAssets(videoId: Long): List<VideoAssetRow> = transaction {
        VideoAssets.selectAll().where { (VideoAssets.videoId eq videoId) and (VideoAssets.ready eq true) }
            .map {
                VideoAssetRow(
                    variant = it[VideoAssets.variant],
                    playlistUrl = it[VideoAssets.playlistUrl],
                    width = it[VideoAssets.width],
                    height = it[VideoAssets.height],
                    bitrateKbps = it[VideoAssets.bitrateKbps],
                )
            }
    }

    /** 推荐流(P0):已发布视频按热度(点赞数)降序,游标键集分页。 */
    fun forYou(limit: Int, cursor: String?): FeedPage = transaction {
        val base = Op.build { Videos.status eq "published" }
        val op = cursor?.let { parseCursor(it) }?.let { (likes, id) ->
            base and Op.build {
                (Videos.likeCount less likes) or
                    ((Videos.likeCount eq likes) and (Videos.id less id))
            }
        } ?: base

        val rows = Videos.selectAll().where(op)
            .orderBy(Videos.likeCount to SortOrder.DESC, Videos.id to SortOrder.DESC)
            .limit(limit + 1)
            .map { it.toVideoRow() }
        paginate(rows, limit) { "${it.likeCount}:${it.id}" }
    }

    /** 关注流:所关注作者的最新已发布视频,按时间降序。 */
    fun followingFeed(userId: Long, limit: Int, cursor: String?): FeedPage = transaction {
        val followedIds = com.ripple.server.db.Follows
            .selectAll().where { com.ripple.server.db.Follows.followerId eq userId }
            .map { it[com.ripple.server.db.Follows.followeeId] }
        if (followedIds.isEmpty()) return@transaction FeedPage(emptyList(), null)

        val base = Op.build {
            (Videos.authorId inList followedIds) and (Videos.status eq "published")
        }
        val op = cursor?.let { parseCursor(it) }?.let { (ts, id) ->
            base and Op.build {
                (Videos.createdAt less ts) or
                    ((Videos.createdAt eq ts) and (Videos.id less id))
            }
        } ?: base

        val rows = Videos.selectAll().where(op)
            .orderBy(Videos.createdAt to SortOrder.DESC, Videos.id to SortOrder.DESC)
            .limit(limit + 1)
            .map { it.toVideoRow() }
        paginate(rows, limit) { "${it.createdAt}:${it.id}" }
    }

    private fun paginate(
        rows: List<VideoRow>,
        limit: Int,
        cursorOf: (VideoRow) -> String,
    ): FeedPage {
        val hasMore = rows.size > limit
        val items = rows.take(limit)
        return FeedPage(items, if (hasMore) items.lastOrNull()?.let(cursorOf) else null)
    }

    private fun parseCursor(cursor: String): Pair<Long, Long>? =
        cursor.split(":").takeIf { it.size == 2 }
            ?.let { (a, b) -> a.toLongOrNull()?.let { x -> b.toLongOrNull()?.let { y -> x to y } } }

    fun changeLikeCount(videoId: Long, delta: Int) = transaction {
        Videos.update({ Videos.id eq videoId }) {
            with(SqlExpressionBuilder) {
                it[Videos.likeCount] = Videos.likeCount + delta.toLong()
            }
        }
    }

    fun changeCommentCount(videoId: Long, delta: Int) = transaction {
        Videos.update({ Videos.id eq videoId }) {
            with(SqlExpressionBuilder) {
                it[Videos.commentCount] = Videos.commentCount + delta.toLong()
            }
        }
    }

    fun changeFavoriteCount(videoId: Long, delta: Int) = transaction {
        Videos.update({ Videos.id eq videoId }) {
            with(SqlExpressionBuilder) {
                it[Videos.favoriteCount] = Videos.favoriteCount + delta.toLong()
            }
        }
    }

    /** 分享计数(阶段 3 分享埋点):只增不减,生产应对重复分享去重。 */
    fun increaseShareCount(videoId: Long) = transaction {
        Videos.update({ Videos.id eq videoId }) {
            with(SqlExpressionBuilder) {
                it[Videos.shareCount] = Videos.shareCount + 1
            }
        }
    }
}