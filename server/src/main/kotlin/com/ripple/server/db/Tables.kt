package com.ripple.server.db

import org.jetbrains.exposed.sql.Table

/** Exposed 表定义,与 V1__init.sql 一一对应。 */

object Users : Table("users") {
    val id = long("id").autoIncrement()
    val username = varchar("username", 64)
    val phone = varchar("phone", 32).nullable()
    val email = varchar("email", 255).nullable()
    val passwordHash = varchar("password_hash", 255).nullable()
    val nickname = varchar("nickname", 64)
    val avatarUrl = text("avatar_url").nullable()
    val bio = text("bio")
    val status = varchar("status", 16)
    val banReason = text("ban_reason").nullable()
    /** 阶段 7f:青少年模式开关与 PIN(SHA-256 hex)。 */
    val teenMode = bool("teen_mode").default(false)
    val teenModePin = varchar("teen_mode_pin", 64).nullable()
    val followerCount = long("follower_count")
    val followingCount = long("following_count")
    val coinBalance = long("coin_balance")
    val createdAt = long("created_at")
    val updatedAt = long("updated_at")
    override val primaryKey = PrimaryKey(id)
}

object RefreshTokens : Table("refresh_tokens") {
    val id = long("id").autoIncrement()
    val jti = varchar("jti", 64)
    val userId = long("user_id").references(Users.id)
    val expiresAt = long("expires_at")
    val revoked = bool("revoked")
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object Videos : Table("videos") {
    val id = long("id").autoIncrement()
    val authorId = long("author_id").references(Users.id)
    val description = text("description")
    val status = varchar("status", 24)
    val durationMs = long("duration_ms")
    val coverUrl = text("cover_url").nullable()
    val sourceKey = text("source_key").nullable()
    val likeCount = long("like_count")
    val commentCount = long("comment_count")
    val shareCount = long("share_count")
    val favoriteCount = long("favorite_count")
    val createdAt = long("created_at")
    val publishedAt = long("published_at").nullable()
    override val primaryKey = PrimaryKey(id)
}

object VideoAssets : Table("video_assets") {
    val id = long("id").autoIncrement()
    val videoId = long("video_id").references(Videos.id)
    val variant = varchar("variant", 16)
    val playlistUrl = text("playlist_url")
    val bitrateKbps = integer("bitrate_kbps")
    val codec = varchar("codec", 16)
    val width = integer("width")
    val height = integer("height")
    val ready = bool("ready")
    override val primaryKey = PrimaryKey(id)
}

/** 视频上传会话(V2__video_uploads.sql)。status: pending|uploaded|transcoding|published|failed|expired。 */
object VideoUploads : Table("video_uploads") {
    val id = long("id").autoIncrement()
    val userId = long("user_id").references(Users.id)
    val objectKey = text("object_key")
    val status = varchar("status", 16)
    val sizeBytes = long("size_bytes")
    val contentType = varchar("content_type", 64)
    val videoId = long("video_id").nullable()
    val expiresAt = long("expires_at")
    val createdAt = long("created_at")
    val updatedAt = long("updated_at")
    override val primaryKey = PrimaryKey(id)
}

object Follows : Table("follows") {
    val id = long("id").autoIncrement()
    val followerId = long("follower_id").references(Users.id)
    val followeeId = long("followee_id").references(Users.id)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

/** 用户拉黑(V6__blocks.sql)。blockerId 拉黑了 blockedId,单向生效。 */
object UserBlocks : Table("user_blocks") {
    val id = long("id").autoIncrement()
    val blockerId = long("blocker_id").references(Users.id)
    val blockedId = long("blocked_id").references(Users.id)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object Likes : Table("likes") {
    val id = long("id").autoIncrement()
    val userId = long("user_id").references(Users.id)
    val targetType = varchar("target_type", 16)
    val targetId = long("target_id")
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object Favorites : Table("favorites") {
    val id = long("id").autoIncrement()
    val userId = long("user_id").references(Users.id)
    val videoId = long("video_id").references(Videos.id)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object Comments : Table("comments") {
    val id = long("id").autoIncrement()
    val videoId = long("video_id").references(Videos.id)
    val userId = long("user_id").references(Users.id)
    val parentId = long("parent_id").nullable()
    val content = text("content")
    val likeCount = long("like_count")
    val replyCount = long("reply_count")
    val status = varchar("status", 16)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object Conversations : Table("conversations") {
    val id = long("id").autoIncrement()
    val type = varchar("type", 16)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object ConversationMembers : Table("conversation_members") {
    val id = long("id").autoIncrement()
    val conversationId = long("conversation_id").references(Conversations.id)
    val userId = long("user_id").references(Users.id)
    val lastReadAt = long("last_read_at")
    override val primaryKey = PrimaryKey(id)
}

object Messages : Table("messages") {
    val id = long("id").autoIncrement()
    val conversationId = long("conversation_id").references(Conversations.id)
    val senderId = long("sender_id").references(Users.id)
    val contentType = varchar("content_type", 16)
    val content = text("content")
    val status = varchar("status", 16)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object Lives : Table("lives") {
    val id = long("id").autoIncrement()
    val anchorId = long("anchor_id").references(Users.id)
    val title = varchar("title", 128)
    val status = varchar("status", 16)
    val streamKey = varchar("stream_key", 64)
    val viewerPeak = integer("viewer_peak")
    val startedAt = long("started_at")
    val endedAt = long("ended_at").nullable()
    /** 阶段 8d:直播回放 URL(S3 媒体代理路径;未生成时为 null)。 */
    val replayUrl = varchar("replay_url", 512).nullable()
    override val primaryKey = PrimaryKey(id)
}

/** 礼物目录(V5__gifts.sql)。icon 为 emoji;coinPrice 为金币单价。 */
object Gifts : Table("gifts") {
    val id = long("id").autoIncrement()
    val name = varchar("name", 64)
    val icon = varchar("icon", 16)
    val coinPrice = integer("coin_price")
    val sortOrder = integer("sort_order")
    val enabled = bool("enabled")
    override val primaryKey = PrimaryKey(id)
}

/** 礼物发送记录(V5__gifts.sql)。receiverId = 直播主播。 */
object LiveGifts : Table("live_gifts") {
    val id = long("id").autoIncrement()
    val liveId = long("live_id").references(Lives.id)
    val senderId = long("sender_id").references(Users.id)
    val receiverId = long("receiver_id").references(Users.id)
    val giftId = long("gift_id").references(Gifts.id)
    val giftCount = integer("gift_count")
    val coinTotal = integer("coin_total")
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

/** 弹幕持久化(V7__live_messages.sql)。username/nickname 为发送时快照;礼物弹幕 giftName 非空。 */
object LiveMessages : Table("live_messages") {
    val id = long("id").autoIncrement()
    val liveId = long("live_id").references(Lives.id)
    val userId = long("user_id").references(Users.id)
    val username = varchar("username", 64)
    val nickname = varchar("nickname", 64)
    val content = text("content")
    val giftName = varchar("gift_name", 64).nullable()
    val giftIcon = varchar("gift_icon", 16).nullable()
    val giftCount = integer("gift_count")
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object FeedEvents : Table("feed_events") {
    val id = long("id").autoIncrement()
    val userId = long("user_id")
    val videoId = long("video_id").nullable()
    val eventType = varchar("event_type", 24)
    val weight = double("weight")
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

object Hashtags : Table("hashtags") {
    val id = long("id").autoIncrement()
    val tag = varchar("tag", 64)
    val videoCount = long("video_count")
    override val primaryKey = PrimaryKey(id)
}

object VideoTags : Table("video_tags") {
    val id = long("id").autoIncrement()
    val videoId = long("video_id").references(Videos.id)
    val hashtagId = long("hashtag_id").references(Hashtags.id)
    override val primaryKey = PrimaryKey(id)
}

object ModerationReports : Table("moderation_reports") {
    val id = long("id").autoIncrement()
    val reporterId = long("reporter_id").references(Users.id)
    val targetType = varchar("target_type", 16)
    val targetId = long("target_id")
    val reason = text("reason")
    val status = varchar("status", 16)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

/** 推送设备(V4__devices.sql)。platform: android|ios|web。 */
object Devices : Table("devices") {
    val id = long("id").autoIncrement()
    val userId = long("user_id").references(Users.id)
    val platform = varchar("platform", 16)
    val pushToken = text("push_token")
    val createdAt = long("created_at")
    val updatedAt = long("updated_at")
    override val primaryKey = PrimaryKey(id)
}

/** 通知(V3__notifications.sql)。type: like|comment|follow|system。 */
object Notifications : Table("notifications") {
    val id = long("id").autoIncrement()
    val userId = long("user_id").references(Users.id)
    val actorId = long("actor_id").references(Users.id).nullable()
    val type = varchar("type", 24)
    val targetType = varchar("target_type", 24).nullable()
    val targetId = long("target_id").nullable()
    val videoId = long("video_id").nullable()
    val content = text("content").nullable()
    val read = bool("read")
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

/** 商品目录(V11__commerce.sql,阶段 9 电商框架预留)。本阶段只读;卖家入驻/下单/结算为后续演进。 */
object Products : Table("products") {
    val id = long("id").autoIncrement()
    val title = varchar("title", 128)
    val description = varchar("description", 512)
    val priceCents = long("price_cents")
    val currency = varchar("currency", 8)
    val imageUrl = varchar("image_url", 512)
    val landingUrl = varchar("landing_url", 512)
    val category = varchar("category", 64)
    val enabled = bool("enabled").default(true)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}

/** 广告投放(V11__commerce.sql,阶段 9 广告框架预留)。placement: feed|profile|live;weight 轮询权重。 */
object Ads : Table("ads") {
    val id = long("id").autoIncrement()
    val advertiserName = varchar("advertiser_name", 128)
    val title = varchar("title", 128)
    val imageUrl = varchar("image_url", 512)
    val landingUrl = varchar("landing_url", 512)
    val placement = varchar("placement", 32)
    val weight = integer("weight")
    val enabled = bool("enabled").default(true)
    val createdAt = long("created_at")
    override val primaryKey = PrimaryKey(id)
}
