import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/live_repository.dart';
import 'live_player/live_player.dart';

/// 直播页(阶段 6 信令;阶段 9 接入 SRS 推拉流):
/// - 直播广场:正在直播的房间网格(streaming 标记区分已推流/未推流);
/// - 开播:输入标题 → 创建房间,展示 RTMP 推流地址/串流密钥(OBS/ffmpeg 推流);
/// - 观看:Web 端 mpegts.js 播 HTTP-FLV、移动端 video_player 播 HLS;
/// - 直播间每 5s 轮询推流状态(refresh=1 不重复计在线数);
/// - 下播。
class LivePage extends ConsumerStatefulWidget {
  const LivePage({super.key});

  @override
  ConsumerState<LivePage> createState() => _LivePageState();
}

class _LivePageState extends ConsumerState<LivePage> {
  List<LiveRoom> _rooms = [];
  bool _loading = true;
  String? _error;
  LiveRoom? _myRoom; // 本账号正在直播的房间

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rooms = await ref.read(liveRepositoryProvider).squares();
      // 找出本账号正在直播的房间(主播 id 匹配)
      String? myId;
      try {
        final me = await ref.read(authRepositoryProvider).me();
        myId = me.id;
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        final found = myId == null
            ? null
            : rooms.where((r) => r.status == 'living' && r.anchor.id == myId).firstOrNull;
        // 保留开播时服务端返回的推流参数(广场列表不含 streamKey/rtmpUrl)
        final prev = _myRoom;
        if (prev != null && found != null && found.id == prev.id && prev.status == 'living') {
          _myRoom = prev;
        } else {
          _myRoom = found;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = apiErrorText(e);
      });
    }
  }

  Future<void> _createLive() async {
    final titleCtrl = TextEditingController(text: '我的直播间');
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('开始直播'),
        content: TextField(
          controller: titleCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '直播标题',
            hintText: '给大家说点什么吧',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, titleCtrl.text.trim()),
            child: const Text('开播'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty) return;
    try {
      final room = await ref.read(liveRepositoryProvider).create(title);
      if (!mounted) return;
      setState(() => _myRoom = room);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 本账号在播:直接展示直播间视图
    final myRoom = _myRoom;
    if (myRoom != null && myRoom.status == 'living') {
      return _LiveRoomView(room: myRoom, isMine: true);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('直播')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createLive,
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.videocam),
        label: const Text('开播'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      const SizedBox(height: 12),
                      FilledButton.tonal(onPressed: _load, child: const Text('重试')),
                    ],
                  ),
                )
              : _rooms.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.sensors, size: 64, color: AppColors.textSecondary),
                          const SizedBox(height: 16),
                          const Text(
                            '现在还没有直播',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            '点击右下角「开播」成为第一个主播',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 3 / 4,
                      ),
                      itemCount: _rooms.length,
                      itemBuilder: (context, i) => _LiveCard(
                        room: _rooms[i],
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => _LiveRoomView(room: _rooms[i], isMine: false),
                            ),
                          ).then((_) => _load());
                        },
                      ),
                    ),
    );
  }
}

/// 直播广场房间卡片。
class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.room, required this.onTap});

  final LiveRoom room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF101828), Color(0xFF003B3F)],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: room.streaming ? AppColors.secondary : Colors.blueGrey,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  room.streaming ? 'LIVE' : '未推流',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: Row(
                children: [
                  const Icon(Icons.visibility_outlined, size: 14, color: Colors.white70),
                  const SizedBox(width: 3),
                  Text(
                    formatCount(room.viewerCount),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    room.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '@${room.anchor.nickname}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 直播间视图(阶段 9:SRS 推拉流播放器 + 推流状态轮询)。
class _LiveRoomView extends ConsumerStatefulWidget {
  const _LiveRoomView({required this.room, required this.isMine});

  final LiveRoom room;
  final bool isMine;

  @override
  ConsumerState<_LiveRoomView> createState() => _LiveRoomViewState();
}

class _LiveRoomViewState extends ConsumerState<_LiveRoomView> {
  late LiveRoom _room;
  int _viewers = 0;
  bool _likeBusy = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _room = widget.room;
    _viewers = widget.room.viewerCount;
    _join();
    // 阶段 9:轮询推流状态(主播开播后画面自动出现;未推流时提示)
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _join() async {
    try {
      final (room, viewers) = await ref.read(liveRepositoryProvider).join(widget.room.id);
      if (!mounted) return;
      setState(() {
        _room = room;
        _viewers = viewers;
      });
    } catch (_) {}
  }

  Future<void> _refresh() async {
    if (_room.status != 'living') {
      _pollTimer?.cancel();
      return;
    }
    try {
      final (room, viewers) = await ref.read(liveRepositoryProvider).refresh(_room.id);
      if (!mounted) return;
      setState(() {
        _room = room;
        _viewers = viewers;
      });
      if (room.status != 'living') _pollTimer?.cancel();
    } catch (_) {}
  }

  Future<void> _like() async {
    if (_likeBusy) return;
    setState(() => _likeBusy = true);
    try {
      final viewers = await ref.read(liveRepositoryProvider).event(widget.room.id, 'like', count: 1);
      if (mounted) setState(() => _viewers = viewers);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _likeBusy = false);
    }
  }

  Future<void> _end() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('结束直播'),
        content: const Text('确定要结束本次直播吗?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('下播'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(liveRepositoryProvider).end(widget.room.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
    if (!mounted) return;
    // 直达 #/live 时路由栈只有本页,pop 会白屏;此时回首页
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = _room;
    final flvUrl = room.playUrl?.replaceAll('.m3u8', '.flv');
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(room.title),
        actions: [
          Row(
            children: [
              const Icon(Icons.visibility_outlined, size: 16, color: Colors.white70),
              const SizedBox(width: 4),
              Text('$_viewers', style: const TextStyle(color: Colors.white70)),
            ],
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Stack(
        children: [
          // 直播画面:已推流 → 播放器(FLV/HLS);未推流 → 占位提示
          if (room.streaming)
            LivePlayer(flvUrl: flvUrl, hlsUrl: room.playUrl)
          else
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.isMine ? Icons.podcasts : Icons.sensors,
                    size: 72,
                    color: Colors.white38,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    widget.isMine
                        ? '等待推流…\n请用 OBS/ffmpeg 向下方 RTMP 地址推流\n(画面将在推流开始后自动出现)'
                        : '主播尚未推流',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white38, height: 1.8),
                  ),
                ],
              ),
            ),
          // 主播信息 + 推流参数 + 推流状态
          if (widget.isMine)
            Positioned(
              left: 16,
              right: 16,
              bottom: 100,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: room.streaming ? Colors.greenAccent : Colors.orangeAccent,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          room.streaming ? '推流中' : '等待推流',
                          style: TextStyle(
                            color: room.streaming ? Colors.greenAccent : Colors.orangeAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Text(
                          '推流参数(用 OBS 等工具推流)',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _StreamRow(
                      label: 'RTMP 地址',
                      value: room.rtmpUrl ?? '-',
                      onCopy: () => _copy(room.rtmpUrl ?? ''),
                    ),
                    _StreamRow(
                      label: '串流密钥',
                      value: room.streamKey ?? '-',
                      onCopy: () => _copy(room.streamKey ?? ''),
                    ),
                  ],
                ),
              ),
            ),
          // 底部操作栏
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Row(
              children: [
                if (widget.isMine)
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _end,
                      style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: const Text('下播'),
                    ),
                  )
                else
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _likeBusy ? null : _like,
                      icon: const Icon(Icons.favorite_border, color: Colors.white),
                      label: const Text('点赞', style: TextStyle(color: Colors.white)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Colors.white38),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制')));
  }
}

class _StreamRow extends StatelessWidget {
  const _StreamRow({required this.label, required this.value, required this.onCopy});

  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 70,
            child: Text(label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          InkWell(
            onTap: onCopy,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Icon(Icons.copy, size: 14, color: Colors.white54),
            ),
          ),
        ],
      ),
    );
  }
}