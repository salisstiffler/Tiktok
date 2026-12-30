import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

/// Web 端 JS 对象构造(等价 JS 的 `Object()`)。
@JS('Object')
external JSObject _newJsObject();

int _viewCounter = 0;

/// Web 直播播放器:HtmlElementView 承载原生 <video>,
/// 用 mpegts.js(index.html 引入的 web/vendor/mpegts.min.js)解析
/// SRS 的 HTTP-FLV 直播流(低延迟);无 FLV 时回退 m3u8。
class LivePlayer extends StatefulWidget {
  const LivePlayer({super.key, required this.flvUrl, required this.hlsUrl});

  /// HTTP-FLV 地址(优先)。
  final String? flvUrl;

  /// HLS(m3u8)地址(FLV 不可用时的回退)。
  final String? hlsUrl;

  @override
  State<LivePlayer> createState() => _LivePlayerState();
}

class _LivePlayerState extends State<LivePlayer> {
  late final String _viewType = 'ripple-live-player-${_viewCounter++}';

  web.HTMLVideoElement? _video;
  JSObject? _player;
  bool _muted = true; // 浏览器自动播放策略:先静音起播,用户点击开声音
  String? _error;

  @override
  void initState() {
    super.initState();
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final video = web.document.createElement('video') as web.HTMLVideoElement;
      video
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.objectFit = 'contain'
        ..style.backgroundColor = '#000'
        ..muted = true
        ..setAttribute('playsinline', 'true');
      _video = video;
      // 元素已挂载到 DOM:开始拉流
      WidgetsBinding.instance.addPostFrameCallback((_) => _startStream());
      return video;
    });
  }

  Future<void> _startStream() async {
    final video = _video;
    final url = widget.flvUrl ?? widget.hlsUrl;
    if (video == null || url == null) {
      _setError('没有播放地址');
      return;
    }
    final mpegts = globalContext.getProperty<JSObject?>('mpegts'.toJS);
    if (mpegts == null) {
      _setError('播放器脚本未加载(vendor/mpegts.min.js)');
      return;
    }
    try {
      final type = url.contains('.m3u8') ? 'm3u8' : 'flv';
      final source = _newJsObject()
        ..setProperty('type'.toJS, type.toJS)
        ..setProperty('isLive'.toJS, true.toJS)
        ..setProperty('url'.toJS, url.toJS);
      final config = _newJsObject()
        ..setProperty('liveBufferLatencyChasing'.toJS, true.toJS)
        ..setProperty('liveBufferLatencyMaxLatency'.toJS, 1.5.toJS)
        ..setProperty('liveBufferLatencyMinRemain'.toJS, 0.5.toJS)
        ..setProperty('autoCleanupSourceBuffer'.toJS, true.toJS)
        ..setProperty('enableWorker'.toJS, false.toJS);
      final player = mpegts.callMethod('createPlayer'.toJS, source, config) as JSObject;
      player.callMethod('attachMediaElement'.toJS, video);
      player.callMethod('load'.toJS);
      // play() 返回 Promise;此处静音起播一般被浏览器允许,不消费其结果
      player.callMethod('play'.toJS);
      _player = player;
      if (mounted) _setError(null);
    } catch (e) {
      _setError('直播流播放失败');
    }
  }

  void _setError(String? message) {
    if (!mounted) return;
    setState(() => _error = message);
  }

  void _toggleSound() {
    final video = _video;
    if (video == null) return;
    // 元素已在播放(由 mpegts 驱动),取消静音即可出声
    video.muted = !video.muted;
    setState(() => _muted = video.muted);
  }

  @override
  void dispose() {
    final player = _player;
    if (player != null) {
      try {
        player.callMethod('destroy'.toJS);
      } catch (_) {}
      _player = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        HtmlElementView(viewType: _viewType),
        if (_error != null)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54),
              ),
            ),
          )
        else if (_muted)
          Positioned(
            right: 16,
            top: 16,
            child: IconButton.filled(
              onPressed: _toggleSound,
              icon: const Icon(Icons.volume_off),
              tooltip: '点击开启声音',
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
            ),
          ),
      ],
    );
  }
}