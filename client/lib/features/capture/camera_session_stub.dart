import 'package:flutter/material.dart';

/// Web 端相机桩实现(阶段 8 分段拍)。
///
/// camera 插件在 Web 上仍属实验性支持(录制依赖浏览器 MediaRecorder,
/// 产物编码/权限差异大),为稳定性起见 Web 端不启用内置相机,
/// 拍摄页降级为"选择文件分段"流程([CameraSession.tryCreate] 恒返回 null)。
class CameraSession {
  CameraSession._();

  /// Web 端不可用:返回 null,由拍摄页走文件选择降级。
  static Future<CameraSession?> tryCreate() async => null;

  bool get isReady => false;

  bool get isRecording => false;

  Widget buildPreview(BuildContext context) => const SizedBox.shrink();

  Future<bool> startRecording() async => false;

  Future<List<int>?> stopRecording() async => null;

  Future<void> dispose() async {}
}