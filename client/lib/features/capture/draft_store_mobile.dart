import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'draft_types.dart';
import 'segment_recording.dart';

/// 移动端草稿箱:段文件写入应用文档目录,元数据存 meta.json(阶段 8b)。
class DraftStore {
  static const _rootName = 'drafts';

  /// Web 端为 false(内存草稿,刷新丢失);移动端持久化。
  bool get persistent => true;

  Future<Directory> _root() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/$_rootName');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 全部草稿(按创建时间倒序;跳过损坏条目)。
  Future<List<DraftMeta>> list() async {
    final root = await _root();
    final metas = <DraftMeta>[];
    await for (final entity in root.list()) {
      if (entity is! Directory) continue;
      try {
        final metaFile = File('${entity.path}/meta.json');
        if (!metaFile.existsSync()) continue;
        final json = jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
        final segments = (json['segments'] as List)
            .map((e) => DraftSegmentMeta(
                  fileName: e['file'] as String,
                  durationMs: (e['durationMs'] as num).toInt(),
                  sizeBytes: (e['sizeBytes'] as num).toInt(),
                  sourceName: e['sourceName'] as String?,
                ))
            .toList();
        metas.add(DraftMeta(
          id: json['id'] as String,
          description: (json['description'] as String?) ?? '',
          createdAt: (json['createdAt'] as num).toInt(),
          segments: segments,
        ));
      } catch (_) {
        // 损坏草稿跳过,不影响其余条目。
      }
    }
    metas.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return metas;
  }

  /// 保存草稿:段字节写文件 + meta.json;返回草稿元数据。
  Future<DraftMeta> save({
    required String description,
    required List<SegmentRecording> segments,
  }) async {
    final root = await _root();
    final id = '${DateTime.now().millisecondsSinceEpoch}'
        '${Random().nextInt(900) + 100}';
    final dir = Directory('${root.path}/$id');
    await dir.create(recursive: true);

    final segMetas = <DraftSegmentMeta>[];
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final ext = seg.sourceName != null && seg.sourceName!.contains('.')
          ? seg.sourceName!.split('.').last
          : 'mp4';
      final file = File('${dir.path}/seg_$i.$ext');
      await file.writeAsBytes(seg.bytes, flush: true);
      segMetas.add(DraftSegmentMeta(
        fileName: file.uri.pathSegments.last,
        durationMs: seg.durationMs,
        sizeBytes: seg.sizeBytes,
        sourceName: seg.sourceName,
      ));
    }

    final meta = DraftMeta(
      id: id,
      description: description,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      segments: segMetas,
    );
    await File('${dir.path}/meta.json').writeAsString(
      jsonEncode({
        'id': meta.id,
        'description': meta.description,
        'createdAt': meta.createdAt,
        'segments': [
          for (final s in segMetas)
            {
              'file': s.fileName,
              'durationMs': s.durationMs,
              'sizeBytes': s.sizeBytes,
              'sourceName': s.sourceName,
            },
        ],
      }),
    );
    return meta;
  }

  /// 恢复草稿:返回描述与段字节;草稿缺失返回 null。
  Future<({String description, List<SegmentRecording> segments})?> load(String id) async {
    final root = await _root();
    final dir = Directory('${root.path}/$id');
    if (!dir.existsSync()) return null;
    final meta = await list();
    final draft = meta.where((d) => d.id == id).firstOrNull;
    if (draft == null) return null;

    final segments = <SegmentRecording>[];
    for (final s in draft.segments) {
      final file = File('${dir.path}/${s.fileName}');
      if (!file.existsSync()) return null; // 段文件丢失视为草稿损坏
      segments.add(SegmentRecording(
        bytes: await file.readAsBytes(),
        durationMs: s.durationMs,
        sourceName: s.sourceName,
      ));
    }
    return (description: draft.description, segments: segments);
  }

  /// 删除草稿(整目录)。
  Future<void> delete(String id) async {
    final root = await _root();
    final dir = Directory('${root.path}/$id');
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }
}