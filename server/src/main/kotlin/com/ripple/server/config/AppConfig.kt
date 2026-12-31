package com.ripple.server.config

/**
 * 12-factor 配置:全部来自环境变量,带开发默认值。
 * 生产环境必须覆盖 JWT_SECRET / 数据库口令 / S3 密钥。
 */
data class AppConfig(
    val port: Int,
    val jwtSecret: String,
    val jwtIssuer: String,
    val accessTtlSeconds: Long,
    val refreshTtlSeconds: Long,
    val dbUrl: String,
    val dbUser: String,
    val dbPassword: String,
    val dbPoolSize: Int,
    val redisUri: String,
    val s3Endpoint: String,
    val s3Region: String,
    val s3Bucket: String,
    val s3AccessKey: String,
    val s3SecretKey: String,
    val seedDemoData: Boolean,
    // ---- 阶段 2:上传与转码 ----
    val transcodeEnabled: Boolean,
    val transcodeIntervalSeconds: Long,
    val ffmpegPath: String,
    val ffprobePath: String,
    val maxUploadBytes: Long,
    val maxUploadDurationSec: Long,
    val uploadIntentTtlSeconds: Long,
    val maxPendingUploadsPerUser: Int,
    // ---- 阶段 9:SRS 流媒体服务器 ----
    /** RTMP 推流地址主机(主播用 OBS/ffmpeg 推流)。 */
    val srsRtmpHost: String,
    /** HTTP 服务主机(HLS/FLV 拉流);开发环境映射 SRS 容器 8080 → 宿主 8088。 */
    val srsHttpHost: String,
    /** SRS HTTP API 基址(查询推流状态)。 */
    val srsApiBase: String,
    // ---- 阶段 8b:FCM 推送 ----
    /** FCM 项目 ID;与凭证同时配置才启用 FcmPushDispatcher,否则用 LoggingPushDispatcher。 */
    val fcmProjectId: String,
    /** 服务账号凭证:内联 JSON 或文件路径(private_key 为 PKCS#8 PEM)。 */
    val fcmCredentials: String,
    /** OAuth2 token 端点(E2E 可指向本地 mock)。 */
    val fcmTokenUri: String,
    /** FCM API 基址(E2E 可指向本地 mock)。 */
    val fcmApiBase: String,
    // ---- 账号封禁/管理 ----
    /** 管理端 API 密钥(X-Admin-Key 头);生产环境必须覆盖,留空则管理端点全部拒绝。 */
    val adminApiKey: String,
) {
    companion object {
        private fun env(name: String, default: String): String =
            System.getenv(name)?.takeIf { it.isNotBlank() } ?: default

        fun load(): AppConfig = AppConfig(
            port = env("PORT", "8080").toInt(),
            jwtSecret = env("JWT_SECRET", "ripple-dev-secret-key-change-me-in-production-0123456789"),
            jwtIssuer = env("JWT_ISSUER", "ripple"),
            accessTtlSeconds = env("JWT_ACCESS_TTL", "900").toLong(),
            refreshTtlSeconds = env("JWT_REFRESH_TTL", "2592000").toLong(),
            dbUrl = env("DATABASE_URL", "jdbc:postgresql://localhost:5432/ripple"),
            dbUser = env("DATABASE_USER", "ripple"),
            dbPassword = env("DATABASE_PASSWORD", "ripple_dev_only"),
            dbPoolSize = env("DATABASE_POOL_SIZE", "10").toInt(),
            redisUri = env("REDIS_URL", "redis://localhost:6379"),
            s3Endpoint = env("S3_ENDPOINT", "http://localhost:9000"),
            s3Region = env("S3_REGION", "us-east-1"),
            s3Bucket = env("S3_BUCKET", "ripple-dev"),
            s3AccessKey = env("S3_ACCESS_KEY", "ripple_admin"),
            s3SecretKey = env("S3_SECRET_KEY", "ripple_dev_only_123"),
            seedDemoData = env("SEED_DEMO", "false").equals("true", ignoreCase = true),
            transcodeEnabled = env("TRANSCODE_ENABLED", "true").equals("true", ignoreCase = true),
            transcodeIntervalSeconds = env("TRANSCODE_INTERVAL", "3").toLong(),
            ffmpegPath = env("FFMPEG_PATH", "ffmpeg"),
            ffprobePath = env("FFPROBE_PATH", "ffprobe"),
            maxUploadBytes = env("MAX_UPLOAD_BYTES", "524288000").toLong(),          // 500 MB
            maxUploadDurationSec = env("MAX_UPLOAD_DURATION", "600").toLong(),        // 10 分钟
            uploadIntentTtlSeconds = env("UPLOAD_INTENT_TTL", "900").toLong(),        // 15 分钟
            maxPendingUploadsPerUser = env("MAX_PENDING_UPLOADS", "5").toInt(),
            srsRtmpHost = env("SRS_RTMP_HOST", "localhost:1935"),
            srsHttpHost = env("SRS_HTTP_HOST", "localhost:8088"),
            srsApiBase = env("SRS_API_BASE", "http://localhost:1985"),
            fcmProjectId = env("FCM_PROJECT_ID", ""),
            fcmCredentials = env("FCM_CREDENTIALS", ""),
            fcmTokenUri = env("FCM_TOKEN_URI", "https://oauth2.googleapis.com/token"),
            fcmApiBase = env("FCM_API_BASE", "https://fcm.googleapis.com"),
            adminApiKey = env("ADMIN_API_KEY", "ripple-admin-dev-key"),
        )
    }
}
