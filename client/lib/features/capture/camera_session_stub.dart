import 'package:flutter/material.dart';

/// 相机创建失败原因(与移动端实现保持同一枚举,供拍摄页统一处理)。
enum CameraFailure { noCamera, permissionDenied, initFailed }

/// Web 端相机桩实现(阶段 8 分段拍)。
///
/// camera 插件在 Web 上仍属实验性支持(录制依赖浏览器 MediaRecorder,
/// 产物编码/权限差异大),为稳定性起见 Web 端不启用内置相机,
/// 拍摄页降级为"选择文件分段"流程。
class CameraSession {
  CameraSession._();

  /// Web 端不可用:返回 (null, null),由拍摄页走文件选择降级(无特殊引导)。
  static Future<(CameraSession?, CameraFailure?)> tryCreate() async => (null, null);

  bool get isReady => false;

  bool get isRecording => false;

  bool get canSwitchCamera => false;

  Future<bool> switchCamera() async => false;

  Widget buildPreview(BuildContext context) => const SizedBox.shrink();

  Future<bool> startRecording() async => false;

  Future<List<int>?> stopRecording() async => null;

  Future<void> dispose() async {}
}