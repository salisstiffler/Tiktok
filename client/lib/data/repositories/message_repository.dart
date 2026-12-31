import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// 私信(阶段 5):REST 部分;实时收发走 ChatSocket(见 core/network/chat_socket.dart)。
class MessageRepository {
  MessageRepository(this._client);

  final ApiClient _client;

  Future<List<Conversation>> listConversations({int limit = 30}) async {
    final response = await _client.dio.get(
      '/conversations',
      queryParameters: {'limit': limit},
    );
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => Conversation.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Conversation> openConversation(String peerId) async {
    final response = await _client.dio.post(
      '/conversations',
      data: {'peerId': peerId},
    );
    return Conversation.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  /// 历史消息(时间正序);[before] 为消息 id 时向前翻页。
  Future<List<ChatMessage>> listMessages(String conversationId, {String? before, int limit = 50}) async {
    final response = await _client.dio.get(
      '/conversations/$conversationId/messages',
      queryParameters: {'limit': limit, if (before != null) 'before': before},
    );
    final data = response.data['data'] as List<dynamic>? ?? [];
    return data.map((e) => ChatMessage.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// REST 发送(WS 不可用时的兜底;服务端会经 WS 推送给双方在线设备)。
  Future<ChatMessage> sendMessage(String conversationId, String content, {String contentType = 'text'}) async {
    final response = await _client.dio.post(
      '/conversations/$conversationId/messages',
      data: {'contentType': contentType, 'content': content},
    );
    return ChatMessage.fromJson(response.data['data'] as Map<String, dynamic>);
  }

  /// 上传图片(阶段 5b):原始字节 POST 到服务端中转端点,返回可直接用于消息的相对 URL
  /// (`/media/images/...`)。[bytes] 为图片原始字节,[contentType] 须为 image/jpeg|png|gif|webp。
  Future<String> uploadImage(List<int> bytes, {String contentType = 'image/jpeg'}) async {
    final response = await _client.dio.post(
      '/media/upload-image',
      data: Stream.fromIterable([bytes]),
      options: Options(
        headers: {
          'Content-Type': contentType,
          'Content-Length': bytes.length,
        },
      ),
    );
    final data = response.data['data'] as Map<String, dynamic>?;
    final url = data?['url'] as String?;
    if (url == null) {
      throw ApiException(-1, '图片上传失败:服务端未返回 URL');
    }
    return url;
  }

  Future<void> markRead(String conversationId) async {
    await _client.dio.post('/conversations/$conversationId/read');
  }

  /// 全部会话未读总数(导航角标用)。
  Future<int> totalUnread(List<Conversation> conversations) async {
    var sum = 0;
    for (final c in conversations) {
      sum += c.unreadCount;
    }
    return sum;
  }
}

final messageRepositoryProvider = Provider<MessageRepository>(
  (ref) => MessageRepository(ApiClient.instance),
);