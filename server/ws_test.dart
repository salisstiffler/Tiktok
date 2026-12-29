// WebSocket 私信通道冒烟测试:握手 → 收 connected 事件 → 经 WS 发消息 → 收回声推送 → ping/pong。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final token = args[0];
  final ws = await WebSocket.connect('ws://localhost:18080/api/v1/ws/chat?token=$token');
  print('connected');

  final events = <Map<String, dynamic>>[];
  final waiters = <Completer<void>>[];
  ws.listen((raw) {
    events.add(jsonDecode(raw as String) as Map<String, dynamic>);
    while (waiters.isNotEmpty) {
      waiters.removeAt(0).complete();
    }
  });

  Future<Map<String, dynamic>> nextEvent() async {
    while (events.isEmpty) {
      final c = Completer<void>();
      waiters.add(c);
      await c.future.timeout(const Duration(seconds: 8));
    }
    return events.removeAt(0);
  }

  print('event1: ${events.isEmpty ? "pending" : events.first}');
  await Future<void>.delayed(const Duration(milliseconds: 200));
  print('connected: ${events.isNotEmpty ? events.first['type'] : "MISSING"}');
  events.clear();

  ws.add(jsonEncode({'type': 'send', 'conversationId': '1', 'content': 'ws smoke hello'}));
  final echo = await nextEvent();
  print('echo: type=${echo['type']} content=${echo['data']?['content']}');

  ws.add(jsonEncode({'type': 'ping'}));
  final pong = await nextEvent();
  print('pong: ${pong['type']}');

  await ws.close();
  print('done');
  exit(0);
}