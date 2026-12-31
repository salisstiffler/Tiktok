package com.ripple.server.services

import com.ripple.server.config.AppConfig
import com.ripple.server.repositories.LiveRepository
import com.ripple.server.storage.S3Storage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.slf4j.LoggerFactory
import java.io.File

/**
 * 直播回放录制(阶段 8d):开播即后台等待 SRS 出现推流,然后拉取 HTTP-FLV 流,
 * ffmpeg 无损转封装落盘;流断开后(主播停推/下播)将有效文件上传 S3
 * (`replays/{liveId}.mp4`)并写回 lives.replay_url。
 *
 * - 等待推流上限 180s(以 SRS 流列表为准,避免连上空流导致 0 字节挂死);
 * - 看门狗:录制中每秒查 SRS,流消失后宽限 3s 再强制结束 ffmpeg;
 * - 文件 < 100KB 视为无效(空直播)不上传;
 * - 失败仅日志,不影响直播主流程。
 */
class ReplayRecorder(
    private val config: AppConfig,
    private val srs: SrsClient,
    private val s3: S3Storage,
    private val lives: LiveRepository,
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** 开播时调用:立即返回,录制在后台进行。 */
    fun record(liveId: Long, streamKey: String) {
        scope.launch {
            var proc: Process? = null
            try {
                val flvUrl = "http://${config.srsHttpHost}/live/$streamKey.flv"
                if (!waitStreamLive(streamKey)) {
                    log.info("Replay recorder: stream never started for live $liveId, giving up")
                    return@launch
                }
                val tempDir = File(System.getProperty("java.io.tmpdir"), "ripple-replay-$liveId")
                tempDir.mkdirs()
                val flvFile = File(tempDir, "replay.flv")
                val recordLog = File(tempDir, "record.log")
                log.info("Replay recorder: capturing live $liveId from $flvUrl")
                // 先录 FLV(流式格式,增量落盘,被看门狗强杀也不丢已录数据);
                // 录完再无损转封装 MP4(+faststart 需要完整数据,不能边录边写)。
                // 注意:ffmpeg 输出必须重定向到文件——若走未消费的管道,日志写满缓冲区
                // 会把 ffmpeg 阻塞在写日志上,导致收流正常但 0 字节落盘。
                proc = ProcessBuilder(
                    config.ffmpegPath, "-i", flvUrl,
                    "-c", "copy", "-y", flvFile.absolutePath,
                ).redirectErrorStream(true).redirectOutput(recordLog).start()

                // 看门狗:流消失后宽限 ~4s,强制结束录制进程(SRS 可能不立即断开播放器);
                // 顺带每 3s 记录一次落盘大小,便于观察录制进度。
                val watchdog = launch {
                    var missed = 0
                    var ticks = 0
                    while (proc?.isAlive == true) {
                        if (srs.isLive(streamKey)) missed = 0 else missed++
                        if (missed >= 4) { // ~4s 未检测到推流
                            log.info("Replay recorder: live $liveId stream gone, stopping recorder")
                            runCatching { proc!!.destroy() }
                            return@launch
                        }
                        delay(1000)
                        if (++ticks % 3 == 0) log.info("Replay recorder: live $liveId recording, flv=${flvFile.length()} bytes")
                    }
                }
                val recordExit = proc.waitFor()
                watchdog.cancel()
                val flvSize = flvFile.length()
                log.info("Replay recorder: live $liveId recording finished (exit=$recordExit, flv=$flvSize bytes)")

                if (flvSize < MIN_BYTES) {
                    log.warn("Replay recorder: live $liveId produced no usable file ($flvSize bytes); ffmpeg log: ${tailOf(recordLog)}")
                    tempDir.deleteRecursively()
                    return@launch
                }
                // FLV → MP4 无损转封装(尾部损坏时 ffmpeg 会写到断点为止,仍可用)
                val mp4File = File(tempDir, "replay.mp4")
                val remuxLog = File(tempDir, "remux.log")
                val remux = ProcessBuilder(
                    config.ffmpegPath, "-i", flvFile.absolutePath,
                    "-c", "copy", "-movflags", "+faststart", "-y", mp4File.absolutePath,
                ).redirectErrorStream(true).redirectOutput(remuxLog).start().waitFor()
                if (remux != 0 || mp4File.length() < MIN_BYTES) {
                    log.warn("Replay recorder: remux failed for live $liveId (exit=$remux, ${mp4File.length()} bytes); ffmpeg log: ${tailOf(remuxLog)}")
                    tempDir.deleteRecursively()
                    return@launch
                }
                val key = "replays/$liveId.mp4"
                s3.putObject(key, mp4File.readBytes(), "video/mp4")
                lives.updateReplayUrl(liveId, "/media/$key")
                log.info("Replay recorder: uploaded ${mp4File.length()} bytes for live $liveId -> $key")
                tempDir.deleteRecursively()
            } catch (e: Exception) {
                runCatching { proc?.destroy() }
                if (scope.isActive) log.error("Replay recorder failed for live $liveId", e)
            }
        }
    }

    /** 以 SRS 流列表为准轮询推流是否出现(最长 180s,每 2s 一次)。 */
    private suspend fun waitStreamLive(streamKey: String): Boolean {
        repeat(90) {
            if (srs.liveStreamKeys().contains(streamKey)) return true
            delay(2000)
        }
        return false
    }

    /** 取 ffmpeg 日志末尾若干行用于失败诊断。 */
    private fun tailOf(f: File): String = runCatching {
        f.readLines().takeLast(6).joinToString(" | ").take(600)
    }.getOrDefault("<no log>")

    private companion object {
        const val MIN_BYTES = 100_000L
    }
}