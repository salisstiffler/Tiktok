import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/message_repository.dart';
import '../../data/repositories/user_repository.dart';

/// 他人主页(阶段 3/5):资料 + 作品网格 + 关注/取关 + 私信入口。
class UserProfilePage extends ConsumerStatefulWidget {
  const UserProfilePage({super.key, required this.userId});

  final String userId;

  @override
  ConsumerState<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends ConsumerState<UserProfilePage> {
  User? _user;
  List<VideoItem> _videos = [];
  bool _loading = true;
  bool _videosLoading = true;
  String? _error;
  bool _following = false;
  bool _followBusy = false;
  bool _blocked = false;
  bool _blockedByMe = false;
  bool _blockedMe = false;
  bool _blockBusy = false;
  String? _myId;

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
      final user = await ref.read(userRepositoryProvider).getUser(widget.userId);
      if (!mounted) return;
      setState(() {
        _user = user;
        _following = user.isFollowed;
        _blocked = user.isBlocked;
        _blockedByMe = user.blockedByMe;
        _blockedMe = user.blockedMe;
        _loading = false;
      });
      // 本人 id 用于隐藏关注/私信按钮
      try {
        final me = await ref.read(authRepositoryProvider).me();
        if (mounted) setState(() => _myId = me.id);
      } catch (_) {}
      final page = await ref.read(userRepositoryProvider).userVideos(widget.userId);
      if (!mounted) return;
      setState(() {
        _videos = page.items;
        _videosLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _videosLoading = false;
        _error = apiErrorText(e);
      });
    }
  }

  Future<void> _toggleFollow() async {
    final user = _user;
    if (user == null || _followBusy) return;
    setState(() => _followBusy = true);
    final newFollowing = !_following;
    setState(() {
      _following = newFollowing;
      _user = User(
        id: user.id,
        username: user.username,
        nickname: user.nickname,
        avatarUrl: user.avatarUrl,
        bio: user.bio,
        followerCount: user.followerCount + (newFollowing ? 1 : -1),
        followingCount: user.followingCount,
        isFollowed: newFollowing,
        isBlocked: user.isBlocked,
      );
    });
    try {
      final repo = ref.read(userRepositoryProvider);
      if (newFollowing) {
        await repo.follow(user.id);
      } else {
        await repo.unfollow(user.id);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _following = !newFollowing;
          _user = user;
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

  /// 拉黑/解除拉黑(阶段 7b):解除后刷新页面恢复可见性。
  Future<void> _toggleUserBlock() async {
    final user = _user;
    if (user == null || _blockBusy) return;
    final unblocking = _blocked;
    if (!unblocking) {
      // 拉黑需要二次确认
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('拉黑 @${user.username}?'),
          content: const Text(
            '拉黑后对方将看不到你的作品,双方不能再私信。你可以在「我的-拉黑的用户」中解除。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('拉黑'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _blockBusy = true);
    try {
      final repo = ref.read(userRepositoryProvider);
      if (unblocking) {
        await repo.unblock(user.id);
      } else {
        await repo.block(user.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(unblocking ? '已解除拉黑' : '已拉黑该用户')),
      );
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _blockBusy = false);
    }
  }

  /// 发私信:创建/复用会话后进入聊天页(阶段 5)。
  Future<void> _openChat() async {
    try {
      final conv = await ref.read(messageRepositoryProvider).openConversation(widget.userId);
      if (!mounted) return;
      context.push('/chat/${conv.id}');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null || _user == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error ?? '用户不存在'),
              const SizedBox(height: 12),
              FilledButton.tonal(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final user = _user!;

    return Scaffold(
      appBar: AppBar(title: Text('@${user.username}')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [AppColors.primary, AppColors.secondary],
                  ),
                ),
                child: Center(
                  child: Text(
                    user.nickname.isEmpty ? '?' : user.nickname.substring(0, 1),
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.nickname,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '@${user.username}',
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (user.bio.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(user.bio, style: const TextStyle(height: 1.5)),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              _Stat(label: '关注', count: user.followingCount),
              _Stat(label: '粉丝', count: user.followerCount),
              _Stat(label: '获赞', count: 0),
            ],
          ),
          const SizedBox(height: 20),
          if (!_isSelf(user.id)) ...[
            if (_blocked) ...[
              // 拉黑横幅(阶段 7b;阶段 7c 按方向区分文案):隐藏关注/私信
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.secondary),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.block, size: 18, color: AppColors.secondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _blockedByMe
                                ? '你已拉黑该用户,对方内容与私信不可用'
                                : (_blockedMe ? '对方已拉黑你,无法关注或私信该用户' : '内容不可见'),
                            style: const TextStyle(color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                    if (_blockedByMe) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton(
                          onPressed: _blockBusy ? null : _toggleUserBlock,
                          child: const Text('解除拉黑'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _followBusy ? null : _toggleFollow,
                      style: FilledButton.styleFrom(
                        backgroundColor: _following
                            ? AppColors.surface
                            : AppColors.primary,
                        foregroundColor: _following
                            ? AppColors.textPrimary
                            : Colors.white,
                      ),
                      child: Text(_following ? '已关注' : '关注'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _openChat,
                      icon: const Icon(Icons.chat_bubble_outline, size: 18),
                      label: const Text('私信'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.secondary,
                        side: const BorderSide(color: AppColors.secondary),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '拉黑',
                    onPressed: _blockBusy ? null : _toggleUserBlock,
                    icon: const Icon(Icons.block, size: 20),
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
          ],
          const SizedBox(height: 24),
          const Text(
            '作品',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          if (_videosLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_videos.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text(
                  '还没有发布作品',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                childAspectRatio: 9 / 13,
              ),
              itemCount: _videos.length,
              itemBuilder: (context, i) => _ProfileVideoTile(video: _videos[i]),
            ),
        ],
      ),
    );
  }

  /// 是否本人主页(与本地登录用户 id 比较)。
  bool _isSelf(String userId) => _myId != null && _myId == userId;
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            formatCount(count),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}

class _ProfileVideoTile extends StatelessWidget {
  const _ProfileVideoTile({required this.video});

  final VideoItem video;

  @override
  Widget build(BuildContext context) {
    final cover = video.coverUrl;
    final url = cover == null
        ? null
        : cover.startsWith('/')
            ? '${AppConfig.apiBaseUrl}$cover'
            : cover;
    return GestureDetector(
      onTap: () => context.push('/video/${video.id}'),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url != null)
              CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                placeholder: (_, __) => const ColoredBox(color: AppColors.surface),
                errorWidget: (_, __, ___) => Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF101828), Color(0xFF0B3B3C)],
                    ),
                  ),
                  child: const Icon(Icons.movie_outlined, color: AppColors.textSecondary),
                ),
              )
            else
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF101828), Color(0xFF0B3B3C)],
                  ),
                ),
                child: const Icon(Icons.movie_outlined, color: AppColors.textSecondary),
              ),
            Positioned(
              left: 6,
              bottom: 6,
              child: Row(
                children: [
                  const Icon(Icons.play_arrow, size: 14, color: Colors.white),
                  const SizedBox(width: 2),
                  Text(
                    formatCount(video.likeCount),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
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