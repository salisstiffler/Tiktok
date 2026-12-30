import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

/// 移动端真实相机会话(阶段 8 分段拍)。
///
/// 默认后置摄像头,高分辨率 + 音频;录制产物为临时 MP4 文件,
/// [stopRecording] 读为字节交由上传管线(服务端 FFmpeg 拼接转码)。
class CameraSession {
  CameraSession._(this._controller);

  final CameraController _controller;

  /// 尝试打开相机;无摄像头/用户拒绝权限/初始化失败均返回 null(拍摄页自动降级)。
  static Future<CameraSession?> tryCreate() async {
    List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } catch (_) {
      return null;
    }
    if (cameras.isEmpty) return null;
    final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back);
    final controller = CameraController(
      back.isEmpty ? cameras.first : back.first,
      ResolutionPreset.high,
      enableAudio: true,
    );
    try {
      await controller.initialize();
    } catch (_) {
      // 常见原因:用户未授予相机权限、设备占用。降级为文件选择。
      return null;
    }
    return CameraSession._(controller);
  }

  bool get isReady => _controller.value.isInitialized;

  bool get isRecording => _controller.value.isRecordingVideo;

  Widget buildPreview(BuildContext context) => CameraPreview(_controller);

  /// 开始录制;失败返回 false(权限/占用等)。
  Future<bool> startRecording() async {
    if (!isReady || isRecording) return false;
    try {
      await _controller.startVideoRecording();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 停止录制并读回字节;失败/未录制返回 null。
  Future<List<int>?> stopRecording() async {
    if (!isRecording) return null;
    try {
      final XFile recording = await _controller.stopVideoRecording();
      final bytes = await recording.readAsBytes();
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> dispose() async {
    try {
      if (isRecording) await _controller.stopVideoRecording();
    } catch (_) {}
    await _controller.dispose();
  }
}