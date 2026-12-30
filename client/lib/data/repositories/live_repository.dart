import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// 直播(阶段 6,开发模式):广场、开播、详情、互动事件、下播。
class LiveRepository {
  LiveRepository(this._client);

  final ApiClient _client;

  Future<List<LiveRoom>> squares({int limit = 30}) async {
    final response = await _client.dio.get(
      '/live/squares',
      queryParameters: {'limit': limit},
    );
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => LiveRoom.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// 开播:返回含 streamKey/rtmpUrl 的直播间(仅主播可见)。
  Future<LiveRoom> create(String title) async {
    final response = await _client.dio.post('/live', data: {'title': title});
    return LiveRoom.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  /// 进入直播间:在线数 +1。返回 (房间, 当前在线数)。
  Future<(LiveRoom, int)> join(String liveId) async {
    final response = await _client.dio.get('/live/$liveId');
    final data = response.data['data'] as Map<String, dynamic>;
    return (
      LiveRoom.fromJson(data['live'] as Map<String, dynamic>),
      (data['viewers'] as num).toInt(),
    );
  }

  /// 轮询刷新(阶段 9):只读房间状态(含 streaming 推流标记)与在线数,不重复计数。
  Future<(LiveRoom, int)> refresh(String liveId) async {
    final response = await _client.dio.get(
      '/live/$liveId',
      queryParameters: {'refresh': '1'},
    );
    final data = response.data['data'] as Map<String, dynamic>;
    return (
      LiveRoom.fromJson(data['live'] as Map<String, dynamic>),
      (data['viewers'] as num).toInt(),
    );
  }

  /// 互动事件:like | gift。
  Future<int> event(String liveId, String type, {int count = 1}) async {
    final response = await _client.dio.post(
      '/live/$liveId/events',
      data: {'type': type, 'count': count},
    );
    return (response.data['data']['viewers'] as num).toInt();
  }

  Future<void> end(String liveId) async {
    await _client.dio.post('/live/$liveId/end');
  }

  /// 弹幕历史(阶段 6b;REST 兜底通道,实时走 LiveChatSocket)。
  Future<List<LiveChatMessage>> messages(String liveId, {int limit = 50}) async {
    final response = await _client.dio.get(
      '/live/$liveId/messages',
      queryParameters: {'limit': limit},
    );
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => LiveChatMessage.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// 发送弹幕(REST 兜底;WS 可用时优先走 LiveChatSocket)。成功即广播,返回值为消息本身。
  Future<LiveChatMessage> sendChat(String liveId, String content) async {
    final response = await _client.dio.post(
      '/live/$liveId/messages',
      data: {'content': content},
    );
    return LiveChatMessage.fromJson(response.data['data'] as Map<String, dynamic>);
  }
}

final liveRepositoryProvider = Provider<LiveRepository>(
  (ref) => LiveRepository(ApiClient.instance),
);