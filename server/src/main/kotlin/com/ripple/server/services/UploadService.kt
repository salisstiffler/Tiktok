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

    private val log = org.slf4j.LoggerFactory.getLogger(javaClass)

    /** 分段拍摄上限:单条视频最多由 10 段拼接(TikTok 单条上限 10 分钟,按段切分足够)。 */
    private val maxSegments = 10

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

    /**
     * 分段拍摄完成(阶段 8):按 uploadIds 顺序校验各段会话 → 从 S3 下载全部段 →
     * FFmpeg concat 拼接为单一 MP4(优先 -c copy 无损拼接,编码不一致时回退重编码)
     * → 上传为单一源对象 → 创建视频(processing)→ 各段会话置 uploaded。
     * 拼接在 complete 内同步完成(-c copy 很快;重编码兜底较慢但保证成功)。
     */
    fun completeSegment(userId: Long, uploadIds: List<Long>, description: String): CompleteResult {
        if (uploadIds.isEmpty() || uploadIds.size > maxSegments) {
            throw BadRequestException("segments must be 1..$maxSegments")
        }
        if (uploadIds.toSet().size != uploadIds.size) {
            throw BadRequestException("duplicate uploadIds")
        }
        val rows = uploadIds.map { id ->
            requirePendingUpload(userId, id).also {
                if (!s3.exists(it.objectKey)) throw BadRequestException("segment $id not uploaded yet")
            }
        }

        val tempDir = java.io.File(System.getProperty("java.io.tmpdir"), "ripple-segments-$userId-${System.currentTimeMillis()}")
        tempDir.mkdirs()
        try {
            // 1. 按顺序下载各段到本地。
            val files = rows.mapIndexed { i, row ->
                val f = java.io.File(tempDir, "seg$i.mp4")
                s3.getObject(row.objectKey).stream.use { input -> f.outputStream().use { output -> input.copyTo(output) } }
                f
            }

            // 2. concat 清单(FFmpeg concat demuxer 要求 file 路径)。
            val listFile = java.io.File(tempDir, "concat.txt")
            listFile.writeText(files.joinToString("\n") { "file '${it.absolutePath.replace("\\", "/")}'\n" })

            // 3. 拼接:优先无损 copy;失败(段间编码参数不一致)回退重编码。
            val merged = java.io.File(tempDir, "merged.mp4")
            val copyOk = runCatching {
                runFfmpeg(
                    listOf(
                        config.ffmpegPath, "-f", "concat", "-safe", "0", "-i", listFile.absolutePath,
                        "-c", "copy", "-movflags", "+faststart", "-y", merged.absolutePath,
                    )
                )
            }.isSuccess
            if (!copyOk || !merged.exists() || merged.length() == 0L) {
                runFfmpeg(
                    listOf(
                        config.ffmpegPath, "-f", "concat", "-safe", "0", "-i", listFile.absolutePath,
                        "-c:v", "libx264", "-preset", "veryfast", "-b:v", "2500k",
                        "-c:a", "aac", "-b:a", "128k",
                        "-movflags", "+faststart", "-y", merged.absolutePath,
                    )
                )
            }
            if (!merged.exists() || merged.length() == 0L) {
                throw RuntimeException("concat produced empty output")
            }

            // 4. 上传拼接产物为单一源对象(与单段上传同目录规范)。
            val objectKey = "uploads/$userId/${UUID.randomUUID()}.mp4"
            s3.putObject(objectKey, merged.readBytes(), "video/mp4")

            // 5. 创建视频(processing,Worker 转码)并回写各段会话。
            val videoId = videos.create(
                authorId = userId,
                description = description.trim(),
                durationMs = 0,
                status = "processing",
                sourceKey = objectKey,
            )
            rows.forEach { uploads.setStatus(it.id, "uploaded", videoId = videoId) }
            return CompleteResult(videoId, "processing")
        } finally {
            tempDir.deleteRecursively()
        }
    }

    /** 运行 ffmpeg 命令,非零退出码抛异常。 */
    private fun runFfmpeg(cmd: List<String>) {
        val process = ProcessBuilder(cmd).redirectErrorStream(true).start()
        val output = process.inputStream.bufferedReader().readText()
        val code = process.waitFor()
        if (code != 0) throw RuntimeException("ffmpeg failed (exit=$code): ${output.takeLast(300)}")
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