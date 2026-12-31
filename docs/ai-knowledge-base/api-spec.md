# API 契约 (v1)

统一响应包裹:`{ "code": 0, "message": "ok", "data": ... }`
认证:除标注公开外,均需 `Authorization: Bearer <access_token>`。
分页:游标 `?cursor=<opaque>&limit=<1..50>`,响应含 `nextCursor`。
**ID 约定:所有 64 位 ID 在 JSON 中序列化为字符串**(客户端按字符串解析)。
部分列表接口(评论、会话、消息、搜索)的 `data` 为**裸数组**;通知/Feed 为 `{items, nextCursor}` 分页对象。

## Health(公开)
- `GET /health` → `{ "status": "ok", "version": "..." }`

## 认证 /api/v1/auth
- `POST /auth/sms/send` `{phone, scene}` → 发送验证码(占位)
- `POST /auth/sms/login` `{phone, code}` → token 对(新用户自动注册;占位)
- `POST /auth/register` `{email, username, password}` → `{accessToken, refreshToken, user}`
- `POST /auth/login` `{identifier, password}` → 同上(identifier = 邮箱或用户名)
- `POST /auth/refresh` `{refreshToken}` → 新 token 对(refresh 轮换)
- `POST /auth/logout` → 作废当前 refresh token
- `GET /auth/me` → 当前用户

## 用户 /api/v1/users
- `GET /users/me` → 当前用户资料
- `PATCH /users/me` `{nickname?, bio?, avatarUrl?}`(客户端"编辑资料")
- `GET /users/{id}` → 公开资料 + `isFollowed` + `isBlocked`(任一方向拉黑)+ `blockedByMe`/`blockedMe`(阶段 7c 方向细分,按查看者视角)
- `GET /users/{id}/videos?cursor&limit` → 其已发布视频(被拉黑时返回空页)
- `POST /users/{id}/follow` / `DELETE /users/{id}/follow`(幂等)
- `GET /users/{id}/followers` / `following`
- `POST /users/{id}/block` / `DELETE /users/{id}/block`(拉黑/解除,幂等,阶段 7b)
- `GET /users/me/blocks?cursor&limit` → 我拉黑的用户列表
- `GET /users/me/blocked-me?cursor&limit` → 拉了我的用户列表(阶段 7c,分页,按拉黑时间倒序)
- `GET /users/me/export` → 数据导出(阶段 7e):个人信息 JSON,含 profile/counts/videos/comments/likes/favorites/following/followers(仅用户名)/blocks/conversations/messages/notifications/reports/lives/devices(不含 push token);每类限量 1000 条(私信 2000)
- `POST /users/me/teen-mode` `{action: enable|disable, pin}` → `{teenMode: bool}`(阶段 7f 青少年模式):enable 设 4 位数字 PIN(服务端只存 SHA-256 哈希);disable 校验 PIN(错误 400,未开启 400);开启后限制:开播 `POST /live` 403、送礼 `POST /live/{id}/gifts` 400、发私信 403;UserDto 含 `teenMode` 字段
- 拉黑副作用:for-you/following feed、搜索、话题页、他人 videos(空页)、视频详情(404)、私信(开会话/发消息 403 "cannot chat with a blocked user")

## 视频 /api/v1/videos
- `POST /videos/upload-intent` `{sizeBytes, contentType, durationMs?}` → `{uploadId, objectKey, uploadUrl, expiresAt, maxDurationMs}`(签发上传会话;限流每用户 pending 会话数)
- `PUT /videos/upload/{uploadId}`(原始字节直传,需 Content-Length;服务端流式写入 S3)
- `POST /videos/complete` `{uploadId, description?}` → `{videoId, status: "processing"}`(单段;发布时提取 #话题)
- `POST /videos/complete-segment` `{uploadIds: string[], description?}` → `{videoId, status: "processing"}`(**分段拍摄**:按 uploadIds 顺序校验各段会话 → S3 下载全部段 → FFmpeg concat 拼接(优先 `-c copy` 无损,编码不一致回退重编码)→ 上传为单一源对象 → 建视频转码;上限 10 段,uploadIds 不得重复)
- `GET /videos/{id}` → 元数据 + 播放地址(published 后 `videos/{id}/720p.mp4` + `cover.jpg`)
- `GET /videos/{id}/status` → `{status}`(客户端轮询转码结果)
- `POST /videos/{id}/share` → 分享计数 +1
- `DELETE /videos/{id}`(仅作者)
- 媒体文件:`GET /media/{...}`(支持 Range;`HEAD` 单独注册,Ktor get() 不处理 HEAD;key 白名单前缀 `videos/`、`uploads/`、`images/`,防路径穿越)
- 注:**无** `GET /videos` 全局列表端点(by design,内容经 Feed 分发)

## Feed /api/v1/feed
- `GET /feed/following?cursor&limit` → 关注流(需登录)
- `GET /feed/for-you?cursor&limit` → 推荐流(需登录;**阶段 8c 个性化**:有行为数据走 CF 推荐,游标格式 `v:{videoId}`;冷启动/无事件回退热度流,游标 `likes:{id}`;客户端透传游标无需区分)
- `GET /feed/trending?limit` → 热门榜(公开,无需登录)
- `POST /feed/events` body `{events: [{videoId, type: "view"|"finish", progress?, dwellMs?}]}`(1-20 条,需登录)→ `{accepted}`(**阶段 8c 埋点**;按 用户+视频+类型 幂等;非法 type/不存在视频/进度越界静默跳过不计入 accepted;like/comment/favorite/follow/share 由服务端在对应接口自动写入,客户端不要重复上报)
- `POST /metrics/client` body `{events: [{type: "first_frame"|"cold_start"|"stall"|"app_launch", value: <ms>, videoId?, ts?}]}`(1-50 条,需登录)→ `{accepted}`(**阶段 8 · L166 APM 上报**;客户端批量上报体验时延样本;类型白名单/值 0..600000ms 校验,非法单条跳过不计入 accepted,空批次或超量 400;样本进内存收集器,聚合分位数经 `GET /admin/metrics` 的 `clientPerformance` 组暴露)

## 互动 /api/v1/interactions
- `POST /videos/{id}/like` / `DELETE`(幂等,返回最新计数)
- `POST /videos/{id}/favorite` / `DELETE`
- `GET /videos/{id}/comments?cursor&limit` → **data 为裸数组**(顶级评论 + 回复)
- `POST /videos/{id}/comments` `{content, parentId?}`
- `DELETE /comments/{id}`(评论作者或视频作者)
- `POST /comments/{id}/like` / `DELETE`
- `POST /reports` `{targetType, targetId, reason}`

## 搜索与话题 /api/v1(阶段 4)
- `GET /search/videos?q=&cursor&limit` → 视频搜索结果(**data 裸数组**,描述关键词匹配,热度排序)
- `GET /search/users?q=&limit` → 用户搜索(**data 裸数组**)
- `GET /search/suggest?q=` → 搜索建议(话题前缀 + 用户)
- `GET /hashtags/popular?limit` → 热门话题榜 `[{tag, videoCount}]`
- `GET /hashtags/{tag}/videos?limit` → 话题页视频(**data 裸数组**)
- 话题在视频 complete 时从描述解析(`#标签`,不区分大小写)写入 hashtags/video_tags 表

## 私信 /api/v1(阶段 5)
- `GET /conversations?limit` → 会话列表(**data 裸数组**:`{id, type, peer, lastMessage, unreadCount, updatedAt}`;新会话 `updatedAt=0` 客户端显示为空)
- `POST /conversations` `{peerId}` → 创建/复用 DM 会话(幂等;不能与自己聊天 → 1001)
- `GET /conversations/{id}/messages?limit&before=<messageId>` → 消息列表(**data 裸数组**;`contentType` ∈ `text`|`image`)
- `POST /conversations/{id}/messages` `{contentType, content}` → 发送(REST 兜底;实时走 WS;`contentType=image` 时 `content` 为图片相对 URL,≤4096 字符)
- `POST /media/upload-image`(**阶段 5b**,需登录)→ 私信图片上传:请求体为图片原始字节,`Content-Type` 须为 `image/jpeg|png|gif|webp`,大小 1B–10MB(声明 `Content-Length` 与实收字节双重校验,不符 → 1001)→ 写 S3 `images/{userId}/{uuid}.{ext}` → 返回 `{url:"/media/images/..."}`;客户端拼 `apiBaseUrl` 后经 `GET /media/{...}` 代理展示
- `POST /conversations/{id}/read` → 已读回执
- **WebSocket**:`/api/v1/ws/chat?token=<accessToken>`(鉴权用查询参数,JWT 插件不适用于 WS 握手)
  - 连上即收:`{"type":"connected","data":{"userId":"..."}}`
  - 客户端 → 服务端:`{"type":"send","conversationId":"...","content":"...","contentType":"text"}`(图片消息 `contentType:"image"`,`content` 为上传接口返回的相对 URL;阶段 5b)或 `{"type":"ping"}`
  - 服务端 → 客户端:`{"type":"message","data":{...}}`(含多端回显,客户端按消息 id 去重)/ `{"type":"pong"}` / `{"type":"error","data":{"message":"..."}}`
  - 客户端心跳 25s;断线指数退避重连 2/5/10/20/30s

## 直播 /api/v1/live(阶段 6,已接 SRS 真实推流)
- `GET /live/squares?limit` → 直播广场(不含推流参数;含 `streaming` 实时标记,服务端经 SRS API 批量探测)
- `POST /live` `{title}` → `{id, anchor, title, status:"living", viewerCount, likeCount, streamKey, rtmpUrl, playUrl, streaming, startedAt}`(推流参数仅主播可见:`GET /live/{id}` 在请求者为主播本人时同样返回)
  - `rtmpUrl = rtmp://<SRS_RTMP_HOST>/live/{streamKey}`(OBS/ffmpeg 推流地址)
  - `playUrl = http://<SRS_HTTP_HOST>/live/{streamKey}.m3u8`(HLS 播放地址;Web 端播放器内部改用同路径 `.flv`,HTTP-FLV 低延迟)
  - 默认配置:SRS_RTMP_HOST=localhost:1935,SRS_HTTP_HOST=localhost:8088(SRS HTTP 8080 映射),SRS_API_BASE=http://localhost:1985
- `GET /live/{id}` → `{live, viewers}`(在线人数;进入 +1;`live.streaming` 为 SRS 实时探测结果)
- `GET /live/{id}?refresh=1` → 同上但**不增加观看计数**(客户端 5s 轮询专用,避免虚增人数)
- `POST /live/{id}/events` `{type: "like"|"gift", count?}` → 返回最新 `{viewers, likeCount}`
- `POST /live/{id}/end`(仅主播;结束后广场不再展示;同时关闭弹幕房间并广播 live-ended)
- 直播回放(阶段 8d):下播后服务端 `ReplayRecorder` 后台录制(以 SRS 流列表判活 → ffmpeg 拉 HTTP-FLV 录 FLV → 无损转封装 MP4(+faststart)→ 上传 S3 `replays/{liveId}.mp4`),完成后写回 `LiveDto.replayUrl`(相对路径 `/media/replays/{liveId}.mp4`;录制中/空直播 <100KB 为 `null`)。`GET /live/{id}` 与 `?refresh=1` 均返回该字段;客户端直播间下播后轮询等待,生成即自动切换回放播放。媒体分发白名单含 `replays/` 前缀
- `GET /live/{id}/messages?limit` → 弹幕历史(阶段 6d 起读库 `live_messages`,下播后仍可查,limit 上限 200,按时间正序)
- `POST /live/{id}/messages` `{content}` → 发送弹幕(REST 兜底,WS 不可用时使用;内容 1–200 字、同房间同用户 500ms 限速;成功即向全房间广播)
- **WebSocket** `/api/v1/ws/live?token=<accessToken>&liveId=<id>`(实时弹幕通道,阶段 6b):
  - 客户端 → `{"type":"chat","content":"..."}` / `{"type":"ping"}`
  - 服务端 → `{"type":"connected","liveId":"...","history":[...]}`(入房即发最近历史)/ `{"type":"chat","data":{id,userId,username,nickname,content,createdAt,giftName?,giftIcon?,giftCount?}}`(广播;giftName 非空即礼物弹幕,阶段 6c)/ `{"type":"error","data":{"message":"..."}}` / `{"type":"live-ended"}`(主播下播,随后服务端关闭连接)/ `{"type":"pong"}`
  - 客户端心跳 25s;断线指数退避重连,live-ended 停止重连;重连后历史随 connected 帧重发,客户端按消息 id 去重
- SRS 不可达时 `streaming` 降级为 false(SrsClient 容错),不影响直播间其余功能

## 礼物与钱包 /api/v1(阶段 6c)
- `GET /gifts` → `{items: [{id, name, icon, coinPrice}]}`(上架礼物目录,按 sortOrder;icon 为 emoji)
- `GET /wallet` → `{balance}`(当前用户金币余额;users.coin_balance)
- `POST /wallet/recharge` `{amount}` → `{balance}`(充值,**演示接口**:amount 1–1,000,000 直接入账,无支付渠道;生产需对接支付网关 + 异步回调 + 平台抽成)
- `POST /live/{id}/gifts` `{giftId, count}` → `{message, balance}`(送礼物;count 1–99;校验:直播必须 living、不能送自己、礼物上架、余额充足;cost = coinPrice × count)
  - 服务端单事务:条件 UPDATE 原子扣款(`coin_balance >= cost`,影响 0 行即余额不足抛 400)→ 写 live_gifts 流水 → 主播 coin_balance 入账 → 返回新余额
  - 礼物弹幕复用 `LiveChatMessage`(giftName/giftIcon/giftCount 非空即礼物),服务端向全房间广播(含发送方),客户端按消息 id 去重;弹幕 content 形如 `送达 🌹 玫瑰 x3`
  - 错误:余额不足 / 礼物不存在或下架 / 非 living / 送自己 → 400(insufficient coin balance 等)
- 注:`POST /live/{id}/events` 的 `type:"gift"` 为旧版点赞式计数事件(不落钱包),真实打赏走本接口

## 电商/广告 /api/v1(阶段 9,框架预留 · 公开只读)
- `GET /products?category=&limit=` → `[{id, title, description, priceCents, currency, imageUrl, landingUrl, category}]`(商品目录,仅 enabled,createdAt 倒序;category 可选过滤;价格以分为单位)
- `GET /products/{id}` → 商品详情(不存在或已下架 → 404,code=1004)
- `GET /ads?placement=feed|profile|live&limit=` → `[{id, advertiserName, title, imageUrl, landingUrl, placement}]`(广告位按 weight 降序投放;未知 placement → 空列表)
- 注:本阶段为只读框架(V11__commerce.sql);卖家入驻/购物车/订单/结算、广告竞价/频控/feed 注入等为后续演进,见 `docs/05-commerce-ads.md`

## 通知 /api/v1/notifications(阶段 7)
- `GET /notifications?cursor&limit&type=` → `{items: [{id, type, actor, targetType, targetId, videoId?, content, read, createdAt}], nextCursor}`
- `GET /notifications/unread-count` → `{count}`
- `POST /notifications/{id}/read` → 单条已读
- `POST /notifications/read-all` → 全部已读
- 通知触发:点赞视频 / 评论视频 / 被关注(写入 notifications 表,客户端收件箱铃铛展示角标)
- 阶段 8b:通知写入后向接收者已注册设备经 `PushDispatcher` 分发推送;配置 FCM 后 android/ios 令牌走 FCM HTTP v1(web 令牌跳过),未配置时仅日志

## 推送设备 /api/v1/devices(阶段 8b)
- `POST /devices/register` body `{platform: "android"|"ios"|"web", pushToken}` → `{id, platform, createdAt, updatedAt}`(同 user+platform+token 幂等,只刷新 updatedAt)
- `GET /devices` → `[{id, platform, createdAt, updatedAt}]`(按 updatedAt 倒序)
- `DELETE /devices/{id}` → 注销自己的设备(非本人/不存在返回 1004)
- 令牌由客户端 Firebase Messaging / APNs 获取后上报;服务端只存储与分发,不做令牌合法性校验(生产应校验 FCM 注册响应)

## 管理端 /api/v1/admin(阶段 7d)
- 鉴权:请求头 `X-Admin-Key` 必须与服务端 `ADMIN_API_KEY` 一致(留空则整体禁用;默认值为开发密钥,生产必须覆盖),否则 1003/403
- `POST /admin/users/{id}/ban` body `{reason}` → `{userId, status: "banned"}`;记录封禁原因(V8 迁移 `users.ban_reason`)、吊销该用户全部 refresh token;已签发的 access token 由认证层每请求查封禁状态即时拦截(403/2002),登录/刷新同样拒绝
- `POST /admin/users/{id}/unban` → `{userId, status: "active"}`;清空封禁原因
- 用户不存在 1004/404;对已删除用户封禁 1005/409
- UserDto 新增 `status` 字段(active | banned | deleted),所有返回用户的接口均携带
- `GET /admin/metrics`(阶段 9)→ 运维指标快照,供监控面板/告警轮询。返回:`timestamp`、`uptimeSeconds`,以及分组计数 `users`(total/active/banned/newLast7Days/teenModeEnabled)、`videos`(total/published/newLast24h/assetsReady)、`uploads`(total/pending/uploaded/failed)、`interactions`(likes/comments/favorites/feedEvents)、`social`(follows/conversations/messages)、`live`(totalLives/livingNow/liveMessages/srsReachable)、`monetization`(giftsSent/coinVolume)、`moderation`(reports/reportsPending)、`dependencies`(database/srs 健康布尔)、`clientPerformance`(阶段 8 · L166:客户端体验指标聚合,按指标类型分组,每组 `{count,p50,p95,p99,min,max,avg}`(ms);样本来自 `POST /metrics/client` 上报,内存态、每类最近 1000 个,无样本时该组缺省)。计数为 PostgreSQL 实时聚合;DB 异常时对应组降级为 0 且 `dependencies.database=false`;SRS 探测 2s 超时降级 `srsReachable=false`,不影响其余指标。

## 错误码约定(节选)
| code | 含义 |
|---|---|
| 0 | 成功 |
| 1001 | 参数错误 |
| 1002 | 未认证 |
| 1003 | 无权限 |
| 1004 | 资源不存在 |
| 1005 | 重复操作(幂等冲突) |
| 1006 | 触发限流 |
| 2001 | 验证码错误或过期 |
| 2002 | 账号封禁 |
| 3001 | 上传会话过期 |
| 3002 | 视频审核未通过 |
| 5000 | 内部错误 |
| 5001 | 未实现(占位接口) |

## 实现注意(Ktor 3 / 已踩坑)
- **CORS**:Ktor 3 内置 Cors 插件会破坏 OPTIONS 预检(裸 403)。现方案:不用插件,`DefaultHeaders` 固定 `Access-Control-Allow-Origin: *` + 路由根 `options("{...}")` 回显 Origin/Methods/Headers。
- WebSocket 路由注册在 `authenticate` 块**之外**(JWT 插件不处理 WS 握手),token 手动校验。
- `GET /api/v1/videos` 列表端点**不存在**(404 属预期);单视频用 `GET /videos/{id}`。
- 媒体 Range 请求:通配符参数从 `request.local.uri` 解析(Ktor 3 `{...}` 经 `call.parameters` 取值异常)。