// 导出文件保存辅助(阶段 7e):按平台条件导入。
// Web:浏览器直接下载 JSON;其他平台:保存到应用文档目录并返回路径。
export 'export_helper_io.dart'
    if (dart.library.js_interop) 'export_helper_web.dart';