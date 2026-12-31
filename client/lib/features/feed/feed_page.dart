import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../core/apm/apm.dart';
import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/feed_repository.dart';
import '../video/video_player_page.dart';

/// 取昵称首字符作头像占位。
String _initial(String name) => name.isEmpty ? '?' : name.substring(0, 1);

/// 推荐流:垂直全屏 PageView + 游标分页 + 点赞/收藏。
class FeedPage extends ConsumerStatefulWidget {
  const FeedPage({super.key});

  @override
  ConsumerState<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends ConsumerState<FeedPage> {
  final _pageController = PageController();

  List<VideoItem> _items = [];
  String? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  /// 阶段 8c:待上报的观看事件(翻页/离开页面时批量 flush)。
  final List<Map<String, Object?>> _pendingEvents = [];
  Timer? _flushTimer;

  @override
  void initState() {
    super.initState();
    _loadFirstPage();
    // 兜底:每 30s flush 一次,防止用户长时间停在一页不翻页导致埋点丢失。
    _flushTimer = Timer.periodic(const Duration(seconds: 30), (_) => _flushEvents());
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _flushEvents();
    _pageController.dispose();
    super.dispose();
  }

  FeedRepository get _repo => ref.read(feedRepositoryProvider);

  /// 记录一条观看事件(由 _VideoCard 在离开时回调)。
  void _onWatched(String videoId, String type) {
    _pendingEvents.add({'videoId': videoId, 'type': type});
  }

  void _flushEvents() {
    if (_pendingEvents.isEmpty) return;
    final batch = List<Map<String, Object?>>.from(_pendingEvents);
    _pendingEvents.clear();
    _repo.reportEvents(batch); // 内部静默失败
  }

  Future<void> _loadFirstPage() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _repo.forYou();
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _cursor = page.nextCursor;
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

  Future<void> _loadMore() async {
    if (_loadingMore || _cursor == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _repo.forYou(cursor: _cursor);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _cursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _toggleLike(int index) async {
    final item = _items[index];
    final newLiked = !item.isLiked;
    // 乐观更新:先改 UI,失败回滚。
    setState(() {
      _items[index] = item.copyWith(
        isLiked: newLiked,
        likeCount: item.likeCount + (newLiked ? 1 : -1),
      );
    });
    try {
      if (newLiked) {
        await _repo.likeVideo(item.id);
      } else {
        await _repo.unlikeVideo(item.id);
      }
    } catch (_) {
      if (mounted) setState(() => _items[index] = item);
    }
  }

  Future<void> _toggleFavorite(int index) async {
    final item = _items[index];
    final newFav = !item.isFavorited;
    setState(() {
      _items[index] = item.copyWith(
        isFavorited: newFav,
        favoriteCount: item.favoriteCount + (newFav ? 1 : -1),
      );
    });
    try {
      if (newFav) {
        await _repo.favoriteVideo(item.id);
      } else {
        await _repo.unfavoriteVideo(item.id);
      }
    } catch (_) {
      if (mounted) setState(() => _items[index] = item);
    }
  }

  /// 分享(阶段 3):计数 +1 并复制深链接。
  Future<void> _share(VideoItem item) async {
    final index = _items.indexWhere((v) => v.id == item.id);
    try {
      final count = await _repo.shareVideo(item.id);
      if (mounted && index >= 0) {
        setState(() => _items[index] = item.copyWith(shareCount: count));
      }
    } catch (_) {}
    await Clipboard.setData(
      ClipboardData(text: '${Uri.base.origin}/video/${item.id}'),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('链接已复制,快分享给好友吧')),
      );
    }
  }

  /// 打开评论面板(阶段 3)。
  void _openComments(VideoItem item) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (_) => CommentsSheet(videoId: item.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return _FeedErrorView(message: _error!, onRetry: _loadFirstPage);
    }
    if (_items.isEmpty) {
      return const _FeedEmptyView();
    }
    return PageView.builder(
      controller: _pageController,
      scrollDirection: Axis.vertical,
      // 末尾 +1 页作为“加载更多”占位。
      itemCount: _items.length + 1,
      onPageChanged: (i) {
        _flushEvents(); // 阶段 8c:翻页即 flush 埋点
        if (i >= _items.length - 1) _loadMore();
      },
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return _loadingMore
              ? const Center(child: CircularProgressIndicator())
              : const Center(
                  child: Text(
                    '已经到底啦',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                );
        }
        return _VideoCard(
          key: ValueKey(_items[index].id),
          item: _items[index],
          onLike: () => _toggleLike(index),
          onFavorite: () => _toggleFavorite(index),
          onComment: () => _openComments(_items[index]),
          onShare: () => _share(_items[index]),
          onAuthorTap: () => context.push('/user/${_items[index].author.id}'),
          onWatched: (videoId, type) => _onWatched(videoId, type),
        );
      },
    );
  }
}

/// 单条视频页:自持播放器生命周期(进入创建/离开销毁)。
/// 阶段 8c:记录实际观看(进度/停留时长),离开时回调 onWatched 上报埋点。
class _VideoCard extends StatefulWidget {
  const _VideoCard({
    super.key,
    required this.item,
    required this.onLike,
    required this.onFavorite,
    required this.onComment,
    required this.onShare,
    required this.onAuthorTap,
    required this.onWatched,
  });

  final VideoItem item;
  final VoidCallback onLike;
  final VoidCallback onFavorite;
  final VoidCallback onComment;
  final VoidCallback onShare;
  final VoidCallback onAuthorTap;
  final void Function(String videoId, String type) onWatched;

  @override
  State<_VideoCard> createState() => _VideoCardState();
}

class _VideoCardState extends State<_VideoCard> {
  VideoPlayerController? _controller;

  /// 阶段 8e(首帧/弱网):加载失败标记(驱动重试 UI)与无资产标记(演示数据)。
  bool _loadFailed = false;
  bool _noAsset = false;

  /// 阶段 8c:观看追踪。
  DateTime? _watchStart;
  double _maxProgress = 0;
  bool _reported = false;
  Timer? _trackTimer;

  /// APM 卡顿检测:isBuffering false→true 记起点,true→false 算时长上报。
  bool _buffering = false;
  DateTime? _stallStart;

  void _onPlaybackStateChanged() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final buffering = c.value.isBuffering;
    if (buffering && !_buffering) {
      _buffering = true;
      _stallStart = DateTime.now();
    } else if (!buffering && _buffering) {
      _buffering = false;
      final start = _stallStart;
      _stallStart = null;
      if (start != null) {
        final ms = DateTime.now().difference(start).inMilliseconds;
        if (ms > 0) Apm.markStall(widget.item.id, ms); // APM 卡顿时长
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    final url = _playbackUrl(widget.item);
    if (url == null) {
      // 演示数据无资产/服务未起:占位封面,不给重试。
      if (mounted) setState(() => _noAsset = true);
      return;
    }
    setState(() => _loadFailed = false);
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    final stopwatch = Stopwatch()..start(); // APM:首帧计时(拉流 + 解码就绪)
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      controller.setLooping(true);
      await controller.play();
      setState(() => _controller = controller);
      controller.addListener(_onPlaybackStateChanged); // APM 卡顿检测
      _watchStart = DateTime.now();
      stopwatch.stop();
      Apm.markFirstFrame(widget.item.id, stopwatch.elapsedMilliseconds); // APM 首帧时延
      // 每 2s 采样一次最大播放进度(用于判定 view/finish)。
      _trackTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        final c = _controller;
        if (c == null || !c.value.isInitialized) return;
        final duration = c.value.duration.inMilliseconds;
        if (duration <= 0) return;
        final p = c.value.position.inMilliseconds / duration;
        if (p > _maxProgress) _maxProgress = p;
      });
    } catch (_) {
      // 弱网/播放源不可用(8e):不再静默吞掉,显示可点重试。
      await controller.dispose();
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  @override
  void dispose() {
    _trackTimer?.cancel();
    _reportWatch();
    _controller?.dispose();
    super.dispose();
  }

  /// 上报观看事件:进度 ≥80% → finish;停留 ≥3s → view;过短不计。
  void _reportWatch() {
    if (_reported || _controller == null || _watchStart == null) return;
    _reported = true;
    final dwellMs = DateTime.now().difference(_watchStart!).inMilliseconds;
    final type = _maxProgress >= 0.8 ? 'finish' : (dwellMs >= 3000 ? 'view' : null);
    if (type == null) return;
    widget.onWatched(widget.item.id, type);
  }

  static String? _playbackUrl(VideoItem item) {
    if (item.assets.isEmpty) return null;
    var url = item.preferredAsset.playlistUrl;
    if (url.isEmpty) return null;
    if (!url.startsWith('http')) {
      url = '${AppConfig.apiBaseUrl}$url';
    }
    return url;
  }

  /// 阶段 8e(首帧):视频就绪前先显示封面图,避免黑屏等待。
  Widget _buildCover() {
    final cover = widget.item.coverUrl;
    if (cover == null || cover.isEmpty) return const _VideoPlaceholder();
    final url =
        cover.startsWith('http') ? cover : '${AppConfig.apiBaseUrl}$cover';
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => const _VideoPlaceholder(),
    );
  }

  /// 阶段 8e(弱网):加载失败时给出重试入口,而不是静默占位。
  Widget _buildFailureView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.white70),
          const SizedBox(height: 12),
          const Text(
            '视频加载失败,请检查网络',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _initPlayer,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('重试'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final controller = _controller;
    final playing = controller != null && controller.value.isInitialized;
    // 阶段 8e:加载中/缓冲指示(首帧连接,或播放中缓冲卡顿)。
    final showSpinner =
        !_loadFailed && !_noAsset && (!playing || controller.value.isBuffering);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (playing)
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: controller.value.size.width,
              height: controller.value.size.height,
              child: VideoPlayer(controller),
            ),
          )
        else
          _buildCover(),
        if (showSpinner)
          const Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white70,
              ),
            ),
          ),
        if (_loadFailed) _buildFailureView(),
        // 底部渐隐,保证文字可读
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 220,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0xB3000000)],
              ),
            ),
          ),
        ),
        // 右侧操作栏
        Positioned(
          right: 12,
          bottom: 110,
          child: _ActionRail(
            item: item,
            onLike: widget.onLike,
            onFavorite: widget.onFavorite,
            onComment: widget.onComment,
            onShare: widget.onShare,
            onAuthorTap: widget.onAuthorTap,
          ),
        ),
        // 底部作者与描述
        Positioned(
          left: 16,
          right: 96,
          bottom: 96,
          child: _InfoBlock(item: item, onAuthorTap: widget.onAuthorTap),
        ),
      ],
    );
  }
}

class _VideoPlaceholder extends StatelessWidget {
  const _VideoPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF101828), Color(0xFF1F2937), Color(0xFF0B3B3C)],
        ),
      ),
      child: const Center(
        child: Icon(
          Icons.play_circle_outline,
          size: 88,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}

class _ActionRail extends StatelessWidget {
  const _ActionRail({
    required this.item,
    required this.onLike,
    required this.onFavorite,
    required this.onComment,
    required this.onShare,
    required this.onAuthorTap,
  });

  final VideoItem item;
  final VoidCallback onLike;
  final VoidCallback onFavorite;
  final VoidCallback onComment;
  final VoidCallback onShare;
  final VoidCallback onAuthorTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 作者头像
        GestureDetector(
          onTap: onAuthorTap,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: [AppColors.primary, AppColors.secondary],
              ),
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            child: Center(
              child: Text(
                _initial(item.author.nickname),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _RailButton(
          icon: item.isLiked ? Icons.favorite : Icons.favorite_border,
          iconColor: item.isLiked ? AppColors.secondary : Colors.white,
          count: item.likeCount,
          onTap: onLike,
        ),
        _RailButton(
          icon: Icons.mode_comment_outlined,
          count: item.commentCount,
          onTap: onComment,
        ),
        _RailButton(
          icon: item.isFavorited ? Icons.star : Icons.star_border,
          iconColor: item.isFavorited ? AppColors.primary : Colors.white,
          count: item.favoriteCount,
          onTap: onFavorite,
        ),
        _RailButton(
          icon: Icons.share_outlined,
          count: item.shareCount,
          onTap: onShare,
        ),
      ],
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.count,
    required this.onTap,
    this.iconColor = Colors.white,
  });

  final IconData icon;
  final int count;
  final VoidCallback onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: iconColor, size: 32),
            const SizedBox(height: 4),
            Text(
              count > 0 ? formatCount(count) : '',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({required this.item, this.onAuthorTap});

  final VideoItem item;
  final VoidCallback? onAuthorTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onAuthorTap,
          child: Text(
            '@${item.author.username}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          item.description,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 14),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Icon(Icons.music_note, size: 14, color: Colors.white70),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '原声 · ${item.author.nickname}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _FeedEmptyView extends StatelessWidget {
  const _FeedEmptyView();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.movie_creation_outlined,
                size: 64, color: AppColors.textSecondary),
            SizedBox(height: 16),
            Text(
              '还没有内容',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 8),
            Text(
              '服务端设置 SEED_DEMO=true 重启可注入演示视频;\n上传发布链路将在阶段 2 接入。',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textSecondary, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedErrorView extends StatelessWidget {
  const _FeedErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 64, color: AppColors.textSecondary),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: onRetry,
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}