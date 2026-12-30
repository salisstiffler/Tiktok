/// 草稿箱共享类型(阶段 8b)。
///
/// 移动端:草稿段文件持久化到应用文档目录 drafts/{id}/,元数据存 meta.json;
/// Web 端:浏览器无文件系统,草稿仅存内存(刷新丢失),UI 会提示。
library;

/// 草稿中一个视频段的元数据(字节本体在文件/内存里,不进 JSON)。
class DraftSegmentMeta {
  const DraftSegmentMeta({
    required this.fileName,
    required this.durationMs,
    required this.sizeBytes,
    this.sourceName,
  });

  final String fileName;
  final int durationMs;
  final int sizeBytes;
  final String? sourceName;
}

/// 一条草稿(未发布的分段集合 + 描述)。
class DraftMeta {
  const DraftMeta({
    required this.id,
    required this.description,
    required this.createdAt,
    required this.segments,
  });

  final String id;
  final String description;
  final int createdAt;
  final List<DraftSegmentMeta> segments;

  int get segmentCount => segments.length;

  int get totalBytes => segments.fold(0, (s, e) => s + e.sizeBytes);

  int get totalDurationMs =>
      segments.fold(0, (s, e) => s + e.durationMs);

  String get sizeLabel {
    const kb = 1024;
    final b = totalBytes;
    if (b >= 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(1)}MB';
    return '${(b / kb).toStringAsFixed(0)}KB';
  }
}