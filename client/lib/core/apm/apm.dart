import 'dart:async';

import 'package:flutter/foundation.dart';

/// APM(应用性能监控)埋点(阶段 8 · 量化指标 L166)。
///
/// 采集冷启动与视频首帧时延等关键体验指标:
/// - 本地输出:经 [debugPrint] 到控制台(Web 端即浏览器 console,便于 E2E 验证);
/// - 服务端聚合:批量上报 `POST /metrics/client`(经 [reporter] 注入),
///   服务端聚合分位数后经 `GET /admin/metrics` 的 clientPerformance 组暴露。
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
  static int _stallCount = 0;
  static int _stallTotalMs = 0;

  /// 上报回调(由应用启动时注入,通常为 ApiClient POST /metrics/client)。
  /// 未注入时样本只输出本地日志、不进缓冲。
  static Future<void> Function(List<Map<String, Object?>> events)? reporter;

  /// 待上报缓冲;满 [flushThreshold] 条或定时 [flushPeriod] 冲刷一次。
  static final List<Map<String, Object?>> _buffer = [];
  static Timer? _flushTimer;

  static const int _flushThreshold = 10;
  static const Duration _flushPeriod = Duration(seconds: 30);

  /// 应用启动时调用(main),作为冷启动计时基线;同时启动定时冲刷。
  static void init() {
    _appStart = DateTime.now();
    _flushTimer ??= Timer.periodic(_flushPeriod, (_) => _flush());
  }

  /// 记录一个视频的首帧时延;首个就绪的视频同时记为「冷启动→首帧」。
  static void markFirstFrame(String videoId, int latencyMs) {
    _firstFrameCount++;
    _firstFrameTotalMs += latencyMs;
    debugPrint('[APM] first_frame video=$videoId ${latencyMs}ms');
    _enqueue('first_frame', latencyMs, videoId: videoId);

    final start = _appStart;
    if (start != null && !_firstFrameRecorded) {
      _firstFrameRecorded = true;
      final coldMs = DateTime.now().difference(start).inMilliseconds;
      debugPrint('[APM] cold_start_to_first_frame=${coldMs}ms');
      _enqueue('cold_start', coldMs);
    }
  }

  /// 记录一次播放卡顿(isBuffering 区间)的时长;卡顿是首帧之后的体验损失。
  static void markStall(String videoId, int stallMs) {
    _stallCount++;
    _stallTotalMs += stallMs;
    debugPrint('[APM] stall video=$videoId ${stallMs}ms');
    _enqueue('stall', stallMs, videoId: videoId);
  }

  /// 记录「应用启动完成」时延(自 [init] 起);应在 runApp 后首个帧回调调用。
  static void markAppLaunch() {
    final start = _appStart;
    final ms =
        start == null ? 0 : DateTime.now().difference(start).inMilliseconds;
    debugPrint('[APM] app_launch ${ms}ms');
    _enqueue('app_launch', ms);
  }

  /// 汇总(可在退出/低内存时输出):首帧样本数与平均时延、卡顿次数与平均时长。
  static void summary() {
    if (_firstFrameCount > 0) {
      final avg = (_firstFrameTotalMs / _firstFrameCount).round();
      debugPrint('[APM] first_frame_summary count=$_firstFrameCount avg=${avg}ms');
    }
    if (_stallCount > 0) {
      final avg = (_stallTotalMs / _stallCount).round();
      debugPrint('[APM] stall_summary count=$_stallCount avg=${avg}ms');
    }
  }

  static void _enqueue(String type, int valueMs, {String? videoId}) {
    _buffer.add({
      'type': type,
      'value': valueMs,
      if (videoId != null) 'videoId': videoId,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    if (_buffer.length >= _flushThreshold) _flush();
  }

  /// 冲刷缓冲到 reporter(失败静默:埋点不影响主流程)。
  static Future<void> _flush() async {
    if (_buffer.isEmpty) return;
    final batch = List<Map<String, Object>>.from(_buffer);
    _buffer.clear();
    final report = reporter;
    if (report == null) return;
    try {
      await report(batch);
    } catch (_) {
      // 上报失败不重试不抛出(样本为趋势观测,丢弃可接受)
    }
  }
}