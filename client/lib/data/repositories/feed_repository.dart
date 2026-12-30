import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

class FeedRepository {
  FeedRepository(this._client);

  final ApiClient _client;

  Future<FeedPage> forYou({String? cursor, int limit = 10}) async {
    final response = await _client.dio.get(
      '/feed/for-you',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return FeedPage.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  Future<FeedPage> following({String? cursor, int limit = 10}) async {
    final response = await _client.dio.get(
      '/feed/following',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return FeedPage.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  Future<int> likeVideo(String videoId) async {
    final response = await _client.dio.post('/videos/$videoId/like');
    return (response.data['data']['likeCount'] as num).toInt();
  }

  Future<int> unlikeVideo(String videoId) async {
    final response = await _client.dio.delete('/videos/$videoId/like');
    return (response.data['data']['likeCount'] as num).toInt();
  }

  Future<int> favoriteVideo(String videoId) async {
    final response = await _client.dio.post('/videos/$videoId/favorite');
    return (response.data['data']['favoriteCount'] as num).toInt();
  }

  Future<int> unfavoriteVideo(String videoId) async {
    final response = await _client.dio.delete('/videos/$videoId/favorite');
    return (response.data['data']['favoriteCount'] as num).toInt();
  }

  /// 分享计数 +1(阶段 3):真实外链分享由系统级分享面板承担。
  Future<int> shareVideo(String videoId) async {
    final response = await _client.dio.post('/videos/$videoId/share');
    return (response.data['data']['shareCount'] as num).toInt();
  }

  // ---------- 行为埋点(阶段 8c) ----------

  /// 批量上报观看事件(view/finish)。埋点失败静默忽略,绝不影响浏览体验。
  Future<void> reportEvents(List<Map<String, Object?>> events) async {
    if (events.isEmpty) return;
    try {
      await _client.dio.post('/feed/events', data: {'events': events});
    } catch (_) {
      // 静默:埋点是非关键路径
    }
  }

  // ---------- 评论(阶段 3) ----------

  Future<PageResult<CommentItem>> comments(String videoId, {String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/videos/$videoId/comments',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    final data = response.data['data'];
    // 服务端返回裸数组;兼容分页 Map 形态
    if (data is List) {
      return PageResult<CommentItem>(
        items: data.map((e) => CommentItem.fromJson(e as Map<String, dynamic>)).toList(),
      );
    }
    return PageResult.fromJson<CommentItem>(
      data as Map<String, dynamic>,
      CommentItem.fromJson,
    );
  }

  Future<void> addComment(String videoId, String content, {String? parentId}) async {
    await _client.dio.post(
      '/videos/$videoId/comments',
      data: {'content': content, if (parentId != null) 'parentId': parentId},
    );
  }

  Future<void> deleteComment(String commentId) async {
    await _client.dio.delete('/comments/$commentId');
  }

  Future<int> likeComment(String commentId) async {
    final response = await _client.dio.post('/comments/$commentId/like');
    return (response.data['data']['likeCount'] as num).toInt();
  }
}

final feedRepositoryProvider = Provider<FeedRepository>(
  (ref) => FeedRepository(ApiClient.instance),
);
