# Ripple 实施路线图

原则:每个阶段结束都产出**可运行、可验证**的增量;文档与代码同步更新。

> 状态速览(2026-12-31):阶段 0–7 已完成并通过浏览器端到端验证;**阶段 7b 拉黑 + 7c 拉黑方向展示已完成**(block/unblock/双向列表 + 方向字段与横幅文案 + feed/搜索/详情/私信全面过滤,E2E 通过);**阶段 5b 私信图片消息已完成**(上传端点 + 图片收发/气泡,浏览器双端验证);**阶段 8a 分段拍摄管线已完成**(服务端 concat + 客户端拍摄页重构);**阶段 6 直播已接 SRS 真实推流**(Web HTTP-FLV / 移动端 HLS,E2E 通过);**阶段 6b 直播弹幕已完成**(WS 实时 + REST 兜底,浏览器双端验证);**阶段 6c 直播礼物 + 金币钱包已完成**(礼物目录/充值/原子扣款/主播入账/礼物弹幕,浏览器双端验证);**阶段 6d 弹幕持久化已完成**(发送即落库、下播保留、历史回放读库,E2E 通过);**阶段 8b FCM 推送已完成**(HTTP v1 全链路,E2E 通过,APNs 待凭证);**阶段 8c 多码率转码已完成**(按源分辨率出 720p/480p 多档 MP4,客户端 preferredAsset 选流,E2E 通过);**阶段 8d 直播回放已完成**(开播后台录制 → FLV → MP4 → S3 → 直播间内自动回放,E2E 通过);**阶段 8e Feed 首帧与弱网体验已完成**(封面先显 + 加载/缓冲指示 + 失败重试,浏览器实测真实视频播放无回归);**阶段 9 服务端监控已完成**(`/admin/metrics` 运维指标快照 + DB/SRS 依赖健康,E2E 通过);**阶段 9 压测与容量已完成**(FeedLoadTest 并发压测器 + 开发基线,吞吐 ~240 req/s 趋饱和、0 错误,瓶颈为 DB 连接池);**阶段 9 多区域部署已完成**(`docs/04-deployment.md`:单区域拓扑 + 多区域方案演进 + 全局 ID/数据驻留/CDN/geo 路由/DR + 容量与 SLO);**阶段 9 电商/广告框架已完成**(products/ads 只读查询框架 + `docs/05-commerce-ads.md` 设计,E2E 14 项通过);**阶段 9 全部完成**;**阶段 8 APM 埋点与上报闭环已完成**(冷启动→首帧 + 首帧时延采集,批量上报 `/metrics/client`,`/admin/metrics` 聚合 p50/p95/p99,E2E 16 项通过 + 浏览器全链路实测,`docs/06-apm.md`);阶段 8 余下项(APNs 凭证、真机 FPS profiling、多实例共享聚合与第三方 APM 后端)为后续规划。
> 各阶段"实际落地范围"与原始设计的差异在条目内注明。

---

## 阶段 0:骨架与基线 ✅

- [x] 仓库结构、docker-compose(PostgreSQL/Redis/SeaweedFS)
- [x] 架构文档、开发指南、AI 知识库
- [x] Ktor 服务端骨架(可编译运行,健康检查/认证/核心路由占位)
- [x] Flutter 客户端骨架(可运行,路由/主题/网络层/Feed 空壳)

**验收**: `gradlew run` 起服务,`flutter run` 起客户端,`/health` 200。

## 阶段 1:用户体系与账号 ✅

- [x] 注册(邮箱+密码)、登录(邮箱/手机号 + 密码;短信验证码接口保留占位)
- [x] JWT access/refresh 轮换;客户端 401 自动刷新
- [x] 资料编辑(昵称、简介);关注/取关(粉丝/关注数)
- [x] 客户端:登录流程、路由守卫、个人主页(含"我"页编辑资料弹窗)
- 差异说明:游客模式与第三方登录(Google/Apple)未实装(接口预留)。

**验收**: 两端完成注册→登录→编辑资料→关注全流程(已验证:注册 webuser1 → 登录 → 资料更新"Ripple 测试员" → 关注/取关)。

## 阶段 2:视频生产与上传管线 ✅

- [x] 上传意图 → 原始字节直传(开发模式简化为单 PUT,生产建议预签名分片)→ complete
- [x] 转码 Worker(FFmpeg):源 → 720p MP4 + 封面;状态机 pending→processing→published
- [x] 客户端上传页(选文件→进度→发布)、播放器接入转码流
- 差异说明:草稿箱未实装;多码率已于阶段 8c 实装(见下);分段拍摄/拼接已于阶段 8a 实装(见下)。

**验收**: 上传一条视频 → 服务端转码 → 客户端可播(已验证:视频 9 全流程)。

## 阶段 3:Feed 与互动 ✅

- [x] 竖屏沉浸式 Feed(首页 for-you / 关注流切换)
- [x] 热门流(`/feed/trending`,公开)
- [x] 点赞/评论/收藏/分享(复制链接)+ 分享计数
- [x] 评论列表(顶级 + 回复)、删除评论、评论点赞
- [x] 举报通道(`/reports`)
- 差异说明:二级回复 UI 简化(评论输入框单级);计数冗余已落库,Redis 异步落库为可选优化未启用。

**验收**: 滑动 Feed,点赞/评论/收藏/分享两端一致(已浏览器验证)。

## 阶段 4:搜索与发现 ✅

- [x] 搜索:视频(描述关键词,热度排序,游标分页)/ 用户 / 搜索建议(400ms 防抖)
- [x] 热门话题榜(`/hashtags/popular`)、话题前缀建议
- [x] 话题标签页(`/hashtags/{tag}/videos`)+ 客户端 #话题 页
- 差异说明:当前为 ILIKE 关键词匹配 + 话题表计数;PG 全文检索(tsvector)为后续优化项。

**验收**: 关键词搜索返回正确结果并跳转播放(已验证:"sunset" → 视频 → 播放器;"bob" → 用户主页)。

## 阶段 5:私信(IM) ✅(5b 图片消息已实装)

- [x] 会话列表(未读数、最后一条消息)、开/复用 DM 会话(幂等)
- [x] 文本消息:REST 发送 + WebSocket 实时收发(`/api/v1/ws/chat`)
- [x] 已读回执、断线重连(指数退避 2/5/10/20/30s)、心跳 ping/pong
- [x] 客户端:收件箱(会话 + 通知入口)、聊天页(WS 优先,REST 兜底,按消息 id 去重)
- [x] **图片消息(阶段 5b,2026-12-31)**:
  - 服务端:`POST /api/v1/media/upload-image`(image/jpeg|png|gif|webp,≤10MB,声明/实收双重校验)写入 S3 `images/` 前缀;媒体代理白名单放行 `images/`
  - 消息层:复用既有 `contentType=image` 通道(REST + WS 广播),content 存 `/media/images/...` 相对 URL
  - 客户端:聊天页图片选择(file_picker)→ 上传 → 发送;图片气泡 CachedNetworkImage 渲染;会话列表摘要显示 `[图片]`
  - E2E:`server/e2e-image-msg.ps1`(上传/回源/收发/WS 实时/错误分支)
- 差异说明:多实例 Redis Pub/Sub 广播预留(单实例内存网关已可用)。

**验收**: 两账号实时互发,断线重连不丢消息(已验证:WebSocket 双向收发 + 多端回显去重);图片消息上传→收发→双端渲染(已验证:E2E + 浏览器双端)。

## 阶段 6:直播 ✅(已接 SRS 真实流媒体)

- [x] 直播广场、开播(返回 RTMP 推流地址 + 串流密钥,可对接 OBS/SRS)
- [x] 直播间:在线人数、点赞事件、下播(仅主播)
- [x] 客户端:广场网格、开播弹窗、主播视角(推流参数复制)、观众视角(进入/点赞)
- [x] **真实推流接入(2026-12-30)**:
  - 服务端:SrsClient 对接 SRS HTTP API(流状态探测,广场批量查询,失败降级 false);rtmpUrl/playUrl 指向真实 SRS;`GET /live/{id}?refresh=1` 轮询不计数;直播详情返回 `streaming` 实时标记
  - 流媒体:SRS 5(ossrs/srs:5,docker)RTMP 1935 推流、HTTP 8088(宿主)分发 HLS + HTTP-FLV,已纳入 docker-compose.yml
  - 客户端:Web 端 mpegts.js 播 HTTP-FLV(静音起播 + 点击开声音,HtmlElementView 挂载);移动端 video_player 播 HLS;直播间 5s 轮询观众数/推流状态;广场卡片 LIVE/未推流徽章;主播面板显示"推流中/等待推流"
  - 播放器选型:评估 fvp(纯 Dart)后因其无 Web 支持改用 mpegts.js(条件导出:web/mobile 双实现)
- [x] **直播弹幕(2026-12-30,阶段 6b)**:
  - 服务端:LiveChatGateway(liveId→WS 会话路由表 + 每房间内存环形历史 cap=50);`GET/POST /live/{id}/messages`(历史/发送,REST 兜底);WS `/api/v1/ws/live`(token+liveId 查询参数鉴权,入房发 connected+history,下播广播 live-ended 并关闭);内容 1–200 字、同房间同用户 500ms 限速;下播同步关闭弹幕房间
  - 客户端:LiveChatSocket(每房间实例,25s 心跳,指数退避重连,live-ended 停止重连);直播间弹幕列表(半透明气泡、自动滚底、上限 100 条)+ 输入框;发送 WS 优先、失败回退 REST;按消息 id 合并去重
  - 验证:server\e2e-livechat.ps1 全过(10 步,含 REST 发送兜底);浏览器双端验证(主播推流发弹幕 → 观众收到并回复 → 下播 live-ended 输入框禁用)
- [x] **直播礼物 + 金币钱包(2026-12-31,阶段 6c)**:
  - 数据:V5__gifts.sql 迁移(gifts 礼物目录 + live_gifts 礼物流水 + users.coin_balance 钱包余额);6 条种子礼物(玫瑰🌹10 / 爱心❤️20 / 甜甜圈🍩50 / 火箭🚀100 / 皇冠👑500 / 跑车🏎️1000)
  - 服务端:GiftRepository(单事务条件 UPDATE 原子扣款 `coinBalance >= cost`,0 行即余额不足;扣款→写流水→主播入账→返回新余额)+ GiftService(目录/余额/充值/发送)+ 路由 `GET /gifts`、`GET /wallet`、`POST /wallet/recharge`、`POST /live/{id}/gifts`;礼物弹幕复用 LiveChatMessage(giftName/giftIcon/giftCount),服务端广播给全房间(含发送方),客户端按消息 id 去重
  - 客户端:GiftRepository + 直播间礼物面板(暗色 bottom sheet:礼物网格点选高亮 / 数量步进器 1–99 / 余额 + 充值 / 发送按钮显示总价、余额不足禁用)+ 弹幕礼物气泡(紫粉渐变、图标 + 名称 xN);观众可见礼物按钮,主播不可(不能送自己)
  - 验证:server\e2e-gifts.ps1 全过(9 步:目录≥6 / 余额 0 / 充值 / 送玫瑰×3 → WS 广播 + 余额 970 / 流水落库 / 4 个错误分支 / 下播后拒绝);浏览器双端验证(观众充值→送玫瑰×3→观众余额 470 + 弹幕气泡、主播收到气泡 + 入账 30 金币 + DB 流水正确)
- [x] **弹幕持久化(2026-12-31,阶段 6d)**:
  - 服务端:V7 迁移新建 `live_messages` 表(BIGSERIAL id + 发送时 username/nickname 快照 + 礼物字段;下播保留供回放);LiveMessageRepository(发送即落库 + 历史查询);LiveChatGateway 改造——broadcast 先落库取数据库 id 回填再广播,历史(connected 帧 / REST `GET /live/{id}/messages`)统一读库,内存环形历史移除;文字弹幕(REST/WS)与礼物弹幕统一走同一持久化路径
  - 客户端:无需改动(id 仍为字符串,connected 帧 history 与 REST 兜底通道复用;重启/重进房间即可看到历史)
  - 验证:server\e2e-livechat-persist.ps1 全过(8 步:注册三用户→开播→双观众弹幕→充值送礼物→历史 3 条含礼物且正序→下播→下播后历史仍可查→DB 行数核对)
- 差异说明:回放已于阶段 8d 实装(见下);多码率转码已于阶段 8c 实装(见下);真实支付渠道(充值为演示接口 +500,直接入账,生产需对接支付网关 + 平台抽成)未实装;账号封禁已于阶段 7d 实装(管理端点 + 即时拦截)。

**验收**: ffmpeg 推流 → SRS 检测 streaming=true → FLV 头校验(46 4C 56 01)→ HLS m3u8 可拉(server\e2e-live.ps1 全过);浏览器进入直播间真实出画(见下轮浏览器验证)。

## 阶段 7:审核、通知与合规 ✅(核心部分)

- [x] 通知中心:点赞/评论/关注/系统通知,未读数角标,单条/全部已读,点击跳转对应内容
- [x] 举报通道(视频/评论/用户)入库
- [x] **拉黑功能(阶段 7b,2026-12-31)**:
  - 数据:V6__blocks.sql 迁移(user_blocks:blocker_id/blocked_id,UNIQUE + 双向索引)
  - 服务端:`POST/DELETE /api/v1/users/{id}/block`(幂等)+ `GET /users/me/blocks`(分页);UserDto 增加 `isBlocked`(任一方向);全面过滤——for-you/following feed、搜索(视频/用户/联想/话题页)、他人作品列表(空页)、视频详情(404)、私信(开会话/发消息 403)
  - 客户端:他人主页拉黑按钮 + 二次确认;拉黑后横幅「你已拉黑该用户」+ 隐藏关注/私信 + 解除入口;「我的-拉黑的用户」列表页(分页/解除);私信 403 走统一错误提示
  - E2E:`server/e2e-blocks.ps1` 10 步全过(对照可见→拉黑→主页/列表/feed/搜索/详情全过滤→C 不受影响→私信双向 403→解除后恢复)
  - 浏览器验证:C 拉黑 D→横幅+按钮隐藏→拉黑列表页→解除→空态(截图 chat-c-blocked-banner.png / chat-c-blocks-page.png)
- [x] **拉黑方向展示(阶段 7c,2026-12-31)**:
  - 服务端:UserDto 增加 `blockedByMe`/`blockedMe` 方向字段(主页接口按查看者视角计算);新增 `GET /api/v1/users/me/blocked-me`(拉了我的用户,分页,按拉黑时间倒序);仓库层 `isBlockedBy`/`listBlockedMe`
  - 客户端:他人主页横幅按方向区分文案——「你已拉黑该用户」(带解除按钮)vs「对方已拉黑你」(只读);「拉黑的用户」页改双 Tab:「我拉黑的(可解除)」/「拉黑我的(只读)」,各自分页
  - E2E:`server/e2e-blocks.ps1` 扩展——方向字段(A 视角 blockedByMe=true / B 视角 blockedMe=true)、双向列表(A blocks=[B]、B blocked-me=[A]、反向为空)、解除后方向字段与列表同步清空;10 步全过
- [x] **账号封禁(阶段 7d,2026-12-31)**:
  - 数据:V8__ban_reason.sql 迁移(users 加 `ban_reason`;status 字段 V1 已有 active|banned|deleted)
  - 服务端:管理端点 `POST /api/v1/admin/users/{id}/ban|unban`(`X-Admin-Key` 头鉴权,ADMIN_API_KEY 环境变量);封禁=置 banned + 记录原因 + 吊销全部 refresh token;认证层(JWT validate)每请求查封禁状态——被封用户存量 access token 立即 403/2002,登录/短信登录/刷新全拒绝;UserDto 加 `status`
  - 客户端:User 模型加 `status`;统一错误文案对 2002 显示「账号已被封禁,如有疑问请联系客服」
  - E2E:`server/e2e-admin.ps1` 6 步全过(无/错 key 403→封禁→存量 token 403 + 登录 403 + 刷新 401→封禁不存在用户 404→解封后恢复登录且 status=active);e2e-blocks 回归通过
- [x] **数据导出(阶段 7e,2026-12-31)**:
  - 服务端:`GET /api/v1/users/me/export` 同步导出 GDPR 式个人信息 JSON——profile、counts、videos、comments、likes、favorites、following/followers(仅用户名)、blocks、conversations+messages、notifications、reports、lives、devices(不含 push token);每类限量 1000(私信 2000)
  - 客户端:我的页「导出我的数据」入口——Web 触发浏览器下载 JSON,移动端保存到应用文档目录并提示路径
  - E2E:`server/e2e-export.ps1` 5 步全过(未认证 401→A 导出 profile/counts/following 含 B/devices/全章节齐全→B 导出独立且 followers≥1)
- [x] **青少年模式(阶段 7f,2026-12-31)**:
  - 数据:V9__teen_mode.sql 迁移(users 加 `teen_mode` BOOLEAN DEFAULT FALSE + `teen_mode_pin` VARCHAR(64) 存 PIN 的 SHA-256 哈希)
  - 服务端:`POST /api/v1/users/me/teen-mode {action: enable|disable, pin}`——开启需 4 位数字 PIN(只存哈希,明文不落库);关闭校验 PIN(错误 400);限制点三处:开播 `POST /live` 403、发送礼物 `POST /live/{id}/gifts` 400、发送私信 403;UserDto 增加 `teenMode` 字段
  - 客户端:我的页「青少年模式」入口——开启对话框(设 PIN + 二次确认,校验 4 位数字),关闭对话框(输 PIN);成功后刷新资料并提示
  - E2E:`server/e2e-teen.ps1` 9 步全过(错 PIN 开启 400→开启后 /users/me.teenMode=true→开播 403→送礼 400→发私信 403→错 PIN 关闭 400→正确 PIN 关闭→开播/送礼/私信全部恢复);浏览器实测 UI 开启/关闭闭环
- 差异说明:机审 API 与人审后台未接;FCM 推送已接(HTTP v1,E2E 通过),APNs 未接(应用内通知中心已完备);青少年模式已实装核心限制(礼物/私信/开播 + PIN 开关),内容分级、每日时长上限、宵禁时段未实装;数据导出为同步 JSON(生产可改异步任务 + 对象存储下载链接)。

**验收**: 违规内容可举报;通知产生→入库→客户端展示→已读闭环(已验证:like/comment/follow 三类通知 + 全部已读)。

## 阶段 8:推荐个性化与性能优化

### 8a. 分段拍摄管线 ✅(2026-12-30)

- [x] 服务端 `POST /videos/complete-segment`:按序校验多段上传会话 → S3 下载 → FFmpeg concat 拼接(优先 `-c copy` 无损,编码不一致自动回退重编码)→ 单一源对象 → 复用现有转码 Worker(720p + 封面)
- [x] 上限 10 段、uploadIds 去重校验、各段会话复用现有 pending 限流与过期机制(无新表,零迁移)
- [x] 客户端拍摄页重构:移动端 camera 插件预览/录制(条件导入,单段 ≤60s 自动停,可连续多段)+ 文件分段混投;Web 端相机为实验性支持,降级为多文件选择分段
- [x] 上传进度按"第 N 段 / 总段数"聚合展示;单段走原 complete、多段走 complete-segment
- 差异说明:录制段时长由客户端秒表统计(精确时长以服务端 ffprobe 为准);相机权限引导/前后切换/滤镜留待阶段 8b 移动端真实化。

**验收**: REST E2E(两段 5s → 拼接 10023ms → published + 封面 + #segment 话题挂接)+ 浏览器全流程(添加 2 文件 → 上传 → 拼接转码 → 发布成功 → 首页 for-you feed 出现,720p Range 可播)。

### 8b. 移动端真实化与推荐个性化(进行中)

- [x] 移动端真实化(2026-12-30):
  - 相机权限引导:拍摄页初始化即请求相机/麦克风;麦克风拒绝自动降级无声录制;权限被拒显示引导占位 + 重试按钮
  - 前后摄像头切换:camera 0.12 无 switchCamera,改为"先初始化新镜头、成功后释放旧控制器",单镜头设备自动隐藏按钮
  - 离线草稿箱:移动端段文件持久化到文档目录 `drafts/{id}/`(meta.json + seg_*.mp4),支持保存/恢复/删除;Web 端浏览器无文件系统,降级为内存草稿并提示
  - Android 清单补 CAMERA/RECORD_AUDIO/INTERNET 权限声明
- [x] 推送基建(服务端):devices 表(V4 迁移,唯一索引幂等)+ `POST /devices/register`、`GET /devices`、`DELETE /devices/{id}` + `PushDispatcher` 抽象(Logging 实现仅日志占位);通知写入后向接收者已注册设备分发(失败不影响落库)
- [x] 推荐个性化(2026-12-30):
  - 行为埋点:feed_events 表启用(V1 预留);客户端播放进度追踪(view ≥3s 停留 / finish ≥80% 进度),批量 POST /feed/events(≤20 条,幂等,失败静默)
  - 服务端钩子:like/comment/favorite/share/follow 成功后自动写入事件(权重 3/4/3/2/5),runCatching 兜底不影响主流程
  - 推荐管线:兴趣向量(30 天窗口,7 天半衰期)→ 候选池(近 30 天 ∪ 关注作者,排除已交互)→ ItemCF 召回 → 在线重排(0.6CF+0.25 热度+0.15 时效,关注 ×1.3)
  - 冷启动:无行为数据回退热度流,游标 `v:{id}` / `likes:{id}` 客户端透传
  - 验证:埋点幂等/校验/钩子落库/个性化排序与冷启动回退/游标分页 REST 全过
- [x] FCM 真实接入(服务端,2026-12-31):`FcmPushDispatcher` 纯 JDK 实现 HTTP v1
  (服务账号 JSON→RS256 JWT 断言→token 端点换 access_token 并缓存→`messages:send`;
  UNREGISTERED 自动删设备行;仅 android/ios 令牌走 FCM,web 跳过;失败仅日志不影响主流程)。
  配置 `FCM_PROJECT_ID`/`FCM_CREDENTIALS`/`FCM_TOKEN_URI`/`FCM_API_BASE` 齐备即启用,
  否则回落 LoggingPushDispatcher;E2E 用 `mock-fcm.ps1` + 临时服务账号全链路验证
  (令牌交换 + 仅 android 令牌收到发送 + 通知落库)。**APNs 仍待 Apple 凭证**。
- [ ] APNs 真实接入(需 Apple 开发者凭证;接入点已预留 PushDispatcher)
- [x] 弱网体验(8e,2026-12-31):feed 视频卡封面先显 + 加载/缓冲指示 + 加载失败可点重试(详见 8e)
- [x] APM 埋点与上报闭环(L166,2026-12-31):客户端 `core/apm/apm.dart` 采集「冷启动→首帧」与逐视频首帧时延
  (`[APM]` 前缀输出 console),样本批量上报 `POST /metrics/client`(满 10 条或每 30s 冲刷,复用 ApiClient 鉴权);
  服务端 `ClientMetricsCollector` 内存聚合,`/admin/metrics` 新增 `clientPerformance` 组(p50/p95/p99/min/max/avg)。
  E2E `server/e2e-apm-report.ps1` 16/16 通过;浏览器全链路实测:10 样本上报聚合 p50=108ms/p95=333ms。详见 `docs/06-apm.md`。
  客户端四类指标(`first_frame`/`cold_start`/`stall`/`app_launch`)埋点全部落地(stall 由播放器 isBuffering 区间检测,app_launch 由首帧 UI 回调计时)。
  余留:真机 FPS 与精确首帧渲染 profiling、多实例共享聚合(当前单实例内存态)、第三方 APM 后端长期留存与告警。
- **验收**: 核心体验指标达标(见架构文档 §5)

### 8c. 多码率转码 ✅(2026-12-31)

- [x] 转码 Worker 按源分辨率规划档位:1080p(4500k)/720p(2500k)/480p(1200k),只出 ≤ 源高度的档(10% 容差,不放大小源);极小源(如 360p)出同高单档
- [x] ffprobe 探测源宽高;`scale=-2:h` 保比例偶数宽;逐档 H.264+AAC+faststart 上传 S3 并写 video_assets(零迁移,复用现表)
- [x] 客户端 `VideoItem.preferredAsset` 统一选流(优先 720p,回退首档),feed 与播放详情页共用;e2e-upload 资产 URL 改为动态取(兼容档位命名变化)
- [x] E2E:`server/e2e-multibitrate.ps1`(720p 源 → 断言 720p+480p 两档、无 1080p、ffprobe 校验两档分辨率);e2e-upload 回归(360p 源 → 单档 360p)通过
- 差异说明:为 MP4 多档(非 HLS 自适应码率);接入 ABR 需 HLS/DASH 切片 + 自适应播放器,留待后续

### 8d. 直播回放 ✅(2026-12-31)

- [x] 服务端 `ReplayRecorder`:开播即起后台协程,先以 SRS 流列表判活(避免连上空流 0 字节挂死,最长等 180s),再 ffmpeg 拉 SRS HTTP-FLV 录制
- [x] 录制落 FLV(流式格式增量落盘,被看门狗强杀不丢已录数据),流结束后无损转封装 MP4(+faststart);看门狗每秒查 SRS,流消失宽限 ~4s 强制结束;**ffmpeg 输出必须重定向到文件**——走未消费的管道会因日志写满缓冲区把 ffmpeg 阻塞,导致收流正常却 0 字节落盘(本次踩坑根因)
- [x] 有效文件(≥100KB)上传 S3 `replays/{liveId}.mp4`,写回 `lives.replay_url`(V10 迁移加列);媒体分发白名单补 `replays/` 前缀
- [x] 客户端:`LiveRoom` 模型加 `replayUrl`;直播间下播后继续轮询(上限 ~225s)等回放生成,拿到即自动切换 `_ReplayPlayer`(video_player 播 MP4、循环、跨平台含 Web),并加「回放」角标
- [x] E2E:`server/e2e-replay.ps1`(注册→开播→ffmpeg 推流 8s→停推+下播→轮询 replayUrl→下载 ffprobe 校验时长≥3s)通过(122KB,6.3s)
- 差异说明:回放当前仅直播间内可看(广场 `listLiving` 只列进行中直播);独立「回放库」入口(主播主页/专门列表)留待后续;真实 APNs 推送需外部凭证,不在范围

### 8e. Feed 首帧与弱网体验 ✅(2026-12-31)

- [x] 封面先显:`_VideoCard` 视频就绪前显示 `coverUrl` 封面图(拼 `AppConfig.apiBaseUrl`),消除黑屏等待;无封面/封面加载失败回退渐变占位(`Image.network` + `errorBuilder`)
- [x] 加载/缓冲指示:首帧连接与播放中缓冲卡顿(`isBuffering`)显示小型 spinner;演示数据无资产(`_noAsset`)不误报
- [x] 弱网重试:播放器 `initialize()` 失败不再静默吞掉,显示「视频加载失败」+ 重试按钮,点击重新初始化
- [x] 验证:`flutter analyze` 全过、`build web` 成功;浏览器实测 feed 滚动至真实视频(id 9,720p)`ready=4`、`paused=false`、播放时间正常前进,占位项(无资产)正确降级,无回归
- 差异说明:本次为 UI 层弱网/首帧体验;首帧 P95、滑动帧率、冷启动等量化指标需真机 profiling + APM 埋点,另列 8b 待办

## 阶段 9:商业化与规模化(按需)

- [x] 监控告警完善(服务端):`GET /admin/metrics` 运维指标快照——用户/视频/上传/互动/社交/直播/变现/审核分组计数 + DB/SRS 依赖健康,X-Admin-Key 鉴权,无外部依赖,E2E 验证(403 鉴权 + 数据与 DB 吻合)
- [x] 电商/广告框架预留:V11__commerce.sql(products/ads 表 + 种子)+ 只读查询框架(`GET /products`、`/products/{id}`、`/ads`)+ 设计文档 `docs/05-commerce-ads.md`(卖家/购物车/订单/结算、广告竞价/频控/feed 注入演进路线);E2E 14 项通过。打赏钱包已于阶段 6c 落地;交易与投放闭环为后续阶段
- [x] 多区域部署:`docs/04-deployment.md`——单区域生产拓扑 + 多区域方案(共享只读副本 / 区域自包含 + 异步复制)+ 全局唯一 ID / 数据驻留 / CDN 分发 / geo 路由 / DR(RPO≤5min、RTO≤30min)+ 容量规划与 SLO
- [x] 压测与容量规划:`server/tools/FeedLoadTest.java` 并发压测器(自注册/登录取 token,压 feed 路径,输出吞吐 + p50/p90/p95/p99);开发环境基线 30/60 并发 → 吞吐 ~217→240 req/s 趋于饱和、p95 240/271ms、0 错误(DB 连接池为瓶颈,优雅降级);容量建议见 runbook(feed 水平扩 + Postgres 只读副本/Redis feed 缓存)

---

## 里程碑节奏(参考)

每阶段 1–3 周(单人全职),阶段间穿插重构与测试补强。**每完成一个阶段:更新本文档勾选状态 + AI 知识库对应条目。**