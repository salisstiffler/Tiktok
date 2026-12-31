package com.ripple.server.domain

import kotlinx.serialization.Serializable

// ---------- 统一响应包裹(见 docs/ai-knowledge-base/api-spec.md) ----------

@Serializable
data class ApiResponse<T>(
    val code: Int = 0,
    val message: String = "ok",
    val data: T? = null,
) {
    companion object {
        fun <T> success(data: T): ApiResponse<T> = ApiResponse(code = 0, message = "ok", data = data)
        fun error(code: Int, message: String): ApiResponse<Nothing> = ApiResponse(code = code, message = message, data = null)
    }
}

@Serializable
data class PageDto<T>(
    val items: List<T>,
    val nextCursor: String? = null,
)

// ---------- 认证 ----------

@Serializable
data class TokenPair(
    val accessToken: String,
    val refreshToken: String,
    val expiresIn: Long,
)

@Serializable
data class RegisterRequest(val email: String, val password: String)

@Serializable
data class LoginRequest(val identifier: String, val password: String)

@Serializable
data class SmsSendRequest(val phone: String, val scene: String = "login")

@Serializable
data class SmsLoginRequest(val phone: String, val code: String)

@Serializable
data class RefreshRequest(val refreshToken: String)

// ---------- 用户 ----------

@Serializable
data class UserDto(
    val id: String,
    val username: String,
    val nickname: String,
    val avatarUrl: String? = null,
    val bio: String = "",
    val followerCount: Long = 0,
    val followingCount: Long = 0,
    val isFollowed: Boolean = false,
    /** 阶段 7b:查看者与该用户存在任一方向拉黑(内容互不可见)。 */
    val isBlocked: Boolean = false,
    /** 阶段 7c:方向细分——我拉黑了对方。 */
    val blockedByMe: Boolean = false,
    /** 阶段 7c:方向细分——对方拉黑了我。 */
    val blockedMe: Boolean = false,
    /** 阶段 7d:账号状态(active | banned | deleted)。 */
    val status: String = "active",
    /** 阶段 7f:青少年模式是否开启。 */
    val teenMode: Boolean = false,
)

/** 阶段 7f:青少年模式请求体。action: enable | disable;pin 为 4 位数字。 */
@Serializable
data class TeenModeRequest(
    val action: String,
    val pin: String = "",
)

/** 阶段 7d:封禁请求体(管理端)。reason 可为空。 */
@Serializable
data class BanRequest(
    val reason: String = "",
)

@Serializable
data class UpdateProfileRequest(
    val nickname: String? = null,
    val bio: String? = null,
    val avatarUrl: String? = null,
)

// ---------- 视频 ----------

@Serializable
data class VideoAssetDto(
    val variant: String,
    val playlistUrl: String,
    val width: Int,
    val height: Int,
    val bitrateKbps: Int,
)

@Serializable
data class VideoDto(
    val id: String,
    val author: UserDto,
    val description: String,
    val status: String,
    val durationMs: Long,
    val coverUrl: String? = null,
    val likeCount: Long = 0,
    val commentCount: Long = 0,
    val shareCount: Long = 0,
    val favoriteCount: Long = 0,
    val createdAt: Long,
    val assets: List<VideoAssetDto> = emptyList(),
    val isLiked: Boolean = false,
    val isFavorited: Boolean = false,
)

@Serializable
data class VideoStatusDto(val videoId: String, val status: String)

// ---------- 上传管线(阶段 2) ----------

@Serializable
data class UploadIntentRequest(
    val sizeBytes: Long,
    val contentType: String = "video/mp4",
    val durationMs: Long? = null,
)

@Serializable
data class UploadIntentDto(
    val uploadId: Long,
    val objectKey: String,
    val uploadUrl: String,
    val expiresAt: Long,
    val maxDurationMs: Long,
)

@Serializable
data class CompleteUploadRequest(
    val uploadId: Long,
    val description: String = "",
)

@Serializable
data class CompleteUploadDto(
    // 64 位 ID 以字符串下发:JSON number 在 JS 客户端有精度丢失风险(与 VideoStatusDto 一致)
    val videoId: String,
    val status: String,
)

/** 分段拍摄完成请求(阶段 8):按顺序拼接多段上传会话为一条视频。 */
@Serializable
data class CompleteSegmentRequest(
    // uploadId 以字符串数组传入,与服务端 ID 字符串化约定一致
    val uploadIds: List<String>,
    val description: String = "",
)

// ---------- 评论 ----------

@Serializable
data class CommentDto(
    val id: String,
    val videoId: String,
    val author: UserDto,
    val parentId: String? = null,
    val content: String,
    val likeCount: Long = 0,
    val replyCount: Long = 0,
    val createdAt: Long,
)

@Serializable
data class CreateCommentRequest(val content: String, val parentId: String? = null)

@Serializable
data class ReportRequest(
    val targetType: String,
    val targetId: String,
    val reason: String,
)

// ---------- 私信(阶段 5) ----------

@Serializable
data class ConversationDto(
    val id: String,
    val type: String,
    val peer: UserDto? = null,
    val lastMessage: String? = null,
    val unreadCount: Long = 0,
    val updatedAt: Long = 0,
)

@Serializable
data class SendMessageRequest(val contentType: String = "text", val content: String)

@Serializable
data class CreateConversationRequest(val peerId: String)

@Serializable
data class MessageDto(
    val id: String,
    val conversationId: String,
    val senderId: String,
    val contentType: String,
    val content: String,
    val createdAt: Long,
)

// ---------- 搜索与话题(阶段 4) ----------

@Serializable
data class HashtagDto(
    val tag: String,
    val videoCount: Long,
)

@Serializable
data class SearchSuggestDto(
    val type: String, // hashtag | user | video
    val text: String,
)

// ---------- 直播(阶段 6 占位;阶段 9 接入 SRS) ----------

@Serializable
data class LiveDto(
    val id: String,
    val anchor: UserDto,
    val title: String,
    val status: String,
    val viewerCount: Long,
    val likeCount: Long,
    val streamKey: String? = null, // 仅开播者可见
    val rtmpUrl: String? = null,
    val playUrl: String? = null,
    /** SRS 是否检测到该流正在推流(阶段 9;SRS 不可达时为 false)。 */
    val streaming: Boolean = false,
    /** 阶段 8d:直播回放 URL(录制完成后可用;未生成时为 null)。 */
    val replayUrl: String? = null,
    val startedAt: Long,
    val endedAt: Long? = null,
)

@Serializable
data class CreateLiveRequest(val title: String)

@Serializable
data class LiveEventRequest(val type: String, val count: Long = 1)

/** 直播间详情响应:直播信息 + 当前在线人数(避免 Map<String, Any> 序列化歧义)。 */
@Serializable
data class LiveDetailDto(
    val live: LiveDto,
    val viewers: Long,
)

/** 直播弹幕(阶段 6b):WS 实时广播 + 内存环形历史(最近 50 条,不持久化)。
 *  礼物消息(阶段 6c)复用本结构:giftName 非空即礼物弹幕,客户端按礼物样式渲染。 */
@Serializable
data class LiveChatMessage(
    val id: String,
    val userId: String,
    val username: String,
    val nickname: String,
    val content: String,
    val createdAt: Long,
    val giftName: String? = null,
    val giftIcon: String? = null,
    val giftCount: Int = 1,
)

/** 弹幕发送请求(REST 兜底通道;实时优先走 /ws/live)。 */
@Serializable
data class LiveChatSendRequest(val content: String)

// ---------- 礼物与钱包(阶段 6c) ----------

/** 礼物目录项(公开)。 */
@Serializable
data class GiftDto(
    val id: String,
    val name: String,
    val icon: String, // emoji
    val coinPrice: Int,
)

/** 发送礼物请求:giftId + 数量(1..99)。 */
@Serializable
data class SendGiftRequest(val giftId: String, val count: Int = 1)

/** 钱包余额。 */
@Serializable
data class WalletDto(val balance: Long)

/** 充值请求(演示接口;生产应接支付渠道回调后入账)。 */
@Serializable
data class RechargeRequest(val amount: Long)

/** 发送礼物响应:广播的礼物弹幕 + 发送方新余额。 */
@Serializable
data class SendGiftResponse(
    val message: LiveChatMessage,
    val balance: Long,
)

// ---------- 行为埋点(阶段 8c) ----------

/** 单条观看事件(客户端上报)。type: view|finish;progress ∈ [0,1];dwellMs 为停留时长。 */
@Serializable
data class WatchEventRequest(
    val videoId: String,
    val type: String, // view | finish
    val progress: Double? = null,
    val dwellMs: Long? = null,
)

@Serializable
data class FeedEventBatchRequest(
    val events: List<WatchEventRequest>,
)

@Serializable
data class FeedEventBatchResponse(
    val accepted: Int,
)

// ---------- 推送设备(阶段 8b) ----------

@Serializable
data class RegisterDeviceRequest(
    val platform: String, // android | ios | web
    val pushToken: String,
)

@Serializable
data class DeviceDto(
    val id: String,
    val platform: String,
    val createdAt: Long,
    val updatedAt: Long,
)

// ---------- 通知(阶段 7) ----------

@Serializable
data class NotificationDto(
    val id: String,
    val type: String, // like | comment | follow | system
    val actor: UserDto,
    val targetType: String? = null,
    val targetId: String? = null,
    val videoId: String? = null,
    val content: String? = null,
    val read: Boolean = false,
    val createdAt: Long,
)

// ---------- 电商/广告(阶段 9) ----------

/** 商品目录项(电商框架预留;本阶段只读)。 */
@Serializable
data class ProductDto(
    val id: String,
    val title: String,
    val description: String,
    val priceCents: Long,
    val currency: String,
    val imageUrl: String,
    val landingUrl: String,
    val category: String,
)

/** 广告项(广告框架预留;placement: feed|profile|live)。 */
@Serializable
data class AdDto(
    val id: String,
    val advertiserName: String,
    val title: String,
    val imageUrl: String,
    val landingUrl: String,
    val placement: String,
)
