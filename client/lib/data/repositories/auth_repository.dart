import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

class AuthRepository {
  AuthRepository(this._client);

  final ApiClient _client;

  /// 验证码登录(开发期万能码 000000,见服务端 AuthService)。
  Future<TokenPair> smsLogin({required String phone, required String code}) async {
    final response = await _client.dio.post(
      '/auth/sms/login',
      data: {'phone': phone, 'code': code},
    );
    final token = TokenPair.fromJson(response.data['data'] as Map<String, dynamic>);
    await _client.saveTokens(access: token.accessToken, refresh: token.refreshToken);
    return token;
  }

  Future<TokenPair> login({required String identifier, required String password}) async {
    final response = await _client.dio.post(
      '/auth/login',
      data: {'identifier': identifier, 'password': password},
    );
    final token = TokenPair.fromJson(response.data['data'] as Map<String, dynamic>);
    await _client.saveTokens(access: token.accessToken, refresh: token.refreshToken);
    return token;
  }

  Future<User> me() async {
    final response = await _client.dio.get('/users/me');
    return User.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  Future<void> logout() async {
    final refresh = await _client.refreshToken();
    if (refresh != null) {
      try {
        await _client.dio.post('/auth/logout', data: {'refreshToken': refresh});
      } catch (_) {
        // 登出失败不阻塞本地清理
      }
    }
    await _client.clearTokens();
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ApiClient.instance),
);
