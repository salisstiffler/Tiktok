import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/feed_repository.dart';

/// 视频详情页(全屏播放 + 互动栏 + 评论),供搜索结果/个人主页/分享链接进入。
class VideoPlayerPage extends ConsumerStatefulWidget {
  const VideoPlayerPage({super.key, required this.videoId});

  final String videoId;

  @override
  ConsumerState<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends ConsumerState<VideoPlayerPage> {
  VideoPlayerController? _controller;
  VideoItem? _video;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ApiClient.instance.dio.get('/videos/${widget.videoId}');
      final video = VideoItem.fromJson(response.data['data'] as Map<String, dynamic>);
      var url = video.assets.isNotEmpty ? video.preferredAsset.playlistUrl : '';
      if (url.isNotEmpty && url.startsWith('/')) url = '${AppConfig.apiBaseUrl}$url';
      if (!mounted) return;
      setState(() {
        _video = video;
        _loading = false;
      });
      if (url.isNotEmpty) {
        final controller = VideoPlayerController.networkUrl(Uri.parse(url));
        await controller.initialize();
        await controller.setVolume(1.0);
        await controller.play();
        if (!mounted) return;
        setState(() => _controller = controller);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = apiErrorText(e);
      });
    }
  }

  Future<void> _toggleLike() async {
    final video = _video;
    if (video == null) return;
    final repo = ref.read(feedRepositoryProvider);
    final newLiked = !video.isLiked;
    setState(() {
      _video = video.copyWith(
        isLiked: newLiked,
        likeCount: video.likeCount + (newLiked ? 1 : -1),
      );
    });
    try {
      if (newLiked) {
        await repo.likeVideo(video.id);
      } else {
        await repo.unlikeVideo(video.id);
      }
    } catch (_) {
      if (mounted) setState(() => _video = video);
    }
  }

  Future<void> _toggleFavorite() async {
    final video = _video;
    if (video == null) return;
    final repo = ref.read(feedRepositoryProvider);
    final newFav = !video.isFavorited;
    setState(() {
      _video = video.copyWith(
        isFavorited: newFav,
        favoriteCount: video.favoriteCount + (newFav ? 1 : -1),
      );
    });
    try {
      if (newFav) {
        await repo.favoriteVideo(video.id);
      } else {
        await repo.unfavoriteVideo(video.id);
      }
    } catch (_) {
      if (mounted) setState(() => _video = video);
    }
  }

  Future<void> _share() async {
    final video = _video;
    if (video == null) return;
    try {
      final count = await ref.read(feedRepositoryProvider).shareVideo(video.id);
      if (mounted) {
        setState(() => _video = video.copyWith(shareCount: count));
      }
    } catch (_) {}
    // 复制网页深链接(Web 端无系统分享面板,统一复制)
    final link = '${Uri.base.origin}/video/${video.id}';
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('链接已复制,快分享给好友吧')),
      );
    }
  }

  void _openComments() {
    final video = _video;
    if (video == null) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (_) => CommentsSheet(videoId: video.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, style: const TextStyle(color: Colors.white)),
              const SizedBox(height: 12),
              FilledButton.tonal(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final video = _video!;
    final controller = _controller;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (controller != null && controller.value.isInitialized)
            GestureDetector(
              onTap: () {
                if (controller.value.isPlaying) {
                  controller.pause();
                } else {
                  controller.play();
                }
                setState(() {});
              },
              child: Center(
                child: AspectRatio(
                  aspectRatio: controller.value.aspectRatio,
                  child: VideoPlayer(controller),
                ),
              ),
            )
          else if (video.coverUrl != null)
            Image.network(
              video.coverUrl!.startsWith('/')
                  ? '${AppConfig.apiBaseUrl}${video.coverUrl}'
                  : video.coverUrl!,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black),
            ),
          // 顶部返回栏
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  // 直达 #/video/:id 时路由栈只有本页,回首页而非白屏
                  onPressed: () {
                    if (Navigator.of(context).canPop()) {
                      Navigator.of(context).pop();
                    } else {
                      context.go('/');
                    }
                  },
                ),
              ),
            ),
          ),
          // 右侧互动栏
          Positioned(
            right: 12,
            bottom: 120,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: () => context.push('/user/${video.author.id}'),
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
                        video.author.nickname.isEmpty
                            ? '?'
                            : video.author.nickname.substring(0, 1),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _RailButton(
                  icon: video.isLiked ? Icons.favorite : Icons.favorite_border,
                  iconColor: video.isLiked ? AppColors.secondary : Colors.white,
                  count: video.likeCount,
                  onTap: _toggleLike,
                ),
                _RailButton(
                  icon: Icons.mode_comment_outlined,
                  count: video.commentCount,
                  onTap: _openComments,
                ),
                _RailButton(
                  icon: video.isFavorited ? Icons.star : Icons.star_border,
                  iconColor: video.isFavorited ? AppColors.primary : Colors.white,
                  count: video.favoriteCount,
                  onTap: _toggleFavorite,
                ),
                _RailButton(
                  icon: Icons.share_outlined,
                  count: video.shareCount,
                  onTap: _share,
                ),
              ],
            ),
          ),
          // 底部信息
          Positioned(
            left: 16,
            right: 84,
            bottom: 40,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '@${video.author.username}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  video.description,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ],
            ),
          ),
        ],
      ),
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

/// 评论面板(底部抽屉):评论列表 + 发表 + 点赞/删除。
/// 首页视频卡片与视频详情页共用。
class CommentsSheet extends ConsumerStatefulWidget {
  const CommentsSheet({super.key, required this.videoId});

  final String videoId;

  @override
  ConsumerState<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends ConsumerState<CommentsSheet> {
  final _inputCtrl = TextEditingController();
  List<CommentItem> _comments = [];
  String? _cursor;
  bool _loading = true;
  bool _sending = false;
  String? _myId;

  @override
  void initState() {
    super.initState();
    _load();
    _loadMyId();
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  FeedRepository get _repo => ref.read(feedRepositoryProvider);

  Future<void> _loadMyId() async {
    try {
      final response = await ApiClient.instance.dio.get('/users/me');
      if (mounted) {
        setState(() => _myId = (response.data['data']['id'] as num).toString());
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final page = await _repo.comments(widget.videoId);
      if (!mounted) return;
      setState(() {
        _comments = page.items;
        _cursor = page.nextCursor;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
  }

  Future<void> _loadMore() async {
    if (_cursor == null) return;
    try {
      final page = await _repo.comments(widget.videoId, cursor: _cursor);
      if (!mounted) return;
      setState(() {
        _comments.addAll(page.items);
        _cursor = page.nextCursor;
      });
    } catch (_) {}
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _repo.addComment(widget.videoId, text);
      _inputCtrl.clear();
      final page = await _repo.comments(widget.videoId);
      if (!mounted) return;
      setState(() {
        _comments = page.items;
        _cursor = page.nextCursor;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleCommentLike(CommentItem comment) async {
    try {
      final count = await _repo.likeComment(comment.id);
      if (!mounted) return;
      setState(() {
        _comments = [
          for (final c in _comments)
            if (c.id == comment.id)
              CommentItem(
                id: c.id,
                videoId: c.videoId,
                author: c.author,
                parentId: c.parentId,
                content: c.content,
                likeCount: count,
                replyCount: c.replyCount,
                createdAt: c.createdAt,
              )
            else
              c,
        ];
      });
    } catch (_) {}
  }

  Future<void> _delete(CommentItem comment) async {
    try {
      await _repo.deleteComment(comment.id);
      if (!mounted) return;
      setState(() => _comments = _comments.where((c) => c.id != comment.id).toList());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.7;
    return SizedBox(
      height: maxHeight,
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('评论', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _comments.isEmpty
                    ? const Center(
                        child: Text(
                          '还没有评论,抢沙发~',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: _comments.length + (_cursor != null ? 1 : 0),
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          if (i >= _comments.length) {
                            return TextButton(
                              onPressed: _loadMore,
                              child: const Text('加载更多'),
                            );
                          }
                          final c = _comments[i];
                          final mine = c.author.id == _myId;
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Container(
                              width: 36,
                              height: 36,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(
                                  colors: [AppColors.primary, AppColors.secondary],
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  c.author.nickname.isEmpty
                                      ? '?'
                                      : c.author.nickname.substring(0, 1),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            title: Text(
                              c.author.nickname,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c.content),
                                const SizedBox(height: 4),
                                Text(
                                  formatRelativeTime(c.createdAt),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (mine)
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18),
                                    onPressed: () => _delete(c),
                                  ),
                                InkWell(
                                  onTap: () => _toggleCommentLike(c),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.favorite_border, size: 18),
                                      Text(
                                        c.likeCount > 0 ? '${c.likeCount}' : '',
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
          // 输入栏
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      decoration: const InputDecoration(
                        hintText: '说点什么…',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}