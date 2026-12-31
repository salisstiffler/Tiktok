import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/network/live_chat_socket.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/gift_repository.dart';
import '../../data/repositories/live_repository.dart';
import 'live_player/live_player.dart';

/// 直播页(阶段 6 信令;阶段 9 接入 SRS 推拉流;阶段 6b 弹幕):
/// - 直播广场:正在直播的房间网格(streaming 标记区分已推流/未推流);
/// - 开播:输入标题 → 创建房间,展示 RTMP 推流地址/串流密钥(OBS/ffmpeg 推流);
/// - 观看:Web 端 mpegts.js 播 HTTP-FLV、移动端 video_player 播 HLS;
/// - 弹幕:WS 实时收发(/api/v1/ws/live)+ REST 历史/发送兜底,按消息 id 去重;
/// - 直播间每 5s 轮询推流状态(refresh=1 不重复计在线数);
/// - 下播(同时服务端广播 live-ended 关闭弹幕房间)。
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

  // ---- 回放(阶段 8d)----
  /// 下播后等待回放生成的轮询计数(服务端录制+转封装+上传需数秒)。
  int _replayPolls = 0;
  static const _maxReplayPolls = 45; // 45 × 5s ≈ 225s 上限,超时放弃

  // ---- 弹幕(阶段 6b)----
  final List<LiveChatMessage> _chats = [];
  final Set<String> _chatIds = {};
  final ScrollController _chatScroll = ScrollController();
  final TextEditingController _chatInput = TextEditingController();
  LiveChatSocket? _chatSocket;
  bool _chatEnded = false;

  // ---- 礼物(阶段 6c)----
  List<Gift>? _gifts; // 面板打开时懒加载
  int _wallet = -1; // -1 = 未加载

  @override
  void initState() {
    super.initState();
    _room = widget.room;
    _viewers = widget.room.viewerCount;
    _join();
    _setupChat();
    // 阶段 9:轮询推流状态(主播开播后画面自动出现;未推流时提示)
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _chatSocket?.disconnect();
    _chatInput.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  /// 弹幕通道:WS 实时 + REST 历史预载(两者按 id 去重合并)。
  void _setupChat() {
    final socket = LiveChatSocket(widget.room.id);
    _chatSocket = socket;
    socket.events.listen((event) {
      switch (event) {
        case LiveChatConnected(:final history):
          _mergeChats(history);
        case LiveChatMessageReceived(:final message):
          _mergeChats([message]);
        case LiveChatErrorEvent(:final message):
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
          }
        case LiveChatEnded():
          if (mounted) setState(() => _chatEnded = true);
      }
    });
    socket.connect();
    // REST 兜底:预载历史(WS 尚未就绪或断线期间也能看到最近弹幕)
    ref
        .read(liveRepositoryProvider)
        .messages(widget.room.id)
        .then((list) {
          if (mounted) _mergeChats(list);
        })
        .catchError((_) {});
  }

  /// 合并弹幕(按 id 去重;上限 100 条;自动滚到底部)。
  void _mergeChats(List<LiveChatMessage> list) {
    var added = false;
    for (final m in list) {
      if (_chatIds.add(m.id)) {
        _chats.add(m);
        added = true;
      }
    }
    if (_chats.length > 100) {
      _chats.removeRange(0, _chats.length - 100);
      _chatIds
        ..clear()
        ..addAll(_chats.map((m) => m.id));
    }
    if (!added) return;
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScroll.hasClients) {
        _chatScroll.jumpTo(_chatScroll.position.maxScrollExtent);
      }
    });
  }

  /// 发送弹幕:WS 优先;通道不可用时回退 REST(服务端同样广播,本地补显)。
  Future<void> _sendChat() async {
    final text = _chatInput.text.trim();
    if (text.isEmpty || _chatEnded) return;
    _chatInput.clear();
    final socket = _chatSocket;
    final sent = socket != null && !socket.ended && await socket.send(text);
    if (sent) return; // WS 发送成功:广播(含本端回显)经事件流到达
    try {
      final message = await ref.read(liveRepositoryProvider).sendChat(widget.room.id, text);
      _mergeChats([message]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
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
    final living = _room.status == 'living';
    // 阶段 8d:下播后继续轮询,等服务端生成回放(replayUrl 出现即停);超时则放弃。
    final awaitingReplay = !living && _room.status == 'ended' && _room.replayUrl == null;
    if (!living && !awaitingReplay) {
      _pollTimer?.cancel();
      return;
    }
    if (awaitingReplay && ++_replayPolls > _maxReplayPolls) {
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
      // 下播且回放已生成(或本就在直播中且未结束)时的停止条件见上;此处仅处理「拿到回放即停」。
      if (room.status != 'living' && room.replayUrl != null) _pollTimer?.cancel();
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

  /// 打开礼物面板(阶段 6c):懒加载目录 + 余额。
  Future<void> _openGiftPanel() async {
    if (_chatEnded || _room.status != 'living') return;
    final repo = ref.read(giftRepositoryProvider);
    try {
      final gifts = await repo.catalog();
      final wallet = await repo.wallet();
      if (!mounted) return;
      setState(() {
        _gifts = gifts;
        _wallet = wallet;
      });
      if (!context.mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.surface,
        isScrollControlled: true,
        builder: (context) => _GiftPanel(
          gifts: _gifts!,
          wallet: _wallet,
          // 充值(演示 +500):返回新余额,面板自行刷新
          onRecharge: () async => repo.recharge(500),
          // 发送礼物:成功返回新余额(弹幕已合并进列表);失败弹提示并返回 null
          onSend: (gift, count) async {
            try {
              final result = await repo.send(_room.id, gift.id, count: count);
              if (mounted) _mergeChats([result.message]);
              return result.balance;
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
              }
              return null;
            }
          },
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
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
          // 直播画面:已推流 → 播放器(FLV/HLS);已结束且有回放 → 回放播放器;否则占位提示
          if (room.streaming)
            LivePlayer(flvUrl: flvUrl, hlsUrl: room.playUrl)
          else if (room.status == 'ended' && room.replayUrl != null)
            // 回放(阶段 8d):下播后服务端录制生成,自动切换播放
            _ReplayPlayer(replayUrl: room.replayUrl!)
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
                    room.status == 'ended'
                        ? '直播已结束'
                        : (widget.isMine
                            ? '等待推流…\n请用 OBS/ffmpeg 向下方 RTMP 地址推流\n(画面将在推流开始后自动出现)'
                            : '主播尚未推流'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white38, height: 1.8),
                  ),
                  // 阶段 8d:回放生成中提示(仅在仍在轮询等待时显示)
                  if (room.status == 'ended' && _replayPolls <= _maxReplayPolls) ...[
                    const SizedBox(height: 12),
                    const Text(
                      '回放生成中,稍后自动播放…',
                      style: TextStyle(color: Colors.white24, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
          // 底部区域:主播面板 / 弹幕列表 / 弹幕输入框 / 操作栏
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isMine) _AnchorPanel(room: room, onCopy: _copy),
                if (_chats.isNotEmpty)
                  _ChatList(chats: _chats, scrollController: _chatScroll),
                _ChatInputBar(
                  controller: _chatInput,
                  enabled: room.status == 'living' && !_chatEnded,
                  onSend: _sendChat,
                ),
                const SizedBox(height: 10),
                Row(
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
                    else ...[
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
                      const SizedBox(width: 8),
                      // 礼物(阶段 6c):主播不能给自己送,仅观众可见
                      IconButton(
                        onPressed: _openGiftPanel,
                        icon: const Icon(Icons.card_giftcard, color: Colors.white),
                        tooltip: '送礼物',
                        style: IconButton.styleFrom(backgroundColor: Colors.white12),
                      ),
                    ],
                  ],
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

/// 主播面板:推流状态 + RTMP 地址/串流密钥(一键复制)。
class _AnchorPanel extends StatelessWidget {
  const _AnchorPanel({required this.room, required this.onCopy});

  final LiveRoom room;
  final void Function(String text) onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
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
            onCopy: () => onCopy(room.rtmpUrl ?? ''),
          ),
          _StreamRow(
            label: '串流密钥',
            value: room.streamKey ?? '-',
            onCopy: () => onCopy(room.streamKey ?? ''),
          ),
        ],
      ),
    );
  }
}

/// 弹幕列表:半透明气泡,自动滚到底部(最近 100 条)。
class _ChatList extends StatelessWidget {
  const _ChatList({required this.chats, required this.scrollController});

  final List<LiveChatMessage> chats;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 150,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListView.builder(
        controller: scrollController,
        padding: EdgeInsets.zero,
        itemCount: chats.length,
        itemBuilder: (context, i) {
          final m = chats[i];
          // 礼物弹幕(阶段 6c):渐变底色 + 图标 + 名称 xN
          if (m.isGift) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xCC7C4DFF), Color(0xCCFF4081)],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${m.nickname} ',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextSpan(
                          text: '送出 ${m.giftIcon} ${m.giftName} x${m.giftCount}',
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black45,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${m.nickname}: ',
                        style: const TextStyle(
                          color: Colors.cyanAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextSpan(text: m.content, style: const TextStyle(color: Colors.white, fontSize: 13)),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 弹幕输入框(直播已结束或服务端不可达时禁用)。
class _ChatInputBar extends StatelessWidget {
  const _ChatInputBar({required this.controller, required this.enabled, required this.onSend});

  final TextEditingController controller;
  final bool enabled;
  final Future<void> Function() onSend;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            enabled: enabled,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              hintText: enabled ? '说点什么…' : '直播已结束',
              hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
              filled: true,
              fillColor: Colors.black45,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
            ),
            onSubmitted: (_) {
              if (enabled) onSend();
            },
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: enabled ? onSend : null,
          icon: const Icon(Icons.send, color: Colors.white, size: 18),
          style: IconButton.styleFrom(backgroundColor: AppColors.secondary),
        ),
      ],
    );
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

/// 礼物面板(阶段 6c):礼物网格 + 数量选择 + 余额/充值 + 发送。
/// 余额由面板自管理:充值/发送回调返回新余额时刷新(模态框内容不随父级重建)。
class _GiftPanel extends StatefulWidget {
  const _GiftPanel({
    required this.gifts,
    required this.wallet,
    required this.onRecharge,
    required this.onSend,
  });

  final List<Gift> gifts;
  final int wallet;

  /// 充值(演示);返回新余额,失败抛异常。
  final Future<int> Function() onRecharge;

  /// 发送礼物;成功返回新余额,失败返回 null(提示由调用方弹出)。
  final Future<int?> Function(Gift gift, int count) onSend;

  @override
  State<_GiftPanel> createState() => _GiftPanelState();
}

class _GiftPanelState extends State<_GiftPanel> {
  Gift? _selected;
  int _count = 1;
  late int _wallet = widget.wallet;
  bool _busy = false;
  bool _recharging = false;

  Future<void> _recharge() async {
    if (_recharging) return;
    setState(() => _recharging = true);
    try {
      final balance = await widget.onRecharge();
      if (mounted) setState(() => _wallet = balance);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _recharging = false);
    }
  }

  Future<void> _send() async {
    final gift = _selected;
    if (gift == null || _busy) return;
    setState(() => _busy = true);
    final balance = await widget.onSend(gift, _count);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (balance != null) _wallet = balance;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final total = selected == null ? 0 : selected.coinPrice * _count;
    final affordable = selected != null && _wallet >= total;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 头部:标题 + 余额 + 充值(演示)
            Row(
              children: [
                const Text(
                  '送礼物',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '余额 $_wallet 🪙',
                    style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _recharging ? null : _recharge,
                  child: Text(_recharging ? '充值中…' : '充值 +500'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // 礼物网格
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 0.82,
              ),
              itemCount: widget.gifts.length,
              itemBuilder: (context, i) {
                final g = widget.gifts[i];
                final isSelected = selected?.id == g.id;
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _selected = g),
                  child: Container(
                    decoration: BoxDecoration(
                      color: isSelected ? Colors.white12 : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected ? Colors.pinkAccent : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(g.icon, style: const TextStyle(fontSize: 26)),
                        const SizedBox(height: 2),
                        Text(
                          g.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                        Text(
                          '${g.coinPrice} 🪙',
                          style: const TextStyle(color: Colors.amberAccent, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            // 数量 + 发送
            Row(
              children: [
                IconButton(
                  onPressed: _count > 1 ? () => setState(() => _count--) : null,
                  icon: const Icon(Icons.remove_circle_outline, color: Colors.white70),
                ),
                SizedBox(
                  width: 32,
                  child: Text(
                    'x$_count',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  onPressed: _count < 99 ? () => setState(() => _count++) : null,
                  icon: const Icon(Icons.add_circle_outline, color: Colors.white70),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: (affordable && !_busy) ? _send : null,
                  style: FilledButton.styleFrom(backgroundColor: Colors.pinkAccent),
                  child: Text(
                    selected == null
                        ? '请选择礼物'
                        : (_wallet < total ? '余额不足' : '送出 x$_count · $total 🪙'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 直播回放播放器(阶段 8d):播放下播后服务端录制生成的 MP4。
///
/// 复用 video_player(与主视频详情页一致,跨平台含 Web),默认循环播放;
/// [replayUrl] 为相对路径(/media/replays/{id}.mp4),播放时拼 [AppConfig.apiBaseUrl]。
class _ReplayPlayer extends StatefulWidget {
  const _ReplayPlayer({required this.replayUrl});

  final String replayUrl;

  @override
  State<_ReplayPlayer> createState() => _ReplayPlayerState();
}

class _ReplayPlayerState extends State<_ReplayPlayer> {
  VideoPlayerController? _controller;
  bool _initializing = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    var url = widget.replayUrl;
    if (url.startsWith('/')) url = '${AppConfig.apiBaseUrl}$url';
    try {
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      await controller.initialize();
      await controller.setVolume(1.0);
      await controller.setLooping(true); // 回放循环播放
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
        _error = '回放加载失败';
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
            Text('回放加载中…', style: TextStyle(color: Colors.white54)),
          ],
        ),
      );
    }
    if (_error != null || _controller == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.replay_circle_filled_outlined, size: 64, color: Colors.white24),
            const SizedBox(height: 12),
            Text(_error ?? '无法播放', style: const TextStyle(color: Colors.white54)),
          ],
        ),
      );
    }
    final controller = _controller!;
    final ratio = controller.value.aspectRatio > 0 ? controller.value.aspectRatio : 16 / 9;
    return Stack(
      alignment: Alignment.center,
      children: [
        Center(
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
              child: controller.value.isInitialized
                  ? VideoPlayer(controller)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
        // 回放角标(阶段 8d):区别于实时直播
        Positioned(
          left: 12,
          top: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.replay_circle_filled, size: 14, color: Colors.white70),
                SizedBox(width: 4),
                Text(
                  '回放',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}