# Runbook(常见操作)

## 启动/停止基础设施
```bash
docker compose up -d          # 启动 PostgreSQL/Redis/SeaweedFS(S3)
docker compose down           # 停止(数据保留在 volumes)
docker compose down -v        # 停止并清空数据(慎用)
```

## 服务端
```bash
cd server
..\gradlew.bat run            # 前台运行(默认 :8080)
curl http://localhost:8080/health
```
- 配置:12-factor,全部走环境变量(见 `server/src/main/kotlin/com/ripple/server/config/AppConfig.kt`),开发默认值对应 docker-compose 的本地栈;常用:`DATABASE_URL` / `DATABASE_USER` / `DATABASE_PASSWORD` / `REDIS_URL` / `S3_ENDPOINT` / `JWT_SECRET` / `SEED_DEMO`。
- 端口冲突:`$env:PORT=8081; ..\gradlew.bat run`

## 客户端
```bash
cd client
flutter pub get
flutter run                   # dev
flutter run --flavor prod     # 生产 flavor
flutter analyze               # 静态检查(必须零告警)
flutter test                  # 单元测试
```

### Web 构建与本地预览
```bash
cd client
flutter build web --release    # Web 默认 API 基址 http://127.0.0.1:18080(kIsWeb 分支)
dart tool_serve.dart build/web 5173    # 静态服务 http://localhost:5173
```
- 指向其他后端时加 `--dart-define=API_BASE_URL=http://<host>:18080`。
- 重新构建后浏览器**必须整页刷新**(仅改 hash 不会重新加载 JS;可用 `?r=<随机数>` 前缀强制重载)。
- WebSocket 联调:任意 WS 客户端连 `ws://localhost:18080/api/v1/ws/chat?token=***` 发 `{"type":"ping"}` 应回 `{"type":"pong"}`(帧协议见 api-spec.md)。

## 对象存储(开发:SeaweedFS)
- MinIO 官方镜像已从 Docker Hub 下架,开发栈改用 SeaweedFS(S3 API 兼容,`AppConfig` 的 `S3_*` 配置不变)。
- S3 API:`http://localhost:9000`(SeaweedFS 开发模式不校验凭据);filer Web UI:`http://localhost:8888`。
- 桶:`ripple-dev`(source/asset/cover/avatar),上传管线(阶段 2)首次使用时由服务端创建。
- 生产环境可换回 MinIO 或云 S3(改 `S3_ENDPOINT`/凭据即可)。

## 流媒体(开发:SRS)
```bash
docker compose up -d srs      # 或手工: docker run -d --name ripple-srs -p 1935:1935 -p 1985:1985 -p 8088:8080 ossrs/srs:5
```
- 端口:RTMP 推流 `1935`;HTTP API `1985`;HTTP 分发 `8088`(容器内 8080,HLS + HTTP-FLV,CORS 已开)。
- 服务端配置(AppConfig):`SRS_RTMP_HOST=localhost:1935`、`SRS_HTTP_HOST=localhost:8088`、`SRS_API_BASE=http://localhost:1985`。
- 查看在线流:`curl http://localhost:1985/api/v1/streams/?count=20`;容器日志:`docker logs ripple-srs`。
- 推流测试(ffmpeg):`ffmpeg -re -stream_loop -1 -i test-clip.mp4 -c copy -f flv rtmp://127.0.0.1:1935/live/{streamKey}`
- 端到端脚本:`pwsh server\e2e-live.ps1`(注册→开播→推流→SRS 检测 streaming→FLV 头/HLS m3u8 校验→清理)。
- 弹幕端到端脚本:`pwsh server\e2e-livechat.ps1`(注册双用户→开播→主播 WS 入房 connected+history→弹幕广播回显→空内容拒绝→心跳 ping/pong→观众入房收历史→REST 历史/发送兜底→下播 live-ended 广播;全过输出 `E2E LIVECHAT PASS`)。
- 弹幕持久化脚本(阶段 6d):`pwsh server\e2e-livechat-persist.ps1`(注册三用户→开播→双观众 REST 弹幕→充值送礼物→历史 3 条含礼物正序→下播→下播后历史仍可查→DB `live_messages` 行数核对;全过输出 `E2E LIVECHAT PERSIST PASS`)。DB 核对:`docker exec ripple-postgres psql -U ripple -d ripple -c "select id,live_id,content,gift_name from live_messages order by id desc limit 5;"`。
- 礼物端到端脚本:`pwsh server\e2e-gifts.ps1`(注册双用户→开播→礼物目录≥6→观众余额 0→充值 1000→送玫瑰×3→WS 广播礼物弹幕 + 余额 970 + DB 流水→余额不足/送自己/礼物下架/非 living 等错误分支→下播后拒绝;全过输出 `E2E GIFTS PASS`)。DB 流水核对:`docker exec ripple-postgres psql -U ripple -d ripple -c "select * from live_gifts order by id desc limit 5;"`。
  注意:用 PowerShell 7(pwsh)运行;Windows PowerShell 5.1 下 Invoke-WebRequest 对 m3u8 返回字节数组,脚本已兼容,但建议统一 pwsh。
- 私信图片端到端脚本:`pwsh server\e2e-image-msg.ps1`(注册双用户→建会话→生成测试 PNG→上传 `POST /media/upload-image`→媒体代理回源字节一致→REST 发 image 消息→B 拉历史校验 contentType=image→会话列表摘要 `[图片]`→WS 实时推送→错误分支:错误 Content-Type 400/未带 token 401/声明与实际字节不符拒绝;全过输出 `E2E IMAGE-MSG PASS`)。图片存 S3 `images/` 前缀,经 `GET /media/{...}` 代理展示(白名单含 `images/`)。
- 拉黑端到端脚本(阶段 7b/7c):`pwsh server\e2e-blocks.ps1`(注册 A/B/C→B 发视频→对照 A feed 可见→A 建 A-B 会话→A 拉黑 B(幂等)→主页双向 isBlocked + 方向字段 blockedByMe/blockedMe→双向列表 me/blocks 与 me/blocked-me→feed/搜索/他人作品/详情全过滤、C 不受影响→私信双向 403→解除后全部恢复且方向字段/列表清空;全过输出 `E2E BLOCKS PASS`)。需 ffmpeg 生成测试视频(脚本自动检测并生成 `test-clip.mp4`)。
- 账号封禁端到端脚本(阶段 7d):`pwsh server\e2e-admin.ps1`(注册 A/B→管理端点无 key/错 key 403→管理员封禁 B→B 存量 token 403 + 登录 403 + 刷新 401→封禁不存在用户 404→解封后恢复登录 status=active;全过输出 `E2E ADMIN PASS`)。管理密钥取 `ADMIN_API_KEY` 环境变量,未设时用开发默认值 `ripple-admin-dev-key`(生产必须覆盖)。
- 数据导出端到端脚本(阶段 7e):`pwsh server\e2e-export.ps1`(注册 A/B→A 关注 B + 注册推送设备→未认证导出 401→A 导出断言 profile/counts/following 含 B/devices/全章节齐全→B 导出独立且 followers≥1;全过输出 `E2E EXPORT PASS`)。
- 青少年模式端到端脚本(阶段 7f):`pwsh server\e2e-teen.ps1`(注册 A/B→B 开播+充值对照→错 PIN 开启 400→A 开启(PIN 1234)→开播 403→送礼 400→发私信 403→错 PIN 关闭 400→正确 PIN 关闭→开播/送礼/私信全部恢复;全过输出 `E2E TEEN PASS`)。PIN 只存 SHA-256 哈希,明文不落库。
- 多码率转码端到端脚本(阶段 8c):`pwsh server\e2e-multibitrate.ps1`(生成 1280x720 测试片段→上传→轮询转码→断言资产含 720p+480p 两档且无 1080p(不放大小源)→ffprobe 校验两档分辨率;全过输出 `E2E MULTIBITRATE PASS`)。Worker 按源高度规划 1080p/720p/480p 档,极小源出同高单档(如 360p 源 → 单档 360p)。
- 直播回放端到端脚本(阶段 8d):`pwsh server\e2e-replay.ps1`(注册→开播→ffmpeg 推流 8s(`-stream_loop 1` 循环 test-clip.mp4)→停推+下播→轮询 `GET /live/{id}` 等 `replayUrl` 回写(30×2s)→下载回放 ffprobe 校验时长≥3s;全过输出 `E2E REPLAY PASS`)。服务端 `ReplayRecorder` 开播即后台录制:以 SRS 流列表判活(避免连上空流)→ffmpeg 录 FLV(**输出重定向到文件**,走未消费管道会因日志写满阻塞致 0 字节)→看门狗检流断开→无损转封装 MP4(+faststart)→上传 S3 `replays/{liveId}.mp4`→写回 `lives.replay_url`;文件 <100KB 视为空直播不上传。客户端直播间下播后轮询等回放,生成即自动播放。
- FCM 推送端到端脚本(阶段 8b):`pwsh server\e2e-fcm.ps1`(注册 A/B→B 注册 android+web 设备→A 关注 B 触发通知→断言 mock 收到 JWT 令牌交换与 `messages:send`(仅 android 令牌,web 不发)→B 通知落库;全过输出 `E2E FCM PASS`)。
  前置:先起 `pwsh server\mock-fcm.ps1`(HttpListener 127.0.0.1:19099,请求记 `.tmp\fcm-mock.log`),
  生成临时服务账号 JSON(RSA 2048 + `ExportPkcs8PrivateKeyPem` 写 `.tmp\fcm-sa.json`),
  服务端带环境变量启动:`FCM_PROJECT_ID=e2e-test`、`FCM_CREDENTIALS=<json路径>`、
  `FCM_TOKEN_URI=http://127.0.0.1:19099/token`、`FCM_API_BASE=http://127.0.0.1:19099`。
  注意:服务端会缓存 access_token(至 exp-60s),mock 重启清空日志后须重启服务端才能再产生 /token 记录;
  HttpListener 经 http.sys 监听,按端口杀进程得到的是 System(pid 4),要按命令行匹配 pwsh 进程。
- 首个 HLS 分片约在推流后 10s 内生成;Web 直播间播放用 `.flv` 地址(低延迟),移动端用 `.m3u8`。

## 冒烟测试
```powershell
pwsh scripts/smoke-test.ps1 -Base http://localhost:18080   # 24 项:认证/Feed/互动/评论/刷新轮换
```
- 注意:本机 8080 已被其他服务占用时,用 `$env:PORT='18080'` 启动服务端;客户端相应地
  `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:18080`(Android 模拟器)或 `http://localhost:18080`(桌面/Web)。

## 监控与指标(阶段 9)
- 健康检查:`GET /health` → `{code:0}`(存活/就绪探针,无鉴权)。
- 运维指标:`GET /api/v1/admin/metrics`,需请求头 `X-Admin-Key: <ADMIN_API_KEY>`。返回用户/视频/上传/互动/社交/直播/变现/审核分组计数 + `dependencies`(database/srs 健康布尔),供监控面板与告警轮询。
```powershell
Invoke-RestMethod -Uri 'http://localhost:18080/api/v1/admin/metrics' -Headers @{'X-Admin-Key'='ripple-admin-dev-key'}
```
- 告警建议:`dependencies.database=false` 或 `dependencies.srs=false` 持续、`uploads.failed` 增长、`moderation.reportsPending` 积压即应告警;DB 异常时指标组降级为 0 但不抛错,SRS 探测 2s 超时不影响其余指标。
- 生产必须覆盖 `ADMIN_API_KEY`(默认值为开发密钥),并在网络层限制 `/admin/*` 访问。
- 客户端体验指标(APM):`core/apm/apm.dart` 采集「冷启动→首帧」与逐视频首帧时延,`[APM]` 前缀输出到控制台(Web 即浏览器 console);样本批量上报 `POST /api/v1/metrics/client`(需登录,满 10 条或每 30s 冲刷),服务端聚合后经 `/admin/metrics` 的 `clientPerformance` 组给出 p50/p95/p99/min/max/avg。指标定义、采集细节与真机 profiling 路线见 `docs/06-apm.md`;E2E:`server/e2e-apm-report.ps1`。

## 压测与容量(阶段 9)
- 压测工具:`server/tools/FeedLoadTest.java`(Java 11+ 单文件、无第三方依赖)。自注册测试账号并登录取 token,以 N 个并发线程持续请求 `GET /api/v1/feed/for-you?limit=10`,汇总吞吐量(req/s)与延迟分位数(p50/p90/p95/p99)。
```powershell
java server/tools/FeedLoadTest.java http://127.0.0.1:18080 <durationSec> <concurrency>
# 例: java server/tools/FeedLoadTest.java http://127.0.0.1:18080 15 30
```
- 开发环境基线(单实例 + 本地 Postgres/SeaweedFS,每轮 15s):

| 并发 | 吞吐(req/s) | p50 | p95 | p99 | 错误 |
|---|---|---|---|---|---|
| 30 | ~217 | 153ms | 240ms | 390ms | 0 |
| 60 | ~240 | 246ms | 271ms | 324ms | 0 |

- 结论:feed 瓶颈在数据库(Hikari 连接池 + 推荐查询)。吞吐在 ~240 req/s 附近趋于饱和,继续加压只抬升延迟(优雅降级,无错误)。
- 容量建议:feed 无状态,可水平扩实例;共享瓶颈是 Postgres——调大连接池 / 只读副本 / 对 feed 结果加 Redis 缓存。上线前以生产规格硬件复测,并按 p95 设 SLO 告警(可结合 `/admin/metrics` 与依赖健康)。

## 常见故障
| 症状 | 排查 |
|---|---|
| 服务端起不来,数据库连接失败 | `docker compose ps` 确认 postgres healthy;核对 `DATABASE_URL` 等环境变量(见 AppConfig.kt) |
| 客户端 401 循环刷新 | 检查 refresh 轮换是否原子;看服务端 auth 日志 |
| 视频一直 processing | 查转码 Worker 日志与 Redis Stream 积压 `XRANGE transcode - +` |
| Feed 空白 | 确认已有 published 视频;查 feed 路由日志与 Redis 连接 |
| 直播间一直"等待推流" | `docker logs ripple-srs` 确认推流到达;核对 streamKey;`curl :1985/api/v1/streams/` 应能看到流 |
| Web 直播间黑屏/无画面 | 确认 mpegts.min.js 已加载(devtools Network);SRS 8088 可达;浏览器自动播放策略要求静音起播,点"开启声音" |

## 部署(生产,概要)
> 完整拓扑 / 多区域演进 / 容量规划 / SLO 见 `docs/04-deployment.md`。
1. 构建镜像:`docker build -t ripple/server:$(git rev-parse --short HEAD) server/`
2. 运行迁移:启动时 Flyway 自动执行(需评审记录)
3. 滚动更新:逐副本替换,健康检查通过才计入
4. 回滚:切回上一镜像标签;迁移保持兼容故无需回滚
