package com.ripple.server.repositories

import com.ripple.server.db.Lives
import org.jetbrains.exposed.sql.ResultRow
import org.jetbrains.exposed.sql.SortOrder
import org.jetbrains.exposed.sql.SqlExpressionBuilder
import org.jetbrains.exposed.sql.and
import org.jetbrains.exposed.sql.insert
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction
import org.jetbrains.exposed.sql.update
import java.security.SecureRandom

data class LiveRow(
    val id: Long,
    val anchorId: Long,
    val title: String,
    val status: String,
    val streamKey: String,
    val viewerPeak: Int,
    val startedAt: Long,
    val endedAt: Long?,
    /** 阶段 8d:直播回放 URL(未生成时为 null)。 */
    val replayUrl: String? = null,
)

fun ResultRow.toLiveRow(): LiveRow = LiveRow(
    id = this[Lives.id],
    anchorId = this[Lives.anchorId],
    title = this[Lives.title],
    status = this[Lives.status],
    streamKey = this[Lives.streamKey],
    viewerPeak = this[Lives.viewerPeak],
    startedAt = this[Lives.startedAt],
    endedAt = this[Lives.endedAt],
    replayUrl = this[Lives.replayUrl],
)

/**
 * 直播仓储(阶段 6)。
 * 开发模式:服务端只管理直播元数据与信令;真实推拉流需 RTMP 服务(SRS/nginx-rtmp),
 * 见 docs/01-architecture.md §3.6 与 TODO(生产)。
 */
class LiveRepository {

    private val random = SecureRandom()

    fun create(anchorId: Long, title: String): LiveRow = transaction {
        val key = ByteArray(16).also { random.nextBytes(it) }
            .joinToString("") { "%02x".format(it) }
        val id = Lives.insert {
            it[Lives.anchorId] = anchorId
            it[Lives.title] = title.trim().ifEmpty { "主播的直播间" }
            it[Lives.status] = "living"
            it[Lives.streamKey] = key
            it[Lives.viewerPeak] = 0
            it[Lives.startedAt] = System.currentTimeMillis()
        }[Lives.id]
        Lives.selectAll().where { Lives.id eq id }.limit(1).first().toLiveRow()
    }

    fun findById(id: Long): LiveRow? =
        transaction { Lives.selectAll().where { Lives.id eq id }.limit(1).firstOrNull()?.toLiveRow() }

    /** 直播广场:进行中的直播,按开播时间倒序。 */
    fun listLiving(limit: Int): List<LiveRow> = transaction {
        Lives.selectAll().where { Lives.status eq "living" }
            .orderBy(Lives.startedAt to SortOrder.DESC)
            .limit(limit)
            .map { it.toLiveRow() }
    }

    fun end(id: Long) = transaction {
        Lives.update({ Lives.id eq id }) {
            it[Lives.status] = "ended"
            it[Lives.endedAt] = System.currentTimeMillis()
        }
    }

    /** 阶段 8d:回放生成完毕后写入 URL。 */
    fun updateReplayUrl(id: Long, url: String) = transaction {
        Lives.update({ Lives.id eq id }) { it[Lives.replayUrl] = url }
    }

    /** 在线人数峰值更新(读-比-写,开发模式足够;生产用 Redis 计数,见 LiveService)。 */
    fun bumpViewerPeak(id: Long, viewers: Int) = transaction {
        val current = Lives.selectAll().where { Lives.id eq id }.limit(1).firstOrNull()
            ?.get(Lives.viewerPeak) ?: return@transaction
        if (viewers > current) {
            Lives.update({ Lives.id eq id }) { it[Lives.viewerPeak] = viewers }
        }
    }
}