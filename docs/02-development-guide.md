# Ripple 开发指南

版本: 1.0 · 读者: 全体开发者与 AI 助手

---

## 1. 环境要求

| 工具 | 版本 | 用途 |
|---|---|---|
| Flutter | 3.47+ (stable) | 客户端 |
| JDK | 17+ | 服务端(Ktor 3 需 JDK 17) |
| Docker Desktop | 最新 | 本地 PostgreSQL/Redis/SeaweedFS(S3) |
| Git | 最新 | 版本控制 |
| Gradle | 通过 Wrapper(无需全局安装) | 服务端构建 |

## 2. 仓库与分支

- `main`:可发布;`develop`:集成;`feature/<模块>-<简述>`:功能分支;`hotfix/*`:紧急修复。
- 提交信息: Conventional Commits(`feat(feed): 预加载下一页元数据`)。
- PR 必须:通过 lint + 测试 + 至少 1 人评审。

## 3. 本地启动

```bash
# 1) 基础设施
docker compose up -d

# 2) 服务端(首次会下载依赖)
cd server
..\gradlew.bat run          # Windows;Mac/Linux: ../gradlew run
# 验证: curl http://localhost:8080/health

# 3) 客户端
cd client
flutter pub get
flutter run                 # 连接 dev 环境;生产构建用 --flavor prod
```

## 4. 编码规范

### 4.1 Kotlin(服务端)

- 包结构遵循 `routes → services → repositories` 单向依赖,禁止反向引用。
- Route 层只做:参数校验 → 调 Service → 映射响应。业务逻辑一律在 Service。
- 所有 IO 使用挂起函数;事务边界在 Repository(`transaction { }`)。
- 错误处理:领域异常(`NotFoundException` 等)由全局 `StatusPages` 统一映射为响应包裹。
- 禁止:在 Service 里拼接 SQL 字符串以外的裸 JDBC;在路由里直接访问 Repository。

### 4.2 Dart(客户端)

- 遵循 `flutter analyze` 零告警;`analysis_options.yaml` 启用严格规则。
- Widget 超过 ~150 行必须拆分;业务逻辑放 Repository/Controller,不放 Widget。
- 状态管理统一 Riverpod,禁止在 Widget 内直接调用 Dio。
- 命名:`feature/` 下按 `页面_动作` 或 `组件名` 分文件;provider 命名 `xxxProvider`。

### 4.3 通用

- 时区:服务端统一 UTC 存储,展示层按用户时区转换。
- 金额/计数:int64;时间:int64 毫秒时间戳(API)/ timestamptz(DB)。
- 任何新表必须走 Flyway 迁移(`V{n}__desc.sql`),禁止手工改结构。

## 5. API 契约

- 统一响应:`{ "code": 0, "message": "ok", "data": ... }`。
- 端点前缀 `/api/v1`;破坏性变更必须升版本(`/api/v2`),旧版本保留 ≥ 2 个发布周期。
- 契约先行:接口定义先更新 `docs/ai-knowledge-base/api-spec.md`,再写实现。

## 6. 测试策略

| 层 | 工具 | 覆盖要求 |
|---|---|---|
| 服务端单元 | Kotlin test + MockK | Service 层核心逻辑 ≥ 70% |
| 服务端集成 | Ktor `testApplication` + Testcontainers(PG/Redis) | 全部路由 happy path + 关键错误路径 |
| 客户端单元 | flutter_test | Repository/工具函数 |
| 客户端 Widget | flutter_test | 核心组件(Feed 项、发布器) |
| E2E | Patrol / Maestro(后期) | 登录→浏览→发布 主流程 |

## 7. 安全红线

- 密钥、数据库口令一律走环境变量或密钥管理,严禁入库入仓(`.gitignore` 已覆盖 `.env`)。
- 用户输入必须校验(长度/类型/注入);S3 预签名 URL 有效期 ≤ 15 分钟。
- 日志禁止输出:密码、token、手机号全文、身份证。

## 8. 发布

- 服务端:CI 构建镜像 → staging 验证(迁移演练)→ prod 滚动发布;迁移必须向后兼容(先加列后删列)。
- 客户端:强制更新通道(低于最低支持版本弹窗阻断)+ 灰度发布(5% → 20% → 100%)。
- 回滚:服务端镜像回滚 + Flyway 不自动回滚(迁移保持兼容);客户端下架/灰度回退。
