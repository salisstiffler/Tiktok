package com.ripple.server.worker

import com.ripple.server.config.AppConfig
import com.ripple.server.db.VideoAssets
import com.ripple.server.db.Videos
import com.ripple.server.repositories.VideoRepository
import com.ripple.server.storage.S3Storage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.jetbrains.exposed.sql.Op
import org.jetbrains.exposed.sql.deleteWhere
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update
import org.slf4j.LoggerFactory
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * 转码 Worker(阶段 2):轮询 status=processing 的视频 → 下载源文件 → FFmpeg 转码 720p MP4 + 提取封面
 * → 上传 S3 → 写入 video_assets(ready=true)→ 视频置 published。
 *
 * 当前为单码率 MP4(video_player 在 Web/Android 均可直接播放);HLS 多码率自适应留待后续接入自适应播放器。
 * 生产环境应独立部署为转码微服务(见架构文档 §3.5),此处内嵌便于开发/演示。
 */
class TranscodeWorker(
    private val config: AppConfig,
    private val videos: VideoRepository,
    private val s3: S3Storage,
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val processing = ConcurrentHashMap.newKeySet<Long>()

    fun start(scope: CoroutineScope) {
        if (!config.transcodeEnabled) {
            log.info("TranscodeWorker disabled (TRANSCODE_ENABLED=false)")
            return
        }
        scope.launch(Dispatchers.IO) {
            log.info("TranscodeWorker started (interval=${config.transcodeIntervalSeconds}s)")
            while (true) {
                try {
                    processQueue()
                } catch (e: Exception) {
                    log.error("TranscodeWorker loop error", e)
                }
                delay(config.transcodeIntervalSeconds * 1000)
            }
        }
    }

    private fun processQueue() {
        val pending = transaction {
            Videos.selectAll()
                .where { Videos.status eq "processing" }
                .limit(5)
                .map { it[Videos.id] to it[Videos.sourceKey] }
                .filter { it.second != null }
                .map { (id, key) -> id to key!! }
        }

        pending.forEach { (videoId, sourceKey) ->
            if (processing.add(videoId)) {
                try {
                    transcode(videoId, sourceKey)
                } catch (e: Exception) {
                    log.error("Transcode failed for video $videoId", e)
                    transaction { Videos.update({ Videos.id eq videoId }) { it[Videos.status] = "failed" } }
                } finally {
                    processing.remove(videoId)
                }
            }
        }
    }

    private fun transcode(videoId: Long, sourceKey: String) {
        log.info("Transcoding video $videoId from $sourceKey")
        val tempDir = File(System.getProperty("java.io.tmpdir"), "ripple-transcode-$videoId")
        tempDir.mkdirs()
        val sourceFile = File(tempDir, "source.mp4")

        try {
            // 1. 下载源文件。
            val obj = s3.getObject(sourceKey)
            obj.stream.use { input ->
                sourceFile.outputStream().use { output -> input.copyTo(output) }
            }

            // 2. 探测真实时长(ffprobe)。
            val durationMs = probeDurationMs(sourceFile)

            // 3. 转码 720p MP4(H.264 + AAC,faststart 便于流式播放)。
            val outputFile = File(tempDir, "720p.mp4")
            runFfmpeg(
                listOf(
                    config.ffmpegPath, "-i", sourceFile.absolutePath,
                    "-vf", "scale=1280:720",
                    "-c:v", "libx264", "-preset", "veryfast", "-b:v", "2500k",
                    "-c:a", "aac", "-b:a", "128k",
                    "-movflags", "+faststart", "-y", outputFile.absolutePath,
                )
            )

            // 4. 上传 MP4 到 S3。
            val assetKey = "videos/$videoId/720p.mp4"
            s3.putObject(assetKey, outputFile.readBytes(), "video/mp4")

            // 5. 提取封面(第 1 秒一帧);失败不阻塞发布。
            val coverFile = File(tempDir, "cover.jpg")
            runCatching {
                runFfmpeg(
                    listOf(
                        config.ffmpegPath, "-i", sourceFile.absolutePath,
                        "-ss", "00:00:01", "-vframes", "1", "-q:v", "2", "-y", coverFile.absolutePath,
                    )
                )
            }
            val coverKey = "videos/$videoId/cover.jpg"
            if (coverFile.exists() && coverFile.length() > 0) {
                s3.putObject(coverKey, coverFile.readBytes(), "image/jpeg")
            }

            // 6. 写入资产(清理旧资产后插入,ready=true)。
            transaction {
                VideoAssets.deleteWhere {
                    Op.build { VideoAssets.videoId eq videoId }
                }
                VideoAssets.insert {
                    it[VideoAssets.videoId] = videoId
                    it[VideoAssets.variant] = "720p"
                    it[VideoAssets.playlistUrl] = "/media/$assetKey"
                    it[VideoAssets.bitrateKbps] = 2500
                    it[VideoAssets.codec] = "h264"
                    it[VideoAssets.width] = 1280
                    it[VideoAssets.height] = 720
                    it[VideoAssets.ready] = true
                }
            }

            // 7. 发布:置 published + 时长 + 封面。
            transaction {
                Videos.update({ Videos.id eq videoId }) {
                    it[Videos.status] = "published"
                    it[Videos.durationMs] = durationMs
                    it[Videos.coverUrl] = if (coverFile.exists() && coverFile.length() > 0) "/media/$coverKey" else null
                    it[Videos.publishedAt] = System.currentTimeMillis()
                }
            }
            log.info("Transcode complete for video $videoId (duration=${durationMs}ms)")
        } finally {
            tempDir.deleteRecursively()
        }
    }

    /** 运行 ffmpeg 命令,非零退出码抛异常(附带 stderr 摘要)。 */
    private fun runFfmpeg(cmd: List<String>) {
        val process = ProcessBuilder(cmd).redirectErrorStream(true).start()
        val output = process.inputStream.bufferedReader().readText()
        val code = process.waitFor()
        if (code != 0) throw RuntimeException("ffmpeg failed (exit=$code): ${output.takeLast(500)}")
    }

    /** 用 ffprobe 解析媒体时长(毫秒);解析失败回退 0。 */
    private fun probeDurationMs(file: File): Long = try {
        val process = ProcessBuilder(
            config.ffprobePath, "-v", "error",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1",
            file.absolutePath,
        ).redirectErrorStream(true).start()
        val out = process.inputStream.bufferedReader().readText().trim()
        process.waitFor()
        out.toDoubleOrNull()?.let { (it * 1000).toLong() } ?: 0L
    } catch (e: Exception) {
        log.warn("ffprobe failed for ${file.name}: ${e.message}")
        0L
    }
}