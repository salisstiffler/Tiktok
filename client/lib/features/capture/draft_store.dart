/// 草稿箱存储(阶段 8b):移动端持久化实现。
///
/// 目录结构:文档目录/drafts/{id}/meta.json + seg_0.mp4 ...
/// 通过条件导出选择平台实现(见 draft_store.dart)。
library;

export 'draft_store_web.dart' if (dart.library.io) 'draft_store_mobile.dart';