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
          if (!_isSelf(user.id))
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
              ],
            ),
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