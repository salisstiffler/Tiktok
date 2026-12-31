# Ripple 性能指标与 APM 埋点

> 阶段 8 · 量化指标(L166)。本文给出关键体验指标的定义、当前客户端埋点、采集方法与后续真机 profiling 路线。

## 1. 指标定义
| 指标 | 定义 | 目标(参考) |
|---|---|---|
| 冷启动→首帧 | 应用启动 → 推荐流首个视频可播 | < 2.5s(中端机) |
| 首帧时延 | 单个视频 `initialize()+play()` 完成(拉流 + 解码就绪) | P95 < 800ms |
| 滑动帧率 | feed 滑动期间的渲染 FPS | 稳定 ≥ 55fps |
| 卡顿率 | 播放缓冲(卡顿)次数 / 播放时长 | 越低越好 |

> 首帧时延以 `VideoPlayerController.initialize() + play()` 完成为近似;精确「首帧渲染」需平台层事件(Web 可监听 HTMLVideoElement `playing`/`requestVideoFrameCallback`,移动端需原生插件)。

## 2. 当前埋点(已落地)
客户端 `client/lib/core/apm/apm.dart`(`Apm`):
- `Apm.init()`:在 `main()` 最先调用,作为冷启动计时基线;同时启动 30s 定时冲刷。
- `Apm.markFirstFrame(videoId, ms)`:`_VideoCard._initPlayer` 在 `play()` 完成后调用,记录该视频首帧时延;**首个**就绪视频同时记「冷启动→首帧」。
- **批量上报(已闭环)**:样本进缓冲,满 10 条或每 30s 冲刷一次,经 `Apm.reporter`(`main.dart` 注入,复用 `ApiClient.dio` 自动带鉴权)POST `/api/v1/metrics/client`;未登录跳过,失败静默(埋点不影响主流程)。
- **卡顿(`stall`)**:`_VideoCardState` 监听 `VideoPlayerController` 值变化,`isBuffering` false→true 记起点、true→false 算区间时长,>0 即 `Apm.markStall(videoId, ms)` 上报。
- **启动完成(`app_launch`)**:`main()` 在 `runApp` 后注册首个帧回调,记录「`Apm.init()`→首帧 UI 完成」时延(与 `cold_start`「启动→首条视频可播」互补)。
- `Apm.summary()`:首帧与卡顿的样本数/平均时延汇总。
- 输出经 `debugPrint` → Web 端即浏览器 console(`[APM]` 前缀),便于 E2E 验证;移动端/桌面同样输出到日志。

日志样例:
```
[APM] cold_start_to_first_frame=1830ms
[APM] first_frame video=42 612ms
[APM] first_frame video=43 233ms
[APM] first_frame_summary count=12 avg=410ms
```

## 3. 采集与 P95 计算
- **采样**:每个视频播放就绪即产生一个首帧样本;冷启动每次启动一个样本。
- **P95(已落地)**:客户端样本批量上报 `POST /metrics/client`,服务端 `ClientMetricsCollector` 按指标类型分桶(每类最近 1000 个样本),`GET /admin/metrics` 的 `clientPerformance` 组实时给出 `count/p50/p95/p99/min/max/avg`(ms)。
- **校验**:类型白名单(`first_frame`/`cold_start`/`stall`/`app_launch`)、值 0..600000ms,非法单条跳过;空批次/超 50 条 400。
- **弱网影响**:首帧时延受网络与源站影响,应在受控网络(如 Wi-Fi/4G 模拟)下分别采集,避免混合。

## 4. 真机 profiling(后续)
- **滑动帧率 / 卡顿**:需真机 `flutter drive` + DevTools Timeline,或平台层 FPS 插件;Web 端可用 `chrome://tracing` 辅助。
- **精确首帧渲染**:Web 监听视频元素首帧事件;移动端接原生 player 回调。
- **冷启动分解**:引擎初始化 / 首屏路由 / 首帧渲染分段计时,定位瓶颈。

## 5. 上报与演进
- **已落地(第一方收集器)**:客户端批量上报 → 服务端内存聚合 → `/admin/metrics` `clientPerformance` 组暴露分位数。E2E:`server/e2e-apm-report.ps1`(16 项断言全过);浏览器全链路实测:10 个首帧样本上报 accepted,聚合 p50=108ms/p95=333ms。
- **限制**:收集器为**单实例内存态**——多实例部署时各实例独立聚合,且进程重启清零。规模化需换共享后端(Redis 有序集合/时序库)或 APM 网关。
- **后续**:接第三方 APM(Firebase Performance、Sentry、自建指标网关)做长期留存、告警与面板。客户端四类指标(`first_frame`/`cold_start`/`stall`/`app_launch`)埋点均已落地;滑动帧率(FPS)仍需真机 profiling。
- 与服务端 `/admin/metrics`(阶段 9)互补:服务端看资源与依赖健康,客户端看真实用户体验。