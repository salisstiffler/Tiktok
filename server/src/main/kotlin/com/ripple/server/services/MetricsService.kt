package com.ripple.server.services

import com.ripple.server.db.Comments
import com.ripple.server.db.Conversations
import com.ripple.server.db.FeedEvents
import com.ripple.server.db.Favorites
import com.ripple.server.db.Follows
import com.ripple.server.db.Likes
import com.ripple.server.db.Lives
import com.ripple.server.db.LiveGifts
import com.ripple.server.db.LiveMessages
import com.ripple.server.db.Messages
import com.ripple.server.db.ModerationReports
import com.ripple.server.db.Users
import com.ripple.server.db.VideoAssets
import com.ripple.server.db.VideoUploads
import com.ripple.server.db.Videos
import kotlinx.serialization.Serializable
import org.jetbrains.exposed.sql.selectAll
import org.jetbrains.exposed.sql.transactions.transaction

/**
 * 运维指标快照(阶段 9 监控告警完善)。
 * 通过 `GET /admin/metrics`(X-Admin-Key 鉴权)暴露,供监控面板/告警轮询。
 * 所有计数来自 PostgreSQL 实时聚合;依赖健康(DB / SRS)单独探测,互不阻塞。
 */
@Serializable
data class MetricsSnapshot(
    val timestamp: Long,
    val uptimeSeconds: Long,
    val users: UserMetrics,
    val videos: VideoMetrics,
    val uploads: UploadMetrics,
    val interactions: InteractionMetrics,
    val social: SocialMetrics,
    val live: LiveMetrics,
    val monetization: MonetizationMetrics,
    val moderation: ModerationMetrics,
    val dependencies: DependencyHealth,
    /** 阶段 8 · L166:客户端体验指标(首帧/冷启动时延分位数);无样本时为空 map。 */
    val clientPerformance: Map<String, MetricSummary>,
)

@Serializable
data class UserMetrics(
    val total: Long,
    val active: Long,
    val banned: Long,
    val newLast7Days: Long,
    val teenModeEnabled: Long,
)

@Serializable
data class VideoMetrics(
    val total: Long,
    val published: Long,
    val newLast24h: Long,
    val assetsReady: Long,
)

@Serializable
data class UploadMetrics(
    val total: Long,
    val pending: Long,
    val uploaded: Long,
    val failed: Long,
)

@Serializable
data class InteractionMetrics(
    val likes: Long,
    val comments: Long,
    val favorites: Long,
    val feedEvents: Long,
)

@Serializable
data class SocialMetrics(
    val follows: Long,
    val conversations: Long,
    val messages: Long,
)

@Serializable
data class LiveMetrics(
    val totalLives: Long,
    val livingNow: Long,
    val liveMessages: Long,
    val srsReachable: Boolean,
)

@Serializable
data class MonetizationMetrics(
    val giftsSent: Long,
    val coinVolume: Long,
)

@Serializable
data class ModerationMetrics(
    val reports: Long,
    val reportsPending: Long,
)

@Serializable
data class DependencyHealth(
    val database: Boolean,
    val srs: Boolean,
)

/** 指标采集:单次快照聚合(实时 COUNT/SUM),DB 失败时降级为 0 并标记 database=false。 */
class MetricsService(
    private val srsClient: SrsClient,
    private val clientMetrics: ClientMetricsCollector = ClientMetricsCollector(),
) {

    private val startupMs = System.currentTimeMillis()
    private val dayMs = 86_400_000L

    fun snapshot(): MetricsSnapshot {
        val now = System.currentTimeMillis()
        val weekAgo = now - 7 * dayMs
        val dayAgo = now - dayMs

        var dbOk = true
        var usersTotal = 0L; var usersActive = 0L; var usersBanned = 0L; var usersNew7d = 0L; var usersTeen = 0L
        var videosTotal = 0L; var videosPublished = 0L; var videosNew24h = 0L; var assetsReady = 0L
        var uploadsTotal = 0L; var uploadsPending = 0L; var uploadsUploaded = 0L; var uploadsFailed = 0L
        var likes = 0L; var comments = 0L; var favorites = 0L; var feedEvents = 0L
        var follows = 0L; var conversations = 0L; var messages = 0L
        var livesTotal = 0L; var livesLiving = 0L; var liveMessages = 0L
        var giftsSent = 0L; var coinVolume = 0L
        var reports = 0L; var reportsPending = 0L

        try {
            transaction {
                usersTotal = Users.selectAll().count()
                usersActive = Users.selectAll().where { Users.status eq "active" }.count()
                usersBanned = Users.selectAll().where { Users.status eq "banned" }.count()
                usersNew7d = Users.selectAll().where { Users.createdAt greaterEq weekAgo }.count()
                usersTeen = Users.selectAll().where { Users.teenMode eq true }.count()

                videosTotal = Videos.selectAll().count()
                videosPublished = Videos.selectAll().where { Videos.status eq "published" }.count()
                videosNew24h = Videos.selectAll().where { Videos.createdAt greaterEq dayAgo }.count()
                assetsReady = VideoAssets.selectAll().where { VideoAssets.ready eq true }.count()

                uploadsTotal = VideoUploads.selectAll().count()
                uploadsPending = VideoUploads.selectAll().where { VideoUploads.status eq "pending" }.count()
                uploadsUploaded = VideoUploads.selectAll().where { VideoUploads.status eq "uploaded" }.count()
                uploadsFailed = VideoUploads.selectAll().where { VideoUploads.status eq "failed" }.count()

                likes = Likes.selectAll().count()
                comments = Comments.selectAll().count()
                favorites = Favorites.selectAll().count()
                feedEvents = FeedEvents.selectAll().count()

                follows = Follows.selectAll().count()
                conversations = Conversations.selectAll().count()
                messages = Messages.selectAll().count()

                livesTotal = Lives.selectAll().count()
                livesLiving = Lives.selectAll().where { Lives.status eq "living" }.count()
                liveMessages = LiveMessages.selectAll().count()

                giftsSent = LiveGifts.selectAll().count()
                coinVolume = exec("SELECT COALESCE(SUM(coin_total),0) AS s FROM live_gifts") { rs ->
                    if (rs.next()) rs.getLong("s") else 0L
                } ?: 0L

                reports = ModerationReports.selectAll().count()
                reportsPending = ModerationReports.selectAll().where { ModerationReports.status eq "pending" }.count()
            }
        } catch (e: Exception) {
            dbOk = false
        }

        val srsOk = srsClient.ping()

        return MetricsSnapshot(
            timestamp = now,
            uptimeSeconds = (now - startupMs) / 1000,
            users = UserMetrics(usersTotal, usersActive, usersBanned, usersNew7d, usersTeen),
            videos = VideoMetrics(videosTotal, videosPublished, videosNew24h, assetsReady),
            uploads = UploadMetrics(uploadsTotal, uploadsPending, uploadsUploaded, uploadsFailed),
            interactions = InteractionMetrics(likes, comments, favorites, feedEvents),
            social = SocialMetrics(follows, conversations, messages),
            live = LiveMetrics(livesTotal, livesLiving, liveMessages, srsOk),
            monetization = MonetizationMetrics(giftsSent, coinVolume),
            moderation = ModerationMetrics(reports, reportsPending),
            dependencies = DependencyHealth(dbOk, srsOk),
            clientPerformance = clientMetrics.summary(),
        )
    }
}