# 领域模型

> 与 `server/src/main/kotlin/com/ripple/server/db/Tables.kt` 及 Flyway 迁移(V1__init / V2__video_uploads / V3__notifications)一一对应。
> 设计目标与当前实现的差异在各实体内注明(标注「实现差异」)。

## 实体关系概览(18 张表)

```
User 1──n Video              (作者)
User n──n User               (follows: 关注)
User 1──n Comment            (评论者,支持 parent_id 二级回复)
Video 1──n Comment
Video 1──n VideoAsset        (转码产物,当前仅 720p MP4)
Video 1──n VideoUpload       (上传会话)
User 1──n RefreshToken       (refresh 轮换)
User 1──n Like               (target: video|comment)
User 1──n Favorite           (收藏视频)
User n──n Conversation       (conversation_members 成员)
Conversation 1──n Message
User 1──n Live               (主播)
User 1──n FeedEvent          (行为埋点,预留)
User 1──n Notification       (通知中心)
User 1──n ModerationReport   (举报)
Hashtag 1──n VideoTag n──1 Video (话题关联)
```

## 核心实体字段

### User
`id (bigint), username (unique,64), phone?, email?, password_hash (nullable,短信登录用户可空), avatar_url?, nickname, bio, status (active|banned|deleted), ban_reason? (阶段 7d,封禁原因), follower_count, following_count, coin_balance (金币钱包,阶段 6c), created_at, updated_at`

### Video
`id, author_id, description, status, duration_ms, cover_url?, source_key?, like_count, comment_count, share_count, favorite_count, created_at, published_at?`

**状态机**(实现):
```
(pending) → processing → published     # complete 后 Worker 转码,成功即 published
                          ↘ failed      # 转码失败(可重传)
published → 作者软删(删除视频接口)
```
**实现差异**:机审状态 pending_review/blocked 预留未接审核 API;当前 complete 后即进转码。

### VideoAsset
`id, video_id, variant (360p|720p|1080p), playlist_url, bitrate_kbps, codec, width, height, ready`
**实现差异**:当前 Worker 仅产出 `videos/{id}/720p.mp4`(单码率 MP4,非 HLS),封面 `videos/{id}/cover.jpg`。

### VideoUpload(上传会话)
`id, user_id, object_key, status (pending|uploaded|transcoding|published|failed|expired), size_bytes, content_type, video_id?, expires_at, created_at, updated_at`

### Follow
`id, follower_id, followee_id, created_at` — 唯一索引 (follower_id, followee_id);关注/取关幂等。

**user_blocks(拉黑,阶段 7b;7c 方向展示)**:`id, blocker_id, blocked_id, created_at` — UNIQUE(blocker_id, blocked_id) + 两方向索引;拉黑幂等(insert ignore),解除为物理删除。UserDto.isBlocked 表示"任一方向存在拉黑";阶段 7c 增加 `blockedByMe`/`blockedMe` 方向字段(主页接口按查看者视角计算),客户端据此区分横幅文案与「我拉黑的/拉黑我的」双列表;拉黑关系阻断:feed/搜索/话题/他人作品/视频详情(404)/私信(403)。

### Comment
`id, video_id, user_id, parent_id? (二级回复), content, like_count, reply_count, status (visible|hidden|deleted), created_at`

### Like / Favorite
`user_id, target_type (video|comment), target_id` / `user_id, video_id` — 均唯一索引,接口幂等(重复点赞返回当前计数,code 1005 表示已存在)。

### RefreshToken
`id, jti (unique), user_id, expires_at, revoked, created_at` — 每次刷新轮换,登出/封禁可吊销。

### Conversation / Message
`Conversation: id, type (dm), created_at` + 成员表 `conversation_members(conversation_id, user_id, last_read_at)`
`Message: id, conversation_id, sender_id, content_type (text|image|system), content, status (sent|read), created_at`
**实现差异**:DM 会话按成员集合幂等创建/复用(必须验证双方成员归属);**图片消息已实装(阶段 5b)**——`POST /media/upload-image` 上传原始字节(jpeg/png/gif/webp,≤10MB)写 S3 `images/{userId}/{uuid}.{ext}` 返回相对 URL,该 URL 作为 `content` 存入 `content_type=image` 消息;媒体代理白名单放行 `images/` 前缀;客户端聊天页选图上传后经 WS/REST 发送,CachedNetworkImage 渲染,会话列表摘要显示 `[图片]`。多端同步经 WS 回显+客户端按消息 id 去重。

### Live
`id, anchor_id, title, status (living|ended|banned), stream_key (unique,64), viewer_peak, started_at, ended_at?`
**实现差异**:REST 生命周期(开播/进入/点赞事件/下播)已接 SRS 真实流媒体——开播生成 64 位随机 streamKey 并产出 RTMP 推流地址;流是否在播以 SRS API 实时探测(`streaming` 字段,非落库)。弹幕(阶段 6b;阶段 6d 持久化):`LiveChatMessage: id, liveId, userId, username, nickname, content, createdAt, giftName?, giftIcon?, giftCount?`(giftName 非空即礼物弹幕,阶段 6c),**发送即落库** `live_messages` 表(id 由 BIGSERIAL 生成后回填、username/nickname 为发送时快照、下播保留),WS 实时广播 + REST 历史/发送兜底,历史回放统一读库(最近 50 条)。

### Gift / LiveGift / 钱包(阶段 6c)
- **Gift**(礼物目录):`id, name, icon (emoji), coin_price, sort_order, enabled` — 6 条种子(玫瑰🌹10/爱心❤️20/甜甜圈🍩50/火箭🚀100/皇冠👑500/跑车🏎️1000)
- **LiveGift**(礼物流水):`id, live_id, sender_id, receiver_id (=直播主播), gift_id, gift_count, coin_total, created_at` — 每次发送落一条
- **钱包**:`users.coin_balance`(金币余额)
**实现差异**:发送为单事务——条件 UPDATE 原子扣款(`coin_balance >= cost`,影响 0 行即余额不足)→ 写流水 → 主播入账 → 返回新余额;礼物弹幕复用 LiveChatMessage 广播(含发送方),客户端按消息 id 去重。充值为演示接口(1–1,000,000 直接入账),生产需对接支付网关 + 平台抽成。

### Notification
`id, user_id, actor_id?, type (like|comment|follow|system), target_type?, target_id?, video_id?, content?, read, created_at`
— 点赞视频/评论视频/被关注时写入;收件箱游标分页 + 未读数 + 单条/全部已读。
**阶段 8b**:写入后经 PushDispatcher 向接收者全部已注册设备分发推送(失败仅记日志,不影响落库)。android/ios 令牌经 FCM HTTP v1 发送(FcmPushDispatcher,配置齐备时启用);web 平台令牌不走 FCM;FCM 返回 UNREGISTERED 时自动删除该设备行。

### Device(推送设备,阶段 8b)
`id, user_id (FK→users), platform (android|ios|web), push_token, created_at, updated_at`
— 唯一索引 `(user_id, platform, push_token)` 保证注册幂等;客户端上报 FCM/APNs 令牌。
**实现差异**:分发实现二选一——配置 `FCM_PROJECT_ID`+`FCM_CREDENTIALS` 时用 FcmPushDispatcher(HTTP v1,令牌缓存、UNREGISTERED 自清理),否则 LoggingPushDispatcher 日志占位;APNs 未接;生产应改异步队列分发并校验令牌。

### ModerationReport
`reporter_id, target_type (video|comment|user), target_id, reason, status (pending|...), created_at` — 举报入库;机审/人审队列预留。

### Hashtag / VideoTag
`hashtags: id, tag (unique), video_count` / `video_tags: video_id, hashtag_id` — 视频 complete 时从描述解析 `#标签`(不区分大小写,≤32 字符)写入;热门话题榜按 video_count 排序。
**实现差异**:话题计数在发布时维护,编辑描述不回补/回退。

### FeedEvent(行为埋点,阶段 8c 启用)
`id, user_id, video_id?, event_type, weight, created_at` — 推荐系统唯一行为事实源。
- **写入方**:客户端批量上报 `view/finish`(POST /feed/events);服务端在 like/comment/favorite/share/follow 接口内自动写入(权重 3/4/3/2/5)。
- **幂等**:`recordOnce` 按 (user_id, video_id, event_type) 唯一,follow 类事件 video_id 为 NULL。
- **读取方**:RecommendationService(30 天窗口、7 天半衰期时间衰减 → 兴趣向量 → ItemCF 召回 → 在线重排)。
- **表结构**:V1 迁移已建,阶段 8c 起实际使用(此前预留未写)。

## 计数策略
- 行内冗余计数:`videos.like_count/comment_count/share_count/favorite_count`、`users.follower_count/following_count`、`comments.like_count/reply_count`、`hashtags.video_count`。
- 写入路径(实现):**互动接口在同一事务内写明细表 + 行内计数**(简单正确);Redis INCR + 异步批量刷回为规模化优化,预留未启用。
- 读取路径:列表接口直接读行内冗余字段。

## ID 规范
- 所有表主键 `bigint`(数据库自增);**对外 JSON 一律序列化为字符串**(避免 JS 精度问题)。
- 时间戳:数据库 `bigint` 毫秒;API 返回亦为毫秒整数。

## 分页规范
- 游标格式 `"<created_at>:<id>"`(不透明,Base64 可选);响应 `{items, nextCursor}`。
- 例外:评论/会话/消息/搜索列表当前返回裸数组(客户端两种形态都兼容)。