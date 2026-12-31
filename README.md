# Ripple —— 竖屏短视频平台(原创)

对标主流短视频产品全部功能的**原创品牌**平台:Flutter 客户端 + Ktor 服务端。

> 本仓库为原创设计与实现,不复制任何第三方产品的界面、品牌、文案或专有素材。

## 当前状态

阶段 0–7 已完成并通过端到端验证,阶段 8a(分段拍摄)已完成(见 [路线图](docs/03-roadmap.md)):

- **账号**:注册/登录(邮箱/用户名 + 密码)、JWT 刷新轮换、资料编辑、关注体系
- **视频**:上传(含**分段拍摄**:多段录制/多文件 → FFmpeg 按序拼接)→ 转码(720p MP4 + 封面)→ 发布;沉浸式 Feed(推荐/关注/热门)
- **互动**:点赞、评论(含回复)、收藏、分享、举报
- **搜索发现**:视频/用户搜索、搜索建议、热门话题、#话题页
- **私信**:会话列表、WebSocket 实时收发(心跳 + 断线重连)、已读回执、**图片消息**(选图上传→收发→气泡渲染,会话摘要显示 `[图片]`)
- **直播**(已接 SRS 真实流媒体):广场(LIVE 徽章)、开播(RTMP 推流参数,OBS/ffmpeg 可推)、
  Web 端 HTTP-FLV 低延迟播放(mpegts.js)、移动端 HLS 播放、推流状态实时检测、点赞、**实时弹幕**(WS + REST 兜底、断线重连、下播即关)、**直播礼物 + 金币钱包**(礼物面板、原子扣款、主播入账、礼物弹幕)、下播
- **通知**:点赞/评论/关注通知中心、未读角标、全部已读

待做:移动端真实化余下项(FCM/APNs 推送)、多码率 HLS、真实支付渠道(充值现为演示接口)、商业化。

## 仓库结构

```
ppx/
├── client/                  # Flutter 客户端(短视频 Feed、拍摄上传、社交互动、私信、直播)
├── server/                  # Ktor 服务端(REST API、认证、媒体、推荐、IM、直播信令)
├── docs/                    # 架构设计、开发文档、路线图
│   └── ai-knowledge-base/   # AI 知识库(供 AI 助手/新成员快速上手)
├── docker-compose.yml       # 本地基础设施: PostgreSQL + Redis + SeaweedFS(S3 兼容)+ SRS(流媒体)
└── README.md
```

## 文档入口

| 文档 | 说明 |
|---|---|
| [docs/01-architecture.md](docs/01-architecture.md) | 总体架构设计(客户端/服务端/数据/媒体管线/推荐/扩展性) |
| [docs/02-development-guide.md](docs/02-development-guide.md) | 开发指南(环境、规范、分支、测试、发布) |
| [docs/03-roadmap.md](docs/03-roadmap.md) | 分阶段实施路线图与功能清单 |
| [docs/04-deployment.md](docs/04-deployment.md) | 部署与多区域架构(拓扑/DR/容量/SLO) |
| [docs/05-commerce-ads.md](docs/05-commerce-ads.md) | 电商/广告框架设计与演进路线 |
| [docs/06-apm.md](docs/06-apm.md) | 性能指标与 APM 埋点(冷启动/首帧) |
| [docs/ai-knowledge-base/](docs/ai-knowledge-base/) | AI 知识库索引 |

## 快速开始

### 1. 启动基础设施

```bash
docker compose up -d
```

### 2. 启动服务端

```bash
cd server
.\gradlew.bat run        # Windows(默认 :8080;端口被占时 $env:PORT='18080')
# ./gradlew run          # macOS/Linux
```

健康检查: `http://localhost:8080/health`(改端口后对应调整)

### 3. 启动客户端

```bash
cd client
flutter pub get
flutter run
```

Web 预览:

```bash
flutter build web --release --dart-define=API_BASE_URL=http://localhost:8080
# 本机 8080 被占时:$env:PORT='18080' 起服务端,dart-define 用 http://localhost:18080
dart tool_serve.dart build/web 5173    # 浏览器打开 http://localhost:5173
```

直播推流测试(需 SRS 容器运行,`docker compose up -d srs`):

```powershell
# server\e2e-live.ps1 为端到端脚本:注册→开播→ffmpeg 推流→FLV/HLS 校验
# 用 OBS 或 ffmpeg 推流到 rtmp://localhost:1935/live/{streamKey}(开播接口返回)
```

注意:重新构建后浏览器需**整页刷新**(仅改 URL hash 不会重新加载 JS)。

## 技术栈

- **客户端**: Flutter 3.x, Riverpod 状态管理, Dio 网络层, video_player/camera 媒体, mpegts.js(Web 直播拉流)
- **服务端**: Kotlin 2.x + Ktor 3.x (Netty), Exposed ORM, PostgreSQL 16, Redis 7, S3 对象存储(开发 SeaweedFS/生产可切 MinIO 或云 S3), Flyway 迁移, JWT 认证
- **流媒体**: SRS 5(RTMP 推流 → HTTP-FLV/HLS 分发, docker 部署)
- **媒体管线**: 客户端转码预检 → 分片直传对象存储 → 服务端异步转码(HLS 多码率)→ CDN 分发
- **推荐**: 冷启动规则 + 行为特征召回/排序(独立 recommendation 服务,预留)

## 许可

专有软件。保留所有权利。
