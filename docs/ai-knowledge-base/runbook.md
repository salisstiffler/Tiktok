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
flutter build web --release --dart-define=API_BASE_URL=http://localhost:18080
dart tool_serve.dart build/web 5173    # 静态服务 http://localhost:5173
```
- 重新构建后浏览器**必须整页刷新**(仅改 hash 不会重新加载 JS;可用 `?r=<随机数>` 前缀强制重载)。
- WebSocket 联调:任意 WS 客户端连 `ws://localhost:18080/api/v1/ws/chat?token=***` 发 `{"type":"ping"}` 应回 `{"type":"pong"}`(帧协议见 api-spec.md)。

## 对象存储(开发:SeaweedFS)
- MinIO 官方镜像已从 Docker Hub 下架,开发栈改用 SeaweedFS(S3 API 兼容,`AppConfig` 的 `S3_*` 配置不变)。
- S3 API:`http://localhost:9000`(SeaweedFS 开发模式不校验凭据);filer Web UI:`http://localhost:8888`。
- 桶:`ripple-dev`(source/asset/cover/avatar),上传管线(阶段 2)首次使用时由服务端创建。
- 生产环境可换回 MinIO 或云 S3(改 `S3_ENDPOINT`/凭据即可)。

## 冒烟测试
```powershell
pwsh scripts/smoke-test.ps1 -Base http://localhost:18080   # 24 项:认证/Feed/互动/评论/刷新轮换
```
- 注意:本机 8080 已被其他服务占用时,用 `$env:PORT='18080'` 启动服务端;客户端相应地
  `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:18080`(Android 模拟器)或 `http://localhost:18080`(桌面/Web)。

## 常见故障
| 症状 | 排查 |
|---|---|
| 服务端起不来,数据库连接失败 | `docker compose ps` 确认 postgres healthy;核对 `DATABASE_URL` 等环境变量(见 AppConfig.kt) |
| 客户端 401 循环刷新 | 检查 refresh 轮换是否原子;看服务端 auth 日志 |
| 视频一直 processing | 查转码 Worker 日志与 Redis Stream 积压 `XRANGE transcode - +` |
| Feed 空白 | 确认已有 published 视频;查 feed 路由日志与 Redis 连接 |

## 部署(生产,概要)
1. 构建镜像:`docker build -t ripple/server:$(git rev-parse --short HEAD) server/`
2. 运行迁移:启动时 Flyway 自动执行(需评审记录)
3. 滚动更新:逐副本替换,健康检查通过才计入
4. 回滚:切回上一镜像标签;迁移保持兼容故无需回滚
