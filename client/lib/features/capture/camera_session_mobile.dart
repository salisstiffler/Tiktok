import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

/// 相机创建失败原因(拍摄页据此给出不同引导文案)。
enum CameraFailure { noCamera, permissionDenied, initFailed }

/// 移动端真实相机会话(阶段 8 分段拍;8b 权限引导+前后摄像头切换)。
///
/// 默认后置摄像头,高分辨率;麦克风未授权时降级为无声录制
/// (避免 enableAudio 导致 initialize 直接失败)。录制产物为临时
/// MP4 文件,[stopRecording] 读为字节交由上传管线(服务端 FFmpeg 拼接转码)。
class CameraSession {
  CameraSession._(this._controller, this._cameras, this._enableAudio);

  CameraController _controller;
  final List<CameraDescription> _cameras;
  final bool _enableAudio;
  int _lensIndex = 0;

  /// 尝试打开相机。返回 (会话, 失败原因);成功时原因为 null。
  static Future<(CameraSession?, CameraFailure?)> tryCreate() async {
    List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } catch (_) {
      return (null, CameraFailure.noCamera);
    }
    if (cameras.isEmpty) return (null, CameraFailure.noCamera);

    // 权限引导:相机必须授予;麦克风拒绝则降级无声录制。
    final cameraStatus = await Permission.camera.request();
    if (!cameraStatus.isGranted) return (null, CameraFailure.permissionDenied);
    PermissionStatus micStatus;
    try {
      micStatus = await Permission.microphone.request();
    } catch (_) {
      micStatus = PermissionStatus.denied;
    }
    final enableAudio = micStatus.isGranted;

    final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back);
    final preferred = back.isEmpty ? cameras.first : back.first;
    final controller = CameraController(
      preferred,
      ResolutionPreset.high,
      enableAudio: enableAudio,
    );
    try {
      await controller.initialize();
    } catch (_) {
      // 常见原因:设备占用、驱动异常。降级为文件选择。
      return (null, CameraFailure.initFailed);
    }
    final session = CameraSession._(controller, cameras, enableAudio);
    session._lensIndex = cameras.indexOf(preferred);
    return (session, null);
  }

  bool get isReady => _controller.value.isInitialized;

  bool get isRecording => _controller.value.isRecordingVideo;

  /// 是否支持前后摄像头切换(多于一个镜头)。
  bool get canSwitchCamera => _cameras.length > 1;

  /// 切换前后摄像头:camera 0.12 无 switchCamera,先初始化新镜头再释放旧的。
  /// 成功后调用方需 setState 重建预览;失败保留原镜头并返回 false。
  Future<bool> switchCamera() async {
    if (!isReady || _cameras.length < 2) return false;
    final nextIndex = (_lensIndex + 1) % _cameras.length;
    if (nextIndex == _lensIndex) return false;
    final fresh = CameraController(
      _cameras[nextIndex],
      ResolutionPreset.high,
      enableAudio: _enableAudio,
    );
    try {
      await fresh.initialize();
    } catch (_) {
      return false; // 新镜头初始化失败:保留当前镜头
    }
    try {
      await _controller.dispose();
    } catch (_) {}
    _controller = fresh;
    _lensIndex = nextIndex;
    return true;
  }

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