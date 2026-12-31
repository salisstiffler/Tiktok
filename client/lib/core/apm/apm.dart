import 'package:flutter/foundation.dart';

/// APM(应用性能监控)埋点(阶段 8 · 量化指标 L166)。
///
/// 采集冷启动与视频首帧时延等关键体验指标,经 [debugPrint] 输出到控制台
/// (Web 端即浏览器 console,便于 E2E 验证;生产可在此接入 APM 后端上报)。
///
/// 说明:首帧时延以 `VideoPlayerController.initialize() + play()` 完成为近似
/// (含网络拉流 + 解码就绪);精确首帧渲染与滑动帧率(FPS)需真机 profiling,
/// 见 docs/06-apm.md。
class Apm {
  Apm._();

  static DateTime? _appStart;
  static bool _firstFrameRecorded = false;
  static int _firstFrameCount = 0;
  static int _firstFrameTotalMs = 0;

  /// 应用启动时调用(main),作为冷启动计时基线。
  static void init() => _appStart = DateTime.now();

  /// 记录一个视频的首帧时延;首个就绪的视频同时记为「冷启动→首帧」。
  static void markFirstFrame(String videoId, int latencyMs) {
    _firstFrameCount++;
    _firstFrameTotalMs += latencyMs;
    final start = _appStart;
    if (start != null && !_firstFrameRecorded) {
      _firstFrameRecorded = true;
      final coldMs = DateTime.now().difference(start).inMilliseconds;
      debugPrint('[APM] cold_start_to_first_frame=${coldMs}ms');
    }
    debugPrint('[APM] first_frame video=$videoId ${latencyMs}ms');
  }

  /// 汇总(可在退出/低内存时输出):首帧样本数与平均时延。
  static void summary() {
    if (_firstFrameCount == 0) return;
    final avg = (_firstFrameTotalMs / _firstFrameCount).round();
    debugPrint('[APM] first_frame_summary count=$_firstFrameCount avg=${avg}ms');
  }
}