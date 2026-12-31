# 架构决策记录 (ADR)

格式:背景 → 决策 → 后果。推翻旧决策时新增条目并标注 superseded。

## ADR-001: 客户端与服务端技术栈
- 背景: 需要跨移动端(iOS/Android)一致体验 + 高并发服务端。
- 决策: Flutter(Riverpod/go_router/Dio)+ Kotlin Ktor 3(Netty)。
- 后果: 单一 Kotlin 技能覆盖服务端;Flutter 热重载加速迭代;视频编解码依赖原生插件生态。

## ADR-002: 单体先行,模块化包边界
- 背景: 初创规模,微服务运维成本过高。
- 决策: 单一 Ktor 应用,领域包间仅接口依赖;转码 Worker 一开始就是独立进程。
- 后果: 部署简单;拆分路径已在架构文档 §6 预留(转码→推荐→实时→审核)。

## ADR-003: 视频上传采用预签名分片直传
- 背景: 视频文件大(数十~数百 MB),经应用服务器中转浪费带宽且限制扩展。
- 决策: 服务端只签发 S3 预签名分片 URL(≤15 分钟有效),客户端直传,支持断点续传。
- 后果: 服务端无大文件内存压力;需处理分片合并与孤儿分片清理(每日任务)。
- **实现状态(部分)**:当前为三步式 intent → `PUT /videos/upload/{id}` 原始字节直传 → complete。
  单 PUT 在开发模式下够用且无内存压力(S3 SDK 流式上传);预签名分片/断点续传留待生产化。

## ADR-004: 播放统一使用转码后的 HLS 多码率
- 背景: 源格式不可控,移动端需要自适应码率与秒开。
- 决策: FFmpeg Worker 产出 360p/720p/1080p HLS;客户端 video_player 播 m3u8;封面图先行占位。
- 后果: 上传后有几秒~几十秒处理延迟(状态机通知客户端);存储成本上升,用生命周期策略控制。
- **实现状态(简化)**:当前 Worker 只产出 720p MP4(`videos/{id}/720p.mp4`)+ 封面 JPEG;
  客户端直接播 MP4(带 Range 请求)。HLS 多码率留待规模化(见阶段 8)。

## ADR-005: 计数冗余 + Redis 异步刷回
- 背景: 点赞/评论计数是最高频读写,直接 COUNT 明细表不可行。
- 决策: 明细表为真相源,行内冗余计数为读路径,Redis INCR 承接写热点,每 5s 批量刷回。
- 后果: 计数最终一致(秒级延迟可接受);需要补偿任务防漂移。
- **实现状态(简化)**:行内冗余计数已在库;写路径当前为**同一数据库事务内明细+计数同写**,
  强一致且实现简单;Redis 热点承接留待写量上来后启用(架构预留)。

## ADR-006: Feed 推荐分三阶段(P0 热度 → P1 CF → P2 模型)
- 背景: 冷启动无数据,直接上深度模型不现实。
- 决策: P0 用"关注流 + 热度分 ZSET";埋点表 FeedEvent 从第一天记录;P1 离线批处理 CF;P2 双塔+精排独立服务。
- 后果: 埋点先行是硬约束——任何新功能必须评估埋点需求。

## ADR-007: 认证采用 JWT access(15min)+ refresh(30d)轮换
- 背景: 无状态水平扩展 + 移动端长效登录体验。
- 决策: access 短效无状态;refresh 存 Redis 可吊销,每次刷新轮换;客户端拦截器自动刷新与并发去重。
- 后果: 登出/封禁可通过吊销 refresh 实现;需要处理 refresh 竞态(401 重放队列)。

## ADR-008: 实时通道 WebSocket + Redis Pub/Sub
- 背景: 私信/直播弹幕/通知需要服务端推送,且服务要多副本。
- 决策: Ktor WebSocket 接入,跨实例广播经 Redis Pub/Sub;客户端断线指数退避重连 + REST 拉取补偿。
- 后果: 单实例连接数需调优(Netty);规模化后拆独立实时服务(ADR-002 拆分路径)。
- **实现状态(部分)**:`/api/v1/ws/chat` 已落地(连接回执/发送回显/ping-pong/错误帧,客户端心跳 25s +
  指数退避重连);推送网关为单实例内存实现,Redis Pub/Sub 广播预留(接口已抽象,换实现即可)。

## ADR-011: Ktor 3 不使用内置 Cors 插件
- 背景: Ktor 3.2.5 的 Cors 插件在 Web 预检(OPTIONS)路径上返回裸 403,破坏跨域联调。
- 决策: 不安装 Cors 插件;改用 `DefaultHeaders` 固定 `Access-Control-Allow-Origin: *` +
  路由根 `options("{...}")` 通配预检路由回显 Origin/Allow-Methods/Headers/Max-Age(86400)。
- 后果: 开发联调零障碍;生产若收紧来源,仅需把 `*` 换为回显白名单 Origin。禁止回退到 Cors 插件方案。

## ADR-012: WebSocket 鉴权用查询参数 token,路由注册在 authenticate 之外
- 背景: JWT 认证插件只处理 HTTP 头,不处理 WS 握手升级;Ktor 3 中 `webSocket()` 挂进
  authenticate 块会导致握手 401。
- 决策: WS 路由注册在 authenticate 之外;握手时校验 `?token=<accessToken>`(typ=access + uid 声明),
  失败即断开;断线/异常统一在 finally 中注销连接。
- 后果: token 会出现在 URL(注意访问日志脱敏);如需 cookie/头鉴权,后续可在握手层自行解析。

## ADR-009: 数据库迁移用 Flyway,迁移必须向后兼容
- 背景: 滚动发布期间新旧版本并存。
- 决策: 加列→双写→回填→切读→删列 五步法;禁止破坏性单步迁移。
- 后果: 迁移脚本评审成为 PR 必经项。

## ADR-010: 内容安全"机审前置 + 人审兜底"
- 背景: 商用短视频平台的合规底线。
- 决策: 上传即入审核队列,机审(第三方内容安全 API)通过才 published;举报→人审队列→处置 SLA。
- 后果: 发布有审核延迟(热门内容可先审后推);审核后台为独立 Web(后期)。

## ADR-013: 分段拍摄复用单段上传会话,拼接放在 complete-segment 同步完成
- 背景: 阶段 8a 需要"分段拍"(多段录制/多文件 → 一条视频)。候选方案:
  a) 新增分段会话表 + 独立上传管线;b) 复用现有 video_uploads 会话,每段一个会话,
  complete 时按序拼接。
- 决策: 选 b)。每段走既有 `upload-intent → PUT → (pending)` 流程(限流/过期/状态机零改动,
  **无需数据库迁移**);新增 `POST /videos/complete-segment {uploadIds[], description}`:
  按序校验会话与 S3 对象 → 下载全部段 → FFmpeg concat demuxer 拼接(优先 `-c copy` 无损,
  段间编码参数不一致时自动回退重编码 libx264/aac)→ 上传为单一源对象 → 建视频(processing)
  → 复用现有 TranscodeWorker 出 720p + 封面。上限 10 段,uploadIds 去重。
- 后果: 拼接在 complete 请求内同步执行(-c copy 路径很快;重编码兜底较慢但保证成功,
  后续可改异步任务);分段会话与单段会话共用同一张表,语义靠调用方约定。
  客户端 camera 插件经条件导入接入(移动端真实录制,Web 降级文件分段),避免实验性
  camera_web 影响主流程稳定性。

## ADR-014: 推送用 PushDispatcher 抽象,凭证未定先日志占位
- 背景: 阶段 8b 需要"通知 → 移动端推送"链路。APNs 需 Apple 开发者账号 + 证书/密钥,
  FCM 需 Firebase 项目配置;单人开发阶段凭证不可得,但链路结构应先立住。
- 决策: 服务端定义 `PushDispatcher` 接口(`dispatch(userId, title, body)`),
  提供 `LoggingPushDispatcher`(开发默认,slf4j 日志占位)与 `NoopPushDispatcher`。
  通知落库成功后同步调用分发,**分发失败仅记日志、绝不回滚/影响主流程**。
  设备令牌经 `POST /devices/register` 上报,存 devices 表
  (唯一索引 user_id+platform+push_token 保证幂等,重复注册只刷新 updated_at)。
- 后果: 接 FCM/APNs 时只需新增实现类并在 AppServices 替换注入,路由/表结构零改动;
  生产化时建议改为异步队列(Redis)分发 + 令牌合法性校验(FCM 注册响应)。
  客户端暂不集成 firebase_messaging(避免引入 Google 服务依赖拖慢 Web/桌面构建),
  令牌上报端点已就绪。
- **修订(2026-12-31,阶段 8b)**:新增 `FcmPushDispatcher`(纯 JDK 实现,无 Firebase SDK 依赖):
  服务账号 JSON(内联或文件路径)→ PKCS#8 私钥签 RS256 JWT 断言(iss/scope/aud/exp/iat)
  → POST token 端点换 access_token(缓存至 exp-60s)→ Bearer 调
  `{apiBase}/v1/projects/{projectId}/messages:send`。配置 `FCM_PROJECT_ID`/`FCM_CREDENTIALS`
  (可选 `FCM_TOKEN_URI`/`FCM_API_BASE` 便于指向 mock)齐备即在 AppServices 启用,
  否则维持 LoggingPushDispatcher——抽象零改动兑现。仅 android/ios 令牌发送,web 跳过;
  UNREGISTERED 响应自动删除设备行;全部失败 runCatching 兜底仅日志。
  E2E:`mock-fcm.ps1`(HttpListener 19099)+ 临时生成的服务账号,`e2e-fcm.ps1` 验证
  令牌交换/仅 android 令牌收到发送/通知落库。APNs 仍待 Apple 凭证。

## ADR-015: 客户端草稿箱按平台条件实现(移动端文件持久化,Web 内存)
- 背景: 拍摄页需要"草稿箱"(段文件 + 描述暂存,恢复/删除)。移动端有文件系统;
  Web 端 localStorage ~5MB 且视频段动辄数十 MB,不宜入库。
- 决策: `DraftStore` 经条件导出(draft_store.dart → mobile/web 两实现),与相机桩同模式。
  移动端:文档目录 `drafts/{id}/`(meta.json + seg_*.mp4),list 扫目录读 meta(损坏条目跳过);
  Web 端:静态内存字典,刷新丢失,UI 明确提示"草稿不持久"。
- 后果: 共享类型(DraftMeta/DraftSegmentMeta)抽到 draft_types.dart 供两侧与拍摄页引用;
  后续如需 Web 草稿,可用 IndexedDB(段字节存 blob)替换 Web 实现,接口不变。

## ADR-016: 推荐个性化用 ItemCF + 在线重排,feed_events 为唯一行为事实源
- 背景: forYou 此前按 likeCount 排序,无法个性化;V1 迁移预留的 feed_events 表一直未使用。
  单人项目无法引入深度模型/特征平台,需要在"无额外基础设施"下做出可感知的个性化。
- 决策:
  1. **行为事实源**:所有观看/交互事件写入 feed_events(客户端只报 view/finish,批量 ≤20、
     幂等;like/comment/favorite/share/follow 由服务端接口钩子自动写入),失败 runCatching 兜底,
     绝不影响交互主流程。
  2. **推荐管线**(RecommendationService,纯内存计算,无离线任务):
     兴趣向量(30 天窗口,7 天半衰期 exp 衰减)→ 候选池(近 30 天 published ∪ 关注作者,
     排除已交互视频,cap 500)→ ItemCF 召回(sim=|U_p∩U_c|/sqrt(|U_p|·|U_c|),取正样本 top20 加权)
     → 在线重排(0.6·CF 分 + 0.25·热度分 + 0.15·时效分,关注作者 ×1.3)。
  3. **冷启动**:无行为数据时 rank 返回 null,FeedService 回退热度流,用户无感知。
  4. **游标**:个性化流 `v:{videoId}`、热度流 `likes:{id}`,客户端透传无需区分。
- 后果: 推荐质量随行为数据积累而提升,数据量小(单库内存聚合)时延迟可忽略;
  规模化后 candidate 池/矩阵计算需迁移到离线特征 + 向量检索,接口(rank(userId,limit,cursor))不变。

## ADR-017: 直播采用 SRS 流媒体服务器,Web 端 mpegts.js 播 HTTP-FLV、移动端 video_player 播 HLS
- 背景: 阶段 6 直播此前为占位(无画面)。需要真实 RTMP 推流 + 低延迟 Web 拉流。
  候选: ① 自研流媒体(否,成本过高);② SRS/NGINX-RTMP 等成熟服务器;
  Web 播放器候选: fvp(纯 Dart,无第三方 JS)、mpegts.js、hls.js。
- 决策:
  1. **流媒体**: SRS 5(ossrs/srs:5,docker,已纳入 docker-compose.yml)。RTMP 推流(1935),
     HTTP 分发 8080(宿主 8088)同开 HLS 与 HTTP-FLV(http_remux),API 1985。
     服务端 SrsClient 只读探测流状态(`GET /api/v1/streams/`),失败降级 streaming=false,
     不阻塞直播间接口;广场列表批量探测(N 次 API 调用,规模大后可换 SRS http_hook 回调)。
  2. **观看计数**: 进入直播间 +1;客户端 5s 轮询用 `?refresh=1` 只读不计数,避免虚增。
  3. **Web 播放**: mpegts.js 播 HTTP-FLV(延迟 ~1-3s,HLS 延迟 10s+ 不适合直播互动)。
     经 js_interop 桥接(window 全局 mpegts 对象),HtmlElementView 挂载 video 元素;
     浏览器自动播放策略要求**静音起播**,UI 提供"点击开启声音"。
     评估过 fvp:0.41.0 无 web 平台支持(无 web/ 目录),弃用。
  4. **移动端播放**: video_player 播 HLS(SRS m3u8),系统解码器,省电稳定;
     播放器经条件导出(live_player.dart → web/mobile 双实现),与相机/草稿箱同模式。
- 后果: 推流端(OBS/ffmpeg)与播放端解耦,服务端只持有推流地址与流状态;
  Web 端引入一个 vendor JS(mpegts.min.js,index.html 静态引入);
  规模化后:http_hook 回调替代轮询探测、多码率转码(SRS 原生支持 transcode)、
  边缘节点分发(SRS edge 集群)均为增量演进,接口不变。

## ADR-018: 直播弹幕采用进程内网关 + 环形历史,REST 仅作兜底
- 背景: 阶段 6b 直播弹幕。候选: ① Redis Pub/Sub 广播 + Redis 历史;② 进程内网关
  (ConcurrentHashMap 路由表 + ArrayDeque 环形历史)+ REST 历史/发送兜底。
- 决策: **进程内网关**(单实例部署,当前唯一部署形态)。
  1. LiveChatGateway 维护 liveId→WS 会话路由表,广播直发全房间会话;
     每房间 ArrayDeque 环形历史 cap=50,**仅内存、不落库、下播即清**——
     弹幕为 ephemeral 互动,持久化价值低(回放规划在阶段 9,存视频而非弹幕文本)。
  2. 发送双通道:WS 优先(`{"type":"chat"}` 帧),客户端 WS 失败回退
     `POST /live/{id}/messages`;服务端广播逻辑共用(LiveService.sendChat)。
  3. 安全/限速:内容 1–200 字;同房间同用户 500ms 限速;
     WS 握手用查询参数 token 鉴权(同 ADR-012);status!=living 拒绝入房/发送。
  4. 下播联动:endWithChatClose = 房间置 ended + 广播 live-ended + 关闭全部 WS + 清历史。
- 后果: 多实例部署时广播需经 Redis Pub/Sub(与 ADR-008 一致,接口不变);
  断线重连历史随 connected 帧重发,客户端按消息 id 去重,不丢不重;
  历史仅 50 条,长直播早期弹幕不可回溯(接受,属产品取舍)。
- **修订(阶段 6d,2026-12-31)**: 弹幕改为**发送即落库** `live_messages` 表——
  broadcast 先写库取 BIGSERIAL id 回填再广播,历史(connected 帧 / REST)统一读库,
  内存环形历史移除;下播保留弹幕供历史回放。理由:产品上需要回放与审计
  (礼物弹幕尤其涉及消费记录);单表 + (live_id, created_at) 索引足以支撑当前体量,
  超大房间可后续按 live_id 分区。多实例部署仍只影响广播(需 Redis Pub/Sub),不影响落库。

## ADR-019: 直播礼物用金币钱包 + 条件 UPDATE 原子扣款,礼物弹幕复用聊天通道
- 背景: 阶段 6c 直播打赏。候选: ① 独立礼物弹幕通道/表;② 复用 LiveChatMessage 广播;
  扣款方案候选: SELECT FOR UPDATE 悲观锁 / 乐观锁版本号 / 条件 UPDATE 原子扣减。
- 决策:
  1. **金币钱包**:users.coin_balance 单字段记账(非独立账户表);主播收礼入账、观众充值/送礼扣款,
     均为同一余额字段增减。生产若需平台抽成/多币种/账本审计,再升级为独立 ledger 表(接口不变)。
  2. **原子扣款**:单事务内 `UPDATE users SET coin_balance = coin_balance - :cost
     WHERE id = :uid AND coin_balance >= :cost`,影响 0 行即余额不足抛 400——
     避免读-改-写竞态,无需悲观锁;扣款→写 live_gifts 流水→主播入账同一事务,保证一致。
  3. **礼物弹幕复用 LiveChatMessage**(giftName/giftIcon/giftCount 非空即礼物),
     服务端向全房间广播(含发送方),客户端按消息 id 去重——不新增 WS 帧类型,前端渲染分叉即可。
  4. **充值为演示接口**(amount 1–1,000,000 直接入账,无支付渠道):生产需对接支付网关
     (异步回调入账 + 幂等 + 对账),并加平台抽成与防刷(限额/风控)。
- 后果: 余额扣减并发安全;礼物流水可审计;礼物与弹幕统一渲染与去重;
  真实支付未接(充值仅演示),上线前必须替换。
