import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// 移动端/桌面直播播放器:HLS(m3u8)拉流。
///
/// SRS 对推流实时转 HLS(fragment 3s);Android/iOS 的 video_player
/// 基于 ExoAV/AVPlayer 原生支持 m3u8。
class LivePlayer extends StatefulWidget {
  const LivePlayer({super.key, required this.flvUrl, required this.hlsUrl});

  /// HTTP-FLV 地址(仅 Web 实现使用,移动端忽略)。
  final String? flvUrl;

  /// HLS(m3u8)地址。
  final String? hlsUrl;

  @override
  State<LivePlayer> createState() => _LivePlayerState();
}

class _LivePlayerState extends State<LivePlayer> {
  VideoPlayerController? _controller;
  bool _initializing = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final url = widget.hlsUrl;
    if (url == null) {
      setState(() {
        _initializing = false;
        _error = '没有播放地址';
      });
      return;
    }
    try {
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      await controller.initialize();
      await controller.setVolume(1.0);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _initializing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = '直播流加载失败';
      });
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('连接直播流…', style: TextStyle(color: Colors.white54)),
          ],
        ),
      );
    }
    if (_error != null || _controller == null) {
      return Center(
        child: Text(_error ?? '无法播放', style: const TextStyle(color: Colors.white54)),
      );
    }
    final controller = _controller!;
    final ratio = controller.value.aspectRatio > 0 ? controller.value.aspectRatio : 9 / 16;
    return Center(
      child: AspectRatio(
        aspectRatio: ratio,
        child: GestureDetector(
          onTap: () {
            setState(() {
              if (controller.value.isPlaying) {
                controller.pause();
              } else {
                controller.play();
              }
            });
          },
          child: controller.value.isInitialized ? VideoPlayer(controller) : const SizedBox.shrink(),
        ),
      ),
    );
  }
}