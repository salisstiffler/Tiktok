package com.ripple.server.repositories

import com.ripple.server.db.VideoUploads
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update

data class UploadRow(
    val id: Long,
    val userId: Long,
    val objectKey: String,
    val status: String,
    val sizeBytes: Long,
    val contentType: String,
    val videoId: Long?,
    val expiresAt: Long,
    val createdAt: Long,
    val updatedAt: Long,
)

fun ResultRow.toUploadRow(): UploadRow = UploadRow(
    id = this[VideoUploads.id],
    userId = this[VideoUploads.userId],
    objectKey = this[VideoUploads.objectKey],
    status = this[VideoUploads.status],
    sizeBytes = this[VideoUploads.sizeBytes],
    contentType = this[VideoUploads.contentType],
    videoId = this[VideoUploads.videoId],
    expiresAt = this[VideoUploads.expiresAt],
    createdAt = this[VideoUploads.createdAt],
    updatedAt = this[VideoUploads.updatedAt],
)

class UploadRepository {

    fun findById(id: Long): UploadRow? =
        transaction { VideoUploads.selectAll().where { VideoUploads.id eq id }.limit(1).firstOrNull()?.toUploadRow() }

    fun create(
        userId: Long,
        objectKey: String,
        sizeBytes: Long,
        contentType: String,
        expiresAt: Long,
    ): Long {
        val now = System.currentTimeMillis()
        return transaction {
            VideoUploads.insert {
                it[VideoUploads.userId] = userId
                it[VideoUploads.objectKey] = objectKey
                it[VideoUploads.status] = "pending"
                it[VideoUploads.sizeBytes] = sizeBytes
                it[VideoUploads.contentType] = contentType
                it[VideoUploads.expiresAt] = expiresAt
                it[VideoUploads.createdAt] = now
                it[VideoUploads.updatedAt] = now
            }[VideoUploads.id]
        }
    }

    fun setStatus(id: Long, status: String, sizeBytes: Long? = null, videoId: Long? = null) = transaction {
        val now = System.currentTimeMillis()
        VideoUploads.update({ VideoUploads.id eq id }) {
            it[VideoUploads.status] = status
            it[VideoUploads.updatedAt] = now
            if (sizeBytes != null) it[VideoUploads.sizeBytes] = sizeBytes
            if (videoId != null) it[VideoUploads.videoId] = videoId
        }
    }

    fun countPending(userId: Long): Long = transaction {
        VideoUploads.selectAll().where {
            (VideoUploads.userId eq userId) and (VideoUploads.status eq "pending")
        }.count()
    }

    /** 过期清理:把 pending 且已过期的会话标记为 expired,返回被清理的数量。 */
    fun expireStale(): Int {
        val now = System.currentTimeMillis()
        return transaction {
            VideoUploads.update({
                (VideoUploads.status eq "pending") and (VideoUploads.expiresAt less now)
            }) {
                it[VideoUploads.status] = "expired"
                it[VideoUploads.updatedAt] = now
            }
        }
    }
}