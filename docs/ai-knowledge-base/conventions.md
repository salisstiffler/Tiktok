# 代码规范(AI 与开发者共同遵守)

## 服务端 (Kotlin / Ktor 3)

### 目录与依赖方向
```
routes → services → repositories → db
```
- `routes/`: 每个领域一个 `XxxRoutes.kt`,函数签名 `fun Route.xxxRoutes()`。只做校验与编排。
- `services/`: 接口 + `Default*Service` 实现;构造注入依赖。
- `repositories/`: Exposed `table` 对象与 DAO 函数;事务在 repository 内。
- `domain/`: data class(DTO)与领域异常;不含逻辑。
- `plugins/`: Ktor 插件安装与配置;`Application.kt` 只组装。

### 风格
- 挂起函数优先;禁止 `runBlocking` 于请求路径。
- 响应统一 `ApiResponse<T>`(code/message/data);错误抛领域异常,由 StatusPages 映射。
- 常量与魔法数字进 `AppConfig` 或 companion object 常量。
- 日志用 `logger.info/warn/error`,带结构化字段;禁止打印敏感信息。

### 测试
- Service 单测:MockK 模拟 repository;命名 `fun \`should xxx when yyy\`()`.
- 路由集成测试:`testApplication` + 内存/容器数据库。

## 客户端 (Flutter / Dart)

### 目录约定
- `features/<name>/`:`<name>_page.dart`、`<name>_controller.dart`(Riverpod)、`widgets/`。
- `data/repositories/`:实现 `domain` 层接口;`data/remote/`:Dio API 客户端。
- `core/`:任何 feature 不得依赖其他 feature,公共能力一律下沉 core。

### 风格
- 严格 `analysis_options.yaml`(lints/recommended + 自定义)。
- Widget 拆小;`build` 方法内不做异步 IO。
- 字符串常量集中(为 i18n 预留);颜色/字号只用 `theme` 令牌。
- 异步:统一 `Future<T>` + Result 风格错误处理,UI 层捕获并显示 SnackBar/Dialog。

### 测试
- Repository 单测(mock Dio);关键 Widget 测试(golden 可选)。

## Git
- Conventional Commits:`feat|fix|refactor|docs|test|chore(scope): 描述`
- 一个 PR 一个主题;超过 ~400 行 diff 要求拆分或说明。
