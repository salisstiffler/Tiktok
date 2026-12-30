/// 分段拍摄产物(阶段 8):一段录制/一个选中文件对应一个 [SegmentRecording]。
///
/// 客户端把若干段按顺序上传为独立上传会话,服务端 complete-segment 端点
/// 用 FFmpeg concat 按序拼接为一条视频。
class SegmentRecording {
  const SegmentRecording({
    required this.bytes,
    required this.durationMs,
    this.sourceName,
  });

  /// 段字节(上传会话的原始内容)。
  final List<int> bytes;

  /// 段时长(毫秒);录制模式由秒表统计,文件模式为 0(服务端转码时以 ffprobe 实测)。
  final int durationMs;

  /// 来源文件名(文件选择模式);录制模式为 null。
  final String? sourceName;

  int get sizeBytes => bytes.length;

  String get sizeLabel {
    final mb = sizeBytes / (1024 * 1024);
    return mb >= 1 ? '${mb.toStringAsFixed(1)}MB' : '${(sizeBytes / 1024).toStringAsFixed(0)}KB';
  }

  String get durationLabel =>
      durationMs > 0 ? '${(durationMs / 1000).toStringAsFixed(1)}s' : '--';
}