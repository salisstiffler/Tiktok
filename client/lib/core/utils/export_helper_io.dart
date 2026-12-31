import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 非 Web 平台:把导出 JSON 保存到应用文档目录,返回保存路径。
Future<String?> saveExportFile(String filename, String content) async {
  final dir = await getApplicationDocumentsDirectory();
  final file = File('${dir.path}/$filename');
  await file.writeAsString(content);
  return file.path;
}