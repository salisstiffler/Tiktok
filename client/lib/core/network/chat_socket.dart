import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../data/models/models.dart';
import '../config/app_config.dart';
import 'api_client.dart';

/// 私信 WebSocket 通道(阶段 5)。
///
/// 协议(与服务端 routes/MessageRoutes.kt 对应):
/// - 连接:`ws(s)://<host>/api/v1/ws/chat?token=<accessToken>`
/// - 发送:`{"type":"send","conversationId":"...","content":"..."}`
/// - 心跳:`{"type":"ping"}` → `{"type":"pong"}`
/// - 推送:`{"type":"message","data":{...MessageDto}}` / `{"type":"error",...}`
///
/// 断线自动重连(指数退避 2s→30s);token 过期时重连失败会停止并等待重新登录。
class ChatSocket {
  ChatSocket._();

  static final ChatSocket instance = ChatSocket._();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeat;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _manualClose = false;
  bool _connected = false;

  final _events = StreamController<ChatSocketEvent>.broadcast();

  /// 事件流:连接成功 / 新消息 / 错误。UI 层 listen 后随页面销毁自动取消。
  Stream<ChatSocketEvent> get events => _events.stream;

  bool get isConnected => _connected;

  /// 建立连接(幂等:已连接时直接返回)。
  Future<void> connect() async {
    if (_connected || _channel != null) return;
    _manualClose = false;
    final token = await ApiClient.instance.accessToken();
    if (token == null) return; // 未登录,不重连

    final httpUri = Uri.parse(AppConfig.apiBaseUrl);
    final wsUri = Uri(
      scheme: httpUri.scheme == 'https' ? 'wss' : 'ws',
      host: httpUri.host,
      port: httpUri.port,
      path: '/api/v1/ws/chat',
      queryParameters: {'token': token},
    );

    try {
      final channel = WebSocketChannel.connect(wsUri);
      await channel.ready;
      _channel = channel;
      _connected = true;
      _reconnectAttempt = 0;
      _events.add(const ChatSocketConnected());
      _startHeartbeat();
      _subscription = channel.stream.listen(
        _onData,
        onDone: _onDisconnected,
        onError: (_) => _onDisconnected(),
        cancelOnError: true,
      );
    } catch (_) {
      _onDisconnected();
    }
  }

  void _onData(dynamic raw) {
    try {
      final json = jsonDecode(raw as String) as Map<String, dynamic>;
      switch (json['type']) {
        case 'message':
          final data = json['data'] as Map<String, dynamic>?;
          if (data != null) _events.add(ChatSocketMessage(ChatMessage.fromJson(data)));
        case 'connected':
        case 'pong':
          break; // 无需处理
        case 'error':
          final message = (json['data'] as Map<String, dynamic>?)?['message'] ?? '发送失败';
          _events.add(ChatSocketError(message as String));
      }
    } catch (_) {
      // 非 JSON 帧忽略
    }
  }

  /// 经 WS 发送消息(文本/图片);返回 false 表示通道不可用(调用方应回退 REST)。
  Future<bool> send(String conversationId, String content, {String contentType = 'text'}) async {
    if (!_connected || _channel == null) return false;
    _channel!.sink.add(jsonEncode({
      'type': 'send',
      'conversationId': conversationId,
      'content': content,
      'contentType': contentType,
    }));
    return true;
  }

  /// 经 WS 发送文本消息;返回 false 表示通道不可用(调用方应回退 REST)。
  Future<bool> sendText(String conversationId, String content) =>
      send(conversationId, content);

  /// 经 WS 发送图片消息(阶段 5b);[imageUrl] 为上传接口返回的相对 URL。
  Future<bool> sendImage(String conversationId, String imageUrl) =>
      send(conversationId, imageUrl, contentType: 'image');

  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_connected && _channel != null) {
        _channel!.sink.add(jsonEncode({'type': 'ping'}));
      }
    });
  }

  void _onDisconnected() {
    _connected = false;
    _heartbeat?.cancel();
    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    if (_manualClose) return;
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    if (_reconnectAttempt >= 12) return; // 放弃(等待重新登录或网络恢复后手动触发)
    final delay = Duration(seconds: [2, 5, 10, 20, 30][_reconnectAttempt.clamp(0, 4)]);
    _reconnectAttempt++;
    _reconnectTimer = Timer(delay, connect);
  }

  /// 主动断开(退出登录时调用)。
  Future<void> disconnect() async {
    _manualClose = true;
    _reconnectTimer?.cancel();
    _heartbeat?.cancel();
    await _subscription?.cancel();
    await _channel?.sink.close();
    _subscription = null;
    _channel = null;
    _connected = false;
  }
}

/// WebSocket 事件。
sealed class ChatSocketEvent {
  const ChatSocketEvent();
}

class ChatSocketConnected extends ChatSocketEvent {
  const ChatSocketConnected();
}

class ChatSocketMessage extends ChatSocketEvent {
  const ChatSocketMessage(this.message);

  final ChatMessage message;
}

class ChatSocketError extends ChatSocketEvent {
  const ChatSocketError(this.message);

  final String message;
}