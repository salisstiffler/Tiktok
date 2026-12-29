package com.ripple.server.services

import com.ripple.server.config.AppConfig
import com.ripple.server.domain.BadRequestException
import com.ripple.server.domain.NotFoundException
import com.ripple.server.domain.RateLimitException
import com.ripple.server.domain.UploadSessionExpiredException
import com.ripple.server.repositories.UploadRepository
import com.ripple.server.repositories.VideoRepository
import com.ripple.server.storage.S3Storage
import java.io.InputStream
import java.util.UUID

/**
 * 上传流水线服务(阶段 2)。
 * 默认走"服务端中转"模式:upload-intent 签发会话 → 客户端 PUT 原始字节到服务端 → 服务端流式写入 S3 → complete 创建视频。
 * 生产环境可切换为 S3 预签名直传(见 [S3Storage.presignedPutUrl]),规避服务端带宽瓶颈。
 *
 * 状态机:pending(已签发)→ [uploadContent 写入 S3,状态不变] → complete(校验存在,创建视频,置 uploaded)→ Worker 转码 → published。
 */
class UploadService(
    private val config: AppConfig,
    private val uploads: UploadRepository,
    private val videos: VideoRepository,
    private val s3: S3Storage,
) {

    /** 签发上传会话;限流:每用户最多 [AppConfig.maxPendingUploadsPerUser] 个 pending 会话。 */
    fun createIntent(
        userId: Long,
        sizeBytes: Long,
        contentType: String,
        durationMs: Long?,
    ): UploadIntentResult {
        if (sizeBytes !in 1..config.maxUploadBytes) {
            throw BadRequestException("invalid size: must be 1..${config.maxUploadBytes} bytes")
        }
        if (!contentType.startsWith("video/")) throw BadRequestException("contentType must be video/*")
        durationMs?.let {
            if (it < 1 || it > config.maxUploadDurationSec * 1000) {
                throw BadRequestException("duration too long (max ${config.maxUploadDurationSec}s)")
            }
        }

        if (uploads.countPending(userId) >= config.maxPendingUploadsPerUser) {
            throw RateLimitException("too many pending uploads (max ${config.maxPendingUploadsPerUser})")
        }

        val now = System.currentTimeMillis()
        val expiresAt = now + config.uploadIntentTtlSeconds * 1000
        val objectKey = "uploads/$userId/${UUID.randomUUID()}.mp4"
        val uploadId = uploads.create(userId, objectKey, sizeBytes, contentType, expiresAt)

        // 中转模式:上传 URL 指向服务端端点(同源,规避浏览器 CORS/预签名过期)。
        // 直传模式可切换为:s3.presignedPutUrl(objectKey, contentType)
        val uploadUrl = "/api/v1/videos/upload/$uploadId"

        return UploadIntentResult(uploadId, objectKey, uploadUrl, expiresAt, config.maxUploadDurationSec * 1000)
    }

    /**
     * 中转上传:客户端 PUT 原始字节,服务端流式写入 S3。仅写入,不改状态(由 [complete] 校验并置位)。
     */
    fun uploadContent(userId: Long, uploadId: Long, data: InputStream, contentLength: Long) {
        val upload = requirePendingUpload(userId, uploadId)
        if (contentLength != upload.sizeBytes) {
            throw BadRequestException("size mismatch: expected ${upload.sizeBytes}, got $contentLength")
        }
        s3.putObject(upload.objectKey, data, contentLength, upload.contentType)
    }

    /** 完成上传:校验会话 + S3 对象存在 → 创建视频(processing,带 sourceKey)→ 置会话 uploaded。 */
    fun complete(userId: Long, uploadId: Long, description: String): CompleteResult {
        val upload = requirePendingUpload(userId, uploadId)
        if (!s3.exists(upload.objectKey)) {
            throw BadRequestException("file not uploaded yet")
        }
        val videoId = videos.create(
            authorId = userId,
            description = description.trim(),
            durationMs = 0,
            status = "processing",
            sourceKey = upload.objectKey,
        )
        uploads.setStatus(uploadId, "uploaded", videoId = videoId)
        return CompleteResult(videoId, "processing")
    }

    private fun requirePendingUpload(userId: Long, uploadId: Long): com.ripple.server.repositories.UploadRow {
        val upload = uploads.findById(uploadId)?.takeIf { it.userId == userId }
            ?: throw NotFoundException("upload session not found")
        if (upload.status != "pending") throw BadRequestException("upload session already used")
        if (upload.expiresAt < System.currentTimeMillis()) {
            uploads.setStatus(uploadId, "expired")
            throw UploadSessionExpiredException()
        }
        return upload
    }
}

data class UploadIntentResult(
    val uploadId: Long,
    val objectKey: String,
    val uploadUrl: String,
    val expiresAt: Long,
    val maxDurationMs: Long,
)

data class CompleteResult(val videoId: Long, val status: String)