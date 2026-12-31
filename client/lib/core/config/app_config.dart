import 'package:flutter/foundation.dart' show kIsWeb;

/// 环境配置:dev / staging / prod。
/// 生产构建通过 --dart-define=API_BASE_URL=... 注入。
class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    // Web 开发默认指向本机(与 web 开发服务器同源);Android 模拟器用 10.0.2.2 访问宿主机;
    // 其他环境(真机/生产)务必用 dart-define 覆盖。
    defaultValue: kIsWeb
        ? 'http://127.0.0.1:18080'
        : 'http://10.0.2.2:18080',
  );

  static const String appName = 'Ripple';
}
