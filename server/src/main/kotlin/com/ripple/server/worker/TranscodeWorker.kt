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
 * 转码 Worker(阶段 2;阶段 8c 起多码率):轮询 status=processing 的视频 → 下载源文件 →
 * 探测分辨率 → 按源高度规划码率档(1080p/720p/480p,不放大小源;极小源出单档)→
 * FFmpeg 逐档转码 MP4 + 提取封面 → 上传 S3 → 写入 video_assets(ready=true)→ 视频置 published。
 *
 * 生产环境应独立部署为转码微服务(见架构文档 §3.5),此处内嵌便于开发/演示。
 */
class TranscodeWorker(
    private val config: AppConfig,
    private val videos: VideoRepository,
    private val s3: S3Storage,
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val processing = ConcurrentHashMap.newKeySet<Long>()

    /** 一档输出规格。 */
    private data class VariantSpec(val name: String, val height: Int, val bitrateKbps: Int)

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

            // 2. 探测真实时长与分辨率(ffprobe)。
            val durationMs = probeDurationMs(sourceFile)
            val (srcW, srcH) = probeSize(sourceFile)

            // 3. 多码率:按源高度规划档位(不放大小源;极小源出单档)。
            val variants = planVariants(srcH)
            log.info("Video $videoId source=${srcW}x$srcH -> variants=${variants.map { it.name }}")
            val uploaded = mutableListOf<Triple<VariantSpec, String, Int>>() // spec, assetKey, width
            for (v in variants) {
                val outputFile = File(tempDir, "${v.name}.mp4")
                runFfmpeg(
                    listOf(
                        config.ffmpegPath, "-i", sourceFile.absolutePath,
                        "-vf", "scale=-2:${v.height}",
                        "-c:v", "libx264", "-preset", "veryfast", "-b:v", "${v.bitrateKbps}k",
                        "-c:a", "aac", "-b:a", "128k",
                        "-movflags", "+faststart", "-y", outputFile.absolutePath,
                    )
                )
                val assetKey = "videos/$videoId/${v.name}.mp4"
                s3.putObject(assetKey, outputFile.readBytes(), "video/mp4")
                val w = if (srcH > 0) ((srcW.toDouble() * v.height / srcH).toInt() / 2) * 2 else 0
                uploaded.add(Triple(v, assetKey, w))
            }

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

            // 6. 写入资产(清理旧资产后逐档插入,ready=true)。
            transaction {
                VideoAssets.deleteWhere {
                    Op.build { VideoAssets.videoId eq videoId }
                }
                for ((spec, key, width) in uploaded) {
                    VideoAssets.insert {
                        it[VideoAssets.videoId] = videoId
                        it[VideoAssets.variant] = spec.name
                        it[VideoAssets.playlistUrl] = "/media/$key"
                        it[VideoAssets.bitrateKbps] = spec.bitrateKbps
                        it[VideoAssets.codec] = "h264"
                        it[VideoAssets.width] = width
                        it[VideoAssets.height] = spec.height
                        it[VideoAssets.ready] = true
                    }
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

    /**
     * 按源高度规划输出档位:取不超过源高度的标准档(1080p/720p/480p,10% 容差避免奇数尺寸误杀);
     * 若源极小(无标准档可放),出一档与源同高(取偶数,≥240)。
     */
    private fun planVariants(srcH: Int): List<VariantSpec> {
        val targets = listOf(
            VariantSpec("1080p", 1080, 4500),
            VariantSpec("720p", 720, 2500),
            VariantSpec("480p", 480, 1200),
        ).filter { it.height <= srcH * 1.1 }
        if (targets.isNotEmpty()) return targets
        val h = maxOf(((srcH / 2) * 2), 240)
        return listOf(VariantSpec("${h}p", h, 1000))
    }

    /** 用 ffprobe 解析宽高(探测失败回退 0x0,此时按单档 480p 处理避免除零)。 */
    private fun probeSize(file: File): Pair<Int, Int> = try {
        val process = ProcessBuilder(
            config.ffprobePath, "-v", "error",
            "-select_streams", "v:0",
            "-show_entries", "stream=width,height",
            "-of", "default=noprint_wrappers=1:nokey=1",
            file.absolutePath,
        ).redirectErrorStream(true).start()
        val lines = process.inputStream.bufferedReader().readLines().mapNotNull { it.trim().toIntOrNull() }
        process.waitFor()
        if (lines.size >= 2) lines[0] to lines[1] else 0 to 0
    } catch (e: Exception) {
        log.warn("ffprobe size failed for ${file.name}: ${e.message}")
        0 to 0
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