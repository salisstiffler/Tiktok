import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// 用户相关:资料、作品、关注、粉丝/关注列表(阶段 2/3 已实现,此处补齐客户端)。
class UserRepository {
  UserRepository(this._client);

  final ApiClient _client;

  Future<User> getUser(String userId) async {
    final response = await _client.dio.get('/users/$userId');
    return User.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  Future<FeedPage> userVideos(String userId, {String? cursor, int limit = 18}) async {
    final response = await _client.dio.get(
      '/users/$userId/videos',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return FeedPage.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  Future<void> follow(String userId) async {
    await _client.dio.post('/users/$userId/follow');
  }

  Future<void> unfollow(String userId) async {
    await _client.dio.delete('/users/$userId/follow');
  }

  Future<PageResult<User>> followers(String userId, {String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/users/$userId/followers',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return PageResult.fromJson<User>(
      response.data['data'] as Map<String, dynamic>,
      User.fromJson,
    );
  }

  Future<PageResult<User>> following(String userId, {String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/users/$userId/following',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return PageResult.fromJson<User>(
      response.data['data'] as Map<String, dynamic>,
      User.fromJson,
    );
  }

  /// 数据导出(阶段 7e):返回格式化 JSON 字符串(服务端限量)。
  Future<String> exportMyData() async {
    final response = await _client.dio.get('/users/me/export');
    return const JsonEncoder.withIndent('  ').convert(response.data['data']);
  }

  /// 青少年模式开关(阶段 7f):action=enable|disable,pin 为 4 位数字;返回切换后状态。
  Future<bool> setTeenMode(String action, String pin) async {
    final response = await _client.dio.post(
      '/users/me/teen-mode',
      data: {'action': action, 'pin': pin},
    );
    return response.data['data']['teenMode'] == true ||
        response.data['data']['teenMode'] == 'true' ||
        response.data['data']['teenMode'] == 'True';
  }

  /// 拉黑对方(幂等;拉黑后对方内容对我隐藏、私信被服务端拒绝)。
  Future<void> block(String userId) async {
    await _client.dio.post('/users/$userId/block');
  }

  /// 解除拉黑。
  Future<void> unblock(String userId) async {
    await _client.dio.delete('/users/$userId/block');
  }

  /// 我拉黑的人列表(分页)。
  Future<PageResult<User>> listBlocked({String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/users/me/blocks',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return PageResult.fromJson<User>(
      response.data['data'] as Map<String, dynamic>,
      User.fromJson,
    );
  }

  /// 拉了我的人列表(阶段 7c,分页)。
  Future<PageResult<User>> listBlockedMe({String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/users/me/blocked-me',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return PageResult.fromJson<User>(
      response.data['data'] as Map<String, dynamic>,
      User.fromJson,
    );
  }

  /// 更新自己的资料(昵称/简介/头像链接)。
  Future<User> updateMe({String? nickname, String? bio, String? avatarUrl}) async {
    final response = await _client.dio.patch(
      '/users/me',
      data: {
        if (nickname != null) 'nickname': nickname,
        if (bio != null) 'bio': bio,
        if (avatarUrl != null) 'avatarUrl': avatarUrl,
      },
    );
    return User.fromJson(response.data['data'] as Map<String, dynamic>);
  }
}

final userRepositoryProvider = Provider<UserRepository>(
  (ref) => UserRepository(ApiClient.instance),
);