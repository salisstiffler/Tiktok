package com.ripple.server.repositories

import com.ripple.server.db.Hashtags
import com.ripple.server.db.VideoTags
import com.ripple.server.db.Videos
import org.jetbrains.exposed.sql.Op
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.insertIgnore
import org.jetbrains.exposed.sql.lowerCase
import org.jetbrains.exposed.sql.or
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class HashtagRow(
    val id: Long,
    val tag: String,
    val videoCount: Long,
)

/**
 * 搜索与话题仓储(阶段 4)。
 * 开发环境用 ILIKE 模糊匹配;生产建议 pg_trgm GIN 索引(见 V3 迁移注释)。
 */
class SearchRepository {

    /** 视频搜索:描述匹配关键词,已发布,按热度(点赞)排序。 */
    fun searchVideos(query: String, limit: Int, cursor: String?): Pair<List<VideoRow>, String?> = transaction {
        val like = "%${query.replace("%", "\\%") }%"
        val base = Op.build {
            (Videos.status eq "published") and (Videos.description.lowerCase() like like)
        }
        val op = cursor?.split(":")?.takeIf { it.size == 2 }?.let { (a, b) ->
            val likes = a.toLongOrNull() ?: return@let null
            val id = b.toLongOrNull() ?: return@let null
            base and Op.build {
                (Videos.likeCount less likes) or ((Videos.likeCount eq likes) and (Videos.id less id))
            }
        } ?: base

        val rows = Videos.selectAll().where(op)
            .orderBy(Videos.likeCount to SortOrder.DESC, Videos.id to SortOrder.DESC)
            .limit(limit + 1)
            .map { it.toVideoRow() }
        val hasMore = rows.size > limit
        val items = rows.take(limit)
        val next = if (hasMore) "${items.last().likeCount}:${items.last().id}" else null
        items to next
    }

    /** 话题页:按 tag 取视频(时间倒序)。 */
    fun videosByTag(tag: String, limit: Int): List<VideoRow> = transaction {
        val tagId = Hashtags.selectAll().where { Hashtags.tag eq tag.lowercase() }
            .limit(1).firstOrNull()?.get(Hashtags.id) ?: return@transaction emptyList()
        VideoTags.selectAll().where { VideoTags.hashtagId eq tagId }
            .map { it[VideoTags.videoId] }
            .mapNotNull { vid -> Videos.selectAll().where { (Videos.id eq vid) and (Videos.status eq "published") }
                .limit(1).firstOrNull()?.toVideoRow() }
            .sortedByDescending { it.createdAt }
            .let { if (it.size > limit) it.take(limit) else it }
    }

    /** 查找/创建话题,返回 (id, tag)。tag 统一小写存储。 */
    fun upsertHashtag(tag: String): Long = transaction {
        val t = tag.lowercase().trim()
        val existing = Hashtags.selectAll().where { Hashtags.tag eq t }.limit(1).firstOrNull()
        if (existing != null) return@transaction existing[Hashtags.id]
        Hashtags.insertIgnore { it[Hashtags.tag] = t; it[Hashtags.videoCount] = 0 }
        Hashtags.selectAll().where { Hashtags.tag eq t }.limit(1).firstOrNull()?.get(Hashtags.id) ?: -1L
    }

    fun linkVideoTag(videoId: Long, hashtagId: Long) = transaction {
        if (hashtagId <= 0) return@transaction
        val exists = VideoTags.selectAll()
            .where { (VideoTags.videoId eq videoId) and (VideoTags.hashtagId eq hashtagId) }
            .limit(1).firstOrNull()
        if (exists == null) {
            VideoTags.insert {
                it[VideoTags.videoId] = videoId
                it[VideoTags.hashtagId] = hashtagId
            }
            Hashtags.update({ Hashtags.id eq hashtagId }) {
                with(org.jetbrains.exposed.sql.SqlExpressionBuilder) {
                    it[Hashtags.videoCount] = Hashtags.videoCount + 1L
                }
            }
        }
    }

    /** 从文案提取 #话题# 与 #话题(到空白/标点为止),去重。 */
    fun extractHashtags(text: String): List<String> =
        Regex("#([\\p{L}\\p{N}_]{1,32})").findAll(text)
            .map { it.groupValues[1].lowercase() }
            .distinct()
            .toList()

    /** 热门话题(视频数最多的 N 个)。 */
    fun popularTags(limit: Int): List<HashtagRow> = transaction {
        Hashtags.selectAll()
            .orderBy(Hashtags.videoCount to SortOrder.DESC)
            .limit(limit)
            .map { HashtagRow(it[Hashtags.id], it[Hashtags.tag], it[Hashtags.videoCount]) }
    }

    /** 话题前缀建议。 */
    fun suggestTags(prefix: String, limit: Int): List<HashtagRow> = transaction {
        val like = "${prefix.lowercase()}%"
        Hashtags.selectAll().where { Hashtags.tag like like }
            .orderBy(Hashtags.videoCount to SortOrder.DESC)
            .limit(limit)
            .map { HashtagRow(it[Hashtags.id], it[Hashtags.tag], it[Hashtags.videoCount]) }
    }
}