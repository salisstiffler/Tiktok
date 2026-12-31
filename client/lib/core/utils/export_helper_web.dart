import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web 平台:用 Blob + 下载链接触发浏览器下载;返回 null(浏览器自行处理)。
Future<String?> saveExportFile(String filename, String content) async {
  final blob = web.Blob(
    [content.toJS].toJS,
    web.BlobPropertyBag(type: 'application/json'),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = filename;
  anchor.click();
  web.URL.revokeObjectURL(url);
  return null;
}