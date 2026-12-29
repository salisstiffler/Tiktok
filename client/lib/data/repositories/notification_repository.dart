import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// 通知(阶段 7):点赞/评论/关注提醒。
class NotificationRepository {
  NotificationRepository(this._client);

  final ApiClient _client;

  Future<PageResult<NotificationItem>> list({String? type, String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/notifications',
      queryParameters: {
        'limit': limit,
        if (type != null) 'type': type,
        if (cursor != null) 'cursor': cursor,
      },
    );
    return PageResult.fromJson<NotificationItem>(
      response.data['data'] as Map<String, dynamic>,
      NotificationItem.fromJson,
    );
  }

  Future<int> unreadCount() async {
    final response = await _client.dio.get('/notifications/unread-count');
    return (response.data['data']['count'] as num).toInt();
  }

  Future<void> markRead(String id) async {
    await _client.dio.post('/notifications/$id/read');
  }

  Future<void> markAllRead() async {
    await _client.dio.post('/notifications/read-all');
  }
}

final notificationRepositoryProvider = Provider<NotificationRepository>(
  (ref) => NotificationRepository(ApiClient.instance),
);