import 'dart:math';

import 'draft_types.dart';
import 'segment_recording.dart';

/// Web 端草稿箱:浏览器无文件系统且 localStorage 有 ~5MB 限制,
/// 视频段字节不宜入库,故草稿仅存内存——同一会话内可保存/恢复,
/// 刷新后丢失(UI 会提示"草稿不持久")。
class DraftStore {
  static final _memory = <String, ({String description, List<SegmentRecording> segments})>{};

  bool get persistent => false;

  Future<List<DraftMeta>> list() async {
    return _memory.entries
        .map((e) {
          return DraftMeta(
            id: e.key,
            description: e.value.description,
            createdAt: int.parse(e.key.substring(0, 13)), // id 以毫秒时间戳开头
            segments: [
              for (final r in e.value.segments)
                DraftSegmentMeta(
                  fileName: '',
                  durationMs: r.durationMs,
                  sizeBytes: r.sizeBytes,
                  sourceName: r.sourceName,
                ),
            ],
          );
        })
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<DraftMeta> save({
    required String description,
    required List<SegmentRecording> segments,
  }) async {
    final id = '${DateTime.now().millisecondsSinceEpoch}'
        '${Random().nextInt(900) + 100}';
    _memory[id] = (
      description: description,
      segments: [
        for (final s in segments)
          SegmentRecording(bytes: s.bytes, durationMs: s.durationMs, sourceName: s.sourceName),
      ],
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    return DraftMeta(
      id: id,
      description: description,
      createdAt: now,
      segments: [
        for (final r in segments)
          DraftSegmentMeta(
            fileName: '',
            durationMs: r.durationMs,
            sizeBytes: r.sizeBytes,
            sourceName: r.sourceName,
          ),
      ],
    );
  }

  Future<({String description, List<SegmentRecording> segments})?> load(String id) async {
    final entry = _memory[id];
    if (entry == null) return null;
    return (
      description: entry.description,
      segments: [
        for (final s in entry.segments)
          SegmentRecording(bytes: s.bytes, durationMs: s.durationMs, sourceName: s.sourceName),
      ],
    );
  }

  Future<void> delete(String id) async {
    _memory.remove(id);
  }
}