import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../data/models/models.dart';
import '../config/app_config.dart';
import 'api_client.dart';

/// 直播弹幕 WebSocket 通道(阶段 6b,每个直播间一个实例)。
///
/// 协议(与服务端 routes/LiveRoutes.kt 对应):
/// - 连接:`ws(s)://<host>/api/v1/ws/live?token=<accessToken>&liveId=<id>`
/// - 发送:`{"type":"chat","content":"..."}` / `{"type":"ping"}`
/// - 推送:`{"type":"connected","liveId":...,"history":[...]}`(入房即发最近 50 条)
///        `{"type":"chat","data":{...}}` / `{"type":"error","data":{"message":...}}`
///        `{"type":"live-ended"}`(主播下播,随后服务端关闭连接)
///
/// 断线自动重连(指数退避);收到 live-ended 后停止重连。
/// 重连成功后 connected 帧携带历史,UI 按消息 id 去重。
class LiveChatSocket {
  LiveChatSocket(this.liveId);

  final String liveId;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeat;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _manualClose = false;
  bool _ended = false;
  bool _connected = false;

  final _events = StreamController<LiveChatEvent>.broadcast();

  /// 事件流:UI 层 listen 后随页面销毁自动取消。
  Stream<LiveChatEvent> get events => _events.stream;

  bool get isConnected => _connected;
  bool get ended => _ended;

  /// 建立连接(幂等:已连接或已结束直播时直接返回)。
  Future<void> connect() async {
    if (_connected || _channel != null || _ended) return;
    _manualClose = false;
    final token = await ApiClient.instance.accessToken();
    if (token == null) return; // 未登录,不重连

    final httpUri = Uri.parse(AppConfig.apiBaseUrl);
    final wsUri = Uri(
      scheme: httpUri.scheme == 'https' ? 'wss' : 'ws',
      host: httpUri.host,
      port: httpUri.port,
      path: '/api/v1/ws/live',
      queryParameters: {'token': token, 'liveId': liveId},
    );

    try {
      final channel = WebSocketChannel.connect(wsUri);
      await channel.ready;
      _channel = channel;
      _connected = true;
      _reconnectAttempt = 0;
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
        case 'connected':
          final historyRaw = json['history'] as List<dynamic>? ?? [];
          final history = historyRaw
              .map((e) => LiveChatMessage.fromJson(e as Map<String, dynamic>))
              .toList();
          _events.add(LiveChatConnected(history));
        case 'chat':
          final data = json['data'] as Map<String, dynamic>?;
          if (data != null) {
            _events.add(LiveChatMessageReceived(LiveChatMessage.fromJson(data)));
          }
        case 'pong':
          break; // 无需处理
        case 'live-ended':
          _ended = true;
          _manualClose = true; // 停止重连
          _events.add(const LiveChatEnded());
        case 'error':
          final message = (json['data'] as Map<String, dynamic>?)?['message'] ?? '发送失败';
          _events.add(LiveChatErrorEvent(message as String));
      }
    } catch (_) {
      // 非 JSON 帧忽略
    }
  }

  /// 经 WS 发送弹幕;返回 false 表示通道不可用(调用方应回退 REST)。
  Future<bool> send(String content) async {
    if (!_connected || _channel == null) return false;
    _channel!.sink.add(jsonEncode({'type': 'chat', 'content': content}));
    return true;
  }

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
    if (_ended || _reconnectAttempt >= 12) return; // 放弃(直播已结束或多次失败)
    final delay = Duration(seconds: [2, 5, 10, 20, 30][_reconnectAttempt.clamp(0, 4)]);
    _reconnectAttempt++;
    _reconnectTimer = Timer(delay, connect);
  }

  /// 主动断开(离开直播间时调用)。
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
sealed class LiveChatEvent {
  const LiveChatEvent();
}

/// 入房成功;history 为服务端保留的最近弹幕(按 id 去重后合并)。
class LiveChatConnected extends LiveChatEvent {
  const LiveChatConnected(this.history);

  final List<LiveChatMessage> history;
}

class LiveChatMessageReceived extends LiveChatEvent {
  const LiveChatMessageReceived(this.message);

  final LiveChatMessage message;
}

class LiveChatErrorEvent extends LiveChatEvent {
  const LiveChatErrorEvent(this.message);

  final String message;
}

/// 主播下播:停止重连,UI 应提示并禁用输入。
class LiveChatEnded extends LiveChatEvent {
  const LiveChatEnded();
}