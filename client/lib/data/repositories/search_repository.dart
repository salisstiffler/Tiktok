import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// 搜索与话题(阶段 4):视频搜索、用户搜索、联想词、热门话题、话题视频流。
class SearchRepository {
  SearchRepository(this._client);

  final ApiClient _client;

  Future<FeedPage> searchVideos(String query, {String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/search/videos',
      queryParameters: {
        'q': query,
        'limit': limit,
        if (cursor != null) 'cursor': cursor,
      },
    );
    return FeedPage.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  Future<List<User>> searchUsers(String query, {int limit = 20}) async {
    final response = await _client.dio.get(
      '/search/users',
      queryParameters: {'q': query, 'limit': limit},
    );
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => User.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<SearchSuggest>> suggest(String query) async {
    final response = await _client.dio.get('/search/suggest', queryParameters: {'q': query});
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => SearchSuggest.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<HashtagItem>> popularTags({int limit = 20}) async {
    final response = await _client.dio.get(
      '/hashtags/popular',
      queryParameters: {'limit': limit},
    );
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => HashtagItem.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<FeedPage> tagVideos(String tag, {String? cursor, int limit = 20}) async {
    final response = await _client.dio.get(
      '/hashtags/$tag/videos',
      queryParameters: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return FeedPage.fromJson(response.data['data'] as Map<String, dynamic>);
  }
}

final searchRepositoryProvider = Provider<SearchRepository>(
  (ref) => SearchRepository(ApiClient.instance),
);