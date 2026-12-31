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
- `Apm.init()`:在 `main()` 最先调用,作为冷启动计时基线。
- `Apm.markFirstFrame(videoId, ms)`:`_VideoCard._initPlayer` 在 `play()` 完成后调用,记录该视频首帧时延;**首个**就绪视频同时输出「冷启动→首帧」。
- `Apm.summary()`:首帧样本数与平均时延汇总。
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
- **P95**:收集足够样本(如 ≥ 100)后排序取第 95 百分位;当前控制台逐条输出,便于人工/脚本汇总。生产应将样本上报 APM 后端(见 §5)。
- **弱网影响**:首帧时延受网络与源站影响,应在受控网络(如 Wi-Fi/4G 模拟)下分别采集,避免混合。

## 4. 真机 profiling(后续)
- **滑动帧率 / 卡顿**:需真机 `flutter drive` + DevTools Timeline,或平台层 FPS 插件;Web 端可用 `chrome://tracing` 辅助。
- **精确首帧渲染**:Web 监听视频元素首帧事件;移动端接原生 player 回调。
- **冷启动分解**:引擎初始化 / 首屏路由 / 首帧渲染分段计时,定位瓶颈。

## 5. 生产上报(后续)
- 将 `Apm` 的 `debugPrint` 替换/并行接入 APM 后端(如 Firebase Performance、Sentry、自建指标网关),按指标聚合出 P50/P95/P99 面板与告警。
- 与服务端 `/admin/metrics`(阶段 9)互补:服务端看资源与依赖健康,客户端看真实用户体验。