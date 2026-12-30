// 开发用静态文件服务器(SPA fallback),验证 Flutter Web 构建产物。
import 'dart:io';

String mimeFor(String path) {
  if (path.endsWith('.js')) return 'application/javascript';
  if (path.endsWith('.mjs')) return 'application/javascript';
  if (path.endsWith('.css')) return 'text/css';
  if (path.endsWith('.html')) return 'text/html; charset=utf-8';
  if (path.endsWith('.json')) return 'application/json';
  if (path.endsWith('.wasm')) return 'application/wasm';
  if (path.endsWith('.png')) return 'image/png';
  if (path.endsWith('.jpg') || path.endsWith('.jpeg')) return 'image/jpeg';
  if (path.endsWith('.svg')) return 'image/svg+xml';
  if (path.endsWith('.ttf')) return 'font/ttf';
  if (path.endsWith('.otf')) return 'font/otf';
  if (path.endsWith('.mp4')) return 'video/mp4';
  if (path.endsWith('.ico')) return 'image/x-icon';
  return 'application/octet-stream';
}

Future<void> main(List<String> args) async {
  final root = args.isNotEmpty ? args[0] : 'build/web';
  final port = args.length > 1 ? int.parse(args[1]) : 5173;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  // 开发用静态服务脚本,print 输出到控制台属预期行为
  // ignore: avoid_print
  print('serving $root on http://localhost:$port');
  await for (final req in server) {
    try {
      var path = Uri.decodeComponent(req.uri.path);
      if (path == '/') path = '/index.html';
      var file = File('$root$path');
      // 不存在则 SPA fallback 到 index.html
      if (!file.existsSync()) file = File('$root/index.html');
      req.response.headers.set('Content-Type', mimeFor(file.path));
      req.response.headers.set('Cache-Control', 'no-store');
      await file.openRead().pipe(req.response);
    } catch (e) {
      req.response.statusCode = 500;
      await req.response.close();
    }
  }
}