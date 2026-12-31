import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

/// 统一 API 客户端:鉴权注入、错误规范化、401 单次刷新。
class ApiClient {
  ApiClient._();

  static final ApiClient instance = ApiClient._();

  late final Dio dio = Dio(BaseOptions(
    baseUrl: '${AppConfig.apiBaseUrl}/api/v1',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    headers: {'Accept': 'application/json'},
  ))..interceptors.addAll([
      _AuthInterceptor(this),
      LogInterceptor(request: false, responseBody: false),
    ]);

  static const _kAccessKey = 'access_token';
  static const _kRefreshKey = 'refresh_token';

  Future<String?> accessToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kAccessKey);
  }

  Future<String?> refreshToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kRefreshKey);
  }

  Future<void> saveTokens({required String access, required String refresh}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAccessKey, access);
    await prefs.setString(_kRefreshKey, refresh);
  }

  Future<void> clearTokens() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAccessKey);
    await prefs.remove(_kRefreshKey);
  }

  Future<bool> hasSession() async => (await accessToken()) != null;

  /// 刷新 access token;失败则清除会话(调用方负责跳转登录)。
  Future<bool> refreshSession() async {
    final refresh = await refreshToken();
    if (refresh == null) return false;
    try {
      final response = await Dio(BaseOptions(baseUrl: AppConfig.apiBaseUrl))
          .post('/api/v1/auth/refresh', data: {'refreshToken': refresh});
      final data = response.data['data'] as Map<String, dynamic>?;
      if (data == null) return false;
      await saveTokens(
        access: data['accessToken'] as String,
        refresh: data['refreshToken'] as String,
      );
      return true;
    } catch (_) {
      await clearTokens();
      return false;
    }
  }
}

/// 统一错误文案:UI 层捕获任意异常后用此函数转成可展示文本。
String apiErrorText(Object e) {
  if (e is DioException) {
    final err = e.error;
    if (err is ApiException) {
      // 阶段 7d:账号封禁(2002)给中文友好提示
      if (err.code == 2002) return '账号已被封禁,如有疑问请联系客服';
      return err.message;
    }
    return e.message ?? '网络错误,请检查服务是否启动';
  }
  return '$e';
}

/// 把 HTTP 错误转成业务异常,UI 层只需处理 [ApiException]。
class ApiException implements Exception {
  ApiException(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'ApiException($code): $message';
}

class _AuthInterceptor extends Interceptor {
  _AuthInterceptor(this.client);

  final ApiClient client;
  bool _refreshing = false;

  @override
  Future<void> onRequest(
      RequestOptions options, RequestInterceptorHandler handler) async {
    final token = await client.accessToken();
    if (token != null) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final response = err.response;
    if (response?.statusCode == 401 && !_refreshing) {
      _refreshing = true;
      final ok = await client.refreshSession();
      _refreshing = false;
      if (ok) {
        // 用新 token 重放一次原请求
        final token = await client.accessToken();
        err.requestOptions.headers['Authorization'] = 'Bearer $token';
        final retried = await client.dio.fetch(err.requestOptions);
        return handler.resolve(retried);
      }
    }

    final data = response?.data;
    if (data is Map && data['code'] != null) {
      return handler.reject(
        DioException(
          requestOptions: err.requestOptions,
          response: response,
          error: ApiException(
            data['code'] as int,
            (data['message'] ?? 'request failed') as String,
          ),
        ),
      );
    }
    handler.next(err);
  }
}
