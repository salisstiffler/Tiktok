# Ripple 架构设计文档

版本: 1.0 · 状态: 基线 · 适用范围: 全平台

---

## 1. 总体架构

```
┌─────────────────────────────────────────────────────────────────┐
│                         客户端层 (Flutter)                       │
│  Feed流 │ 拍摄/剪辑/上传 │ 互动(赞/评/藏/关) │ 私信 │ 直播 │ 搜索 │
└───────────────┬─────────────────────────────────────────────────┘
                │ HTTPS (REST + WebSocket)
┌───────────────▼─────────────────────────────────────────────────┐
│                      接入层 (Nginx/ALB + CDN)                    │
│         TLS 终结 · 限流 · 静态资源与视频分发 · 负载均衡            │
└───────────────┬─────────────────────────────────────────────────┘
                │
┌───────────────▼─────────────────────────────────────────────────┐
│                     应用层 (Ktor / Netty)                        │
│  ┌──────────┬──────────┬──────────┬──────────┬──────────────┐  │
│  │ Auth服务  │ 用户服务  │ 视频服务  │ Feed服务  │ 互动服务      │  │
│  ├──────────┼──────────┼──────────┼──────────┼──────────────┤  │
│  │ 搜索服务  │ 私信服务  │ 直播服务  │ 审核服务  │ 推荐服务*     │  │
│  └──────────┴──────────┴──────────┴──────────┴──────────────┘  │
│   * 推荐服务初期内嵌,后期拆分为独立服务(见 §7)                    │
└──────┬────────────┬────────────┬────────────┬──────────────────┘
       │            │            │            │
┌──────▼─────┐ ┌────▼─────┐ ┌────▼─────┐ ┌────▼──────────┐
│ PostgreSQL │ │  Redis   │ │ MinIO/S3 │ │ 媒体转码集群    │
│ 主业务数据  │ │ 缓存/队列 │ │ 对象存储  │ │ FFmpeg Worker │
└────────────┘ └──────────┘ └──────────┘ └───────────────┘
```

**单体先行、边界预留微服务**:第一阶段为单一 Ktor 应用(模块化包结构),
每个领域包(iam/video/feed/social/messaging/live/recommendation/moderation)
之间只通过接口通信,后续可无痛拆分为独立服务。

> 对象存储:图中 MinIO/S3 为 S3 兼容层的代表。本地开发栈使用 SeaweedFS(MinIO 官方镜像
> 已从 Docker Hub 下架),S3 协议一致,`AppConfig` 仅改 `S3_ENDPOINT`/凭据即可切换;
> 生产可部署 MinIO 集群或直接使用云厂商 S3。详见 ai-knowledge-base/runbook.md。

---

## 2. 客户端架构 (Flutter)

### 2.1 分层

```
lib/
├── main.dart                 # 入口: ProviderScope + 全局初始化
├── app.dart                  # MaterialApp、路由表、主题
├── core/                     # 与业务无关的基础设施
│   ├── config/               #   环境配置(flavor: dev/staging/prod)
│   ├── network/              #   Dio 封装、拦截器(鉴权/重试/日志)、错误映射
│   ├── router/               #   go_router 路由与守卫(登录墙)
│   ├── storage/              #   shared_preferences / 文件缓存
│   ├── theme/                #   设计令牌(颜色/字号/间距)、主题
│   └── utils/                #   格式化工具、扩展
├── data/                     # 数据层:DTO ↔ 领域模型、Repository 实现
│   ├── models/
│   ├── remote/               #   API 客户端
│   └── repositories/
├── domain/                   # 领域层:实体、用例接口(保持纯净)
└── features/                 # 按功能垂直切分
    ├── splash/               #   启动页
    ├── auth/                 #   登录/注册/游客模式
    ├── feed/                 #   竖屏沉浸式 Feed(核心)
    ├── capture/              #   拍摄、片段拼接、滤镜、封面、发布
    ├── profile/              #   个人主页、编辑资料、他人主页
    ├── discover/             #   搜索、热门、话题标签
    ├── interactions/         #   点赞/评论/收藏/关注 组件与页面
    ├── inbox/                #   私信会话列表、聊天页
    ├── live/                 #   直播广场、观看、开播
    └── settings/             #   设置、隐私、通知、青少年模式
```

### 2.2 关键决策

| 决策 | 选择 | 理由 |
|---|---|---|
| 状态管理 | Riverpod 3 | 编译期安全、可测试、适合 Feed 预取等异步流 |
| 导航 | go_router | 声明式、深链支持好、Web/移动端一致 |
| 网络 | Dio + 拦截器链 | 统一鉴权刷新、超时重试、错误规范化 |
| 视频播放 | video_player + 自研预加载器 | 前后 2 个视频预加载,滑动无缝衔接 |
| 视频源 | camera(拍摄)+ 服务端转码后的 HLS/MP4 | 拍摄端只产源文件,播放端统一用转码产物 |
| 上传 | 分片直传 S3(预签名 URL) | 大文件不经过应用服务器,弱网可断点续传 |
| 本地缓存 | 内存 LRU + 磁盘缓存(封面/元数据) | Feed 秒开、离线草稿箱 |

### 2.3 Feed 性能要点(核心体验)

1. **预取策略**:进入页面后预取下一页 6 条元数据;播放器预加载前后各 1 个视频的首帧与音频。
2. **列表实现**:`PageView` + `keepAlive`,配合 `Sliver` 自定义 overlay(头像/文案/音乐条)。
3. **首帧优化**:封面图先行占位(video_player 懒绑定),起播即见画面。
4. **内存控制**:离屏 3 个以上的播放器实例主动释放;视频缓存上限可配置(默认 500MB)。
5. **预加载带宽**:仅 Wi-Fi 下预加载完整视频,移动网络只预加载元数据+前 2 秒。

---

## 3. 服务端架构 (Ktor)

### 3.1 模块与包结构

```
server/src/main/kotlin/com/ripple/server/
├── Application.kt            # 组装入口: 插件 + 路由 + DI
├── config/AppConfig.kt       # 环境变量/配置加载(12-factor)
├── plugins/                  # Ktor 插件:序列化/CORS/JWT/限流/监控
├── routes/                   # HTTP/WS 端点定义(薄层,只做参数校验与编排)
├── services/                 # 业务逻辑(每领域一个 Service 接口+实现)
├── repositories/             # 数据访问(Exposed DAO,事务边界在此)
├── domain/                   # 领域模型与 DTO
├── media/                    # 转码任务、S3 存储、HLS 打包
├── realtime/                 # WebSocket: 私信、直播信令、互动通知
└── db/                       # 连接池、Flyway 迁移入口
```

### 3.2 关键技术选型

| 关注点 | 选型 | 说明 |
|---|---|---|
| HTTP 框架 | Ktor 3 + Netty | 高性能、原生 Kotlin、协程一体 |
| ORM | Exposed (JetBrains) | 与 Kotlin 协程/类型安全匹配 |
| 数据库迁移 | Flyway | SQL 版本化,商用可审计 |
| 缓存/计数 | Redis 7 | 点赞数/关注数/在线状态/Feed 缓存/分布式锁 |
| 对象存储 | S3 协议(开发 SeaweedFS,生产 MinIO/云 S3 无缝切换) | 原始视频/转码产物/封面/头像 |
| 消息队列 | Redis Streams(初期)→ Kafka(规模化) | 转码任务、审核任务、计数异步落库 |
| 认证 | JWT(access 15min + refresh 30d 轮换) | 支持手机号/邮箱/第三方 OAuth |
| 实时通信 | Ktor WebSocket + Redis Pub/Sub 广播 | 多实例水平扩展必需 |
| 搜索 | PostgreSQL 全文检索(初期)→ Meilisearch/ES | 视频/用户/话题搜索 |
| 转码 | FFmpeg Worker 池(独立进程/容器) | 上传完成后异步触发,产出 HLS 多码率 |
| 流媒体 | SRS 5(RTMP 推流 → HTTP-FLV/HLS 分发) | 直播;Web 端 mpegts.js 播 FLV、移动端 video_player 播 HLS,详见 ADR-017 |

### 3.3 API 设计约定

- 风格: RESTful,资源复数,版本前缀 `/api/v1`。
- 统一响应包裹:
  ```json
  { "code": 0, "message": "ok", "data": { ... } }
  ```
  业务错误用非零 `code` + HTTP 状态码(400/401/403/404/409/429/500)。
- 分页: 游标式(`cursor` + `limit`),不用 offset(Feed 场景 offset 性能差且易重复)。
- 幂等: 写操作支持 `Idempotency-Key` 头;互动类接口(点赞/关注)天然幂等语义。
- 限流: 接入层 + 应用层双层,按用户/IP/端点分级。

### 3.4 数据模型(核心表)

| 表 | 关键字段 | 说明 |
|---|---|---|
| users | id, username, phone/email, password_hash, avatar, bio, status | 账号 |
| user_profiles | user_id, nickname, birth_year, region | 资料(可编辑部分) |
| follows | follower_id, followee_id, created_at | 关注关系(联合索引) |
| videos | id, author_id, description, status(pending/processing/published/blocked), duration, cover, media_bundle_id | 视频元数据 |
| video_assets | video_id, variant(360p/720p/1080p), url, codec, bitrate | 转码产物 |
| likes | user_id, target_type(video/comment), target_id | 点赞(通用) |
| favorites | user_id, video_id | 收藏 |
| comments | id, video_id, user_id, content, parent_id, like_count, status | 评论(支持二级回复) |
| follows/hashtags | hashtag, video_count | 话题 |
| conversations | id, type(dm/group), member 列表(JSONB/关联表) | 会话 |
| messages | id, conversation_id, sender_id, content_type, content, status | 私信消息 |
| lives | id, anchor_id, title, status, room_url, viewer_peak | 直播 |
| feed_events | user_id, event_type, video_id, weight, created_at | 行为埋点(推荐特征) |
| moderation_queue | target_type, target_id, reason, status, reviewer | 审核队列 |

索引原则:所有列表查询走 `(user_id, created_at)` / `(video_id, created_at)` 复合索引;
计数(likes_count 等)冗余在行内 + Redis 异步同步,避免 COUNT(*)。

### 3.5 视频上传与转码管线

```
客户端                          服务端                          存储
  │ 1. POST /videos/upload-intent │                               │
  │──────────────────────────────>│ 生成 S3 预签名分片 URL          │
  │ 2. 分片直传(断点续传)          │                               │
  │──────────────────────────────────────────────────────────────>│
  │ 3. POST /videos/complete      │                               │
  │──────────────────────────────>│ 入队转码任务(Redis Stream)     │
  │                               │ 4. FFmpeg Worker 拉取源文件     │
  │                               │    转码 360p/720p/1080p HLS    │
  │                               │ 5. 回写 video_assets,状态      │
  │                               │    processing→published        │
  │ 6. WebSocket/轮询 通知就绪     │                               │
```

- 源文件保留 30 天后清理;转码产物永久(按策略降存储层级)。
- 审核与转码并行:机审(封面/关键帧/文案)先于分发,机审通过才进 Feed。

### 3.6 Feed 推荐(分阶段)

- **P0(可上线)**:关注流(时间倒序)+ 热门流(热度分 = f(完播率,点赞率,评论率,分享率,时间衰减)),Redis ZSET 实时维护热度榜。
- **P1**:行为特征召回(协同过滤 user-CF/item-CF),每日离线批处理 + 在线重排。
- **P2**:深度模型(双塔召回 + 精排),独立 recommendation 服务 + 特征平台。

---

## 4. 安全与合规(商用基线)

| 项 | 措施 |
|---|---|
| 传输 | 全链路 TLS;证书固定(可选);API 签名防重放(HMAC + timestamp + nonce) |
| 认证 | JWT 短效 access + refresh 轮换;密码 argon2id;登录异常检测 |
| 授权 | 行级校验(资源归属);RBAC(用户/创作者/审核员/管理员) |
| 数据安全 | 密码/密钥仅存哈希或 KMS;日志脱敏;备份加密 |
| 内容安全 | 上传即机审(鉴黄/暴恐/敏感信息)→ 人审队列 → 用户举报通道;先审后发 |
| 未成年人 | 青少年模式(时长限制/内容池);实名与年龄门槛 |
| 隐私 | 隐私政策/用户协议;数据删除权(GDPR/个保法);最小化采集 |
| 可用性 | 无状态服务多副本;DB 主从;Redis 持久化;S3 多副本;健康检查+自动重启 |

---

## 5. 可观测性与运维

- **日志**: 结构化 JSON(logback),traceId 贯穿请求链路。
- **指标**: Micrometer → Prometheus;/metrics 暴露;Grafana 看板(QPS/延迟/错误率/转码积压)。
- **追踪**: OpenTelemetry(初期采样,生产全采关键路径)。
- **告警**: 5xx 比例、P95 延迟、转码队列深度、审核积压、DB 连接池。
- **部署**: Docker 多阶段构建;staging/prod 双环境;蓝绿或滚动发布;Flyway 迁移前置检查。

---

## 6. 扩展性

- 水平扩展:应用无状态(会话在 JWT/Redis),WebSocket 用 Redis Pub/Sub 广播。
- 读写分离:Feed/互动读多写少,PG 只读副本承接列表查询。
- 拆分顺序(当单体成为瓶颈时):① 媒体转码 Worker(已独立进程)→ ② 推荐服务 → ③ 私信/直播实时服务 → ④ 审核后台。

---

## 7. 已识别风险与对策

| 风险 | 对策 |
|---|---|
| 转码成本与延迟 | 客户端预压缩;分级转码(热门视频才出 1080p);Worker 弹性伸缩 |
| Feed 首屏慢 | 元数据预取 + 封面占位 + CDN 就近;指标监控首帧 P95 |
| 单机 WebSocket 连接数 | 早期 Netty 调优(fork/join, 连接池);规模化后拆独立实时服务 |
| 推荐冷启动 | P0 用热度+关注兜底;埋点先行,数据积累后切个性化 |
| 内容合规 | 机审前置 + 人审兜底 + 举报快速响应 SLA |
