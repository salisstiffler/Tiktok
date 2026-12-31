package com.ripple.server.services

import com.ripple.server.config.AppConfig
import com.ripple.server.plugins.ChatGateway
import com.ripple.server.plugins.LiveChatGateway
import com.ripple.server.repositories.LiveRepository
import com.ripple.server.repositories.MessageRepository
import com.ripple.server.repositories.NotificationRepository
import com.ripple.server.repositories.SearchRepository

/**
 * 轻量服务定位器:集中构造依赖,路由层只持有它。
 * 阶段 2 引入 Koin 后替换为声明式 DI(见 ADR-002 的演进计划)。
 */
class AppServices(config: AppConfig) {
    /** 供 WebSocket 鉴权等复用(与 HTTP 层同一密钥/签发方)。 */
    val appConfig = config

    val userRepository = com.ripple.server.repositories.UserRepository()
    val videoRepository = com.ripple.server.repositories.VideoRepository()
    val interactionRepository = com.ripple.server.repositories.InteractionRepository()
    val uploadRepository = com.ripple.server.repositories.UploadRepository()

    // 阶段 2:对象存储 + 上传管线 + 转码 Worker
    val s3Storage = com.ripple.server.storage.S3Storage(config)
    val uploadService = UploadService(config, uploadRepository, videoRepository, s3Storage)
    val transcodeWorker = com.ripple.server.worker.TranscodeWorker(config, videoRepository, s3Storage)

    val authService = AuthService(config, userRepository)

    // 阶段 7d:账号封禁/解封(管理端)
    val adminService = AdminService(userRepository)

    // 阶段 7e:数据导出(GDPR 式个人信息可携带)
    val dataExportService = DataExportService()

    // 阶段 7f:青少年模式(PIN 开关;限制点在礼物/私信/开播)
    val teenModeService = TeenModeService(userRepository)

    // 阶段 8c:行为埋点 + 推荐(埋点先构造:交互服务/Feed 都依赖它)
    val eventRepository = com.ripple.server.repositories.EventRepository()
    val recommendationService = RecommendationService(videoRepository, eventRepository)

    // 阶段 7:通知(先构造:UserService / InteractionService 需要写入通知)
    val notificationRepository = NotificationRepository()

    // 阶段 8b:推送设备与分发(配置 FCM_PROJECT_ID + FCM_CREDENTIALS 即启用 FCM;否则 Logging)
    val deviceRepository = com.ripple.server.repositories.DeviceRepository()
    val pushDispatcher: PushDispatcher =
        if (config.fcmProjectId.isNotBlank() && config.fcmCredentials.isNotBlank()) {
            FcmPushDispatcher(config, deviceRepository)
        } else {
            LoggingPushDispatcher()
        }

    val notificationService = NotificationService(notificationRepository, userRepository, deviceRepository, pushDispatcher)

    val userService = UserService(userRepository, videoRepository, interactionRepository, notificationService, eventRepository)
    val videoService = VideoService(videoRepository, userRepository, interactionRepository, eventRepository)
    val feedService = FeedService(videoRepository, userRepository, interactionRepository, recommendationService)
    val interactionService = InteractionService(interactionRepository, videoRepository, userRepository, notificationService, eventRepository)

    // 阶段 4:搜索与话题
    val searchRepository = SearchRepository()
    val searchService = SearchService(searchRepository, userRepository, videoRepository, feedService)

    // 阶段 5:私信(WebSocket 实时通道)
    val chatGateway = ChatGateway()
    val messageRepository = MessageRepository()
    val messageService = MessageService(messageRepository, userRepository).apply {
        pushHandler = { recipientId, message -> chatGateway.push(recipientId, message) }
    }

    // 阶段 6:直播信令;阶段 9:SRS 流媒体(RTMP 推流 + HLS 拉流 + 推流状态查询);阶段 6b:弹幕网关
    val liveRepository = LiveRepository()
    val srsClient = SrsClient(config)
    // 阶段 6d:弹幕持久化(网关广播前先落库,历史回放读库)
    val liveMessageRepository = com.ripple.server.repositories.LiveMessageRepository()
    val liveChatGateway = LiveChatGateway(liveMessageRepository)
    // 阶段 8d:直播回放(开播即后台拉流录制,流断开后上传 S3 并写回 replay_url)
    val replayRecorder = ReplayRecorder(config, srsClient, s3Storage, liveRepository)
    val liveService = LiveService(liveRepository, userRepository, srsClient, config, liveChatGateway, replayRecorder)

    // 阶段 6c:礼物与钱包(目录/充值/发送;礼物弹幕复用弹幕网关广播)
    val giftRepository = com.ripple.server.repositories.GiftRepository()
    val giftService = GiftService(giftRepository, liveRepository, userRepository, liveChatGateway)

    // 阶段 9:运维指标采集(管理端 /admin/metrics;依赖 srsClient 做流媒体健康探测)
    // 阶段 8 · L166:客户端体验指标收集器(上报端点写入,快照经 clientPerformance 组暴露)
    val clientMetricsCollector = ClientMetricsCollector()
    val metricsService = MetricsService(srsClient, clientMetricsCollector)

    // 阶段 9:电商/广告框架(预留;只读商品目录 + 广告位投放)
    val commerceRepository = com.ripple.server.repositories.CommerceRepository()
    val commerceService = CommerceService(commerceRepository)
}