/// 环境配置:dev / staging / prod。
/// 生产构建通过 --dart-define=API_BASE_URL=... 注入。
class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    // 本机 8080 被其他服务占用,默认指向 18080;标准环境可 dart-define 覆盖回 8080。
    defaultValue: 'http://10.0.2.2:18080', // Android 模拟器访问宿主机
  );

  static const String appName = 'Ripple';
}
