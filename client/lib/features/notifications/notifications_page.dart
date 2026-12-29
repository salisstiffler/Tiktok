import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/notification_repository.dart';

/// 通知中心(阶段 7):点赞/评论/关注/系统通知,支持全部已读。
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  List<NotificationItem> _items = [];
  String? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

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
      final page = await ref.read(notificationRepositoryProvider).list();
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
      final page = await ref.read(notificationRepositoryProvider).list(cursor: _cursor);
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

  Future<void> _markAllRead() async {
    try {
      await ref.read(notificationRepositoryProvider).markAllRead();
    } catch (_) {}
    _load();
  }

  /// 点击通知:标记已读 + 跳转对应目标。
  Future<void> _onTap(NotificationItem item) async {
    if (!item.read) {
      try {
        await ref.read(notificationRepositoryProvider).markRead(item.id);
      } catch (_) {}
      if (mounted) {
        setState(() {
          final i = _items.indexWhere((n) => n.id == item.id);
          if (i >= 0) {
            _items[i] = NotificationItem(
              id: item.id,
              type: item.type,
              actor: item.actor,
              targetType: item.targetType,
              targetId: item.targetId,
              videoId: item.videoId,
              content: item.content,
              read: true,
              createdAt: item.createdAt,
            );
          }
        });
      }
    }
    if (!mounted) return;
    if (item.videoId != null && item.videoId!.isNotEmpty) {
      context.push('/video/${item.videoId}');
    } else if (item.targetType == 'user' && item.targetId != null) {
      context.push('/user/${item.targetId}');
    }
  }

  String _summary(NotificationItem n) {
    switch (n.type) {
      case 'like':
        return '赞了你的视频';
      case 'comment':
        return n.content != null && n.content!.isNotEmpty ? '评论:${n.content}' : '评论了你的视频';
      case 'follow':
        return '关注了你';
      case 'favorite':
        return '收藏了你的视频';
      default:
        return n.content ?? '收到一条新通知';
    }
  }

  IconData _icon(NotificationItem n) {
    switch (n.type) {
      case 'like':
        return Icons.favorite;
      case 'comment':
        return Icons.mode_comment_outlined;
      case 'follow':
        return Icons.person_add;
      case 'favorite':
        return Icons.star;
      default:
        return Icons.notifications;
    }
  }

  Color _iconColor(NotificationItem n) {
    switch (n.type) {
      case 'like':
        return AppColors.secondary;
      case 'follow':
        return AppColors.primary;
      case 'favorite':
        return Colors.amber;
      default:
        return AppColors.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('通知'),
        actions: [
          TextButton(
            onPressed: _markAllRead,
            child: const Text('全部已读'),
          ),
        ],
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
              : _items.isEmpty
                  ? const Center(
                      child: Text(
                        '暂无通知',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    )
                  : NotificationListener<ScrollNotification>(
                      onNotification: (n) {
                        if (n.metrics.pixels >= n.metrics.maxScrollExtent - 300) {
                          _loadMore();
                        }
                        return false;
                      },
                      child: ListView.separated(
                        itemCount: _items.length + (_cursor != null ? 1 : 0),
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          if (i >= _items.length) {
                            return const Center(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: CircularProgressIndicator(),
                              ),
                            );
                          }
                          final n = _items[i];
                          return ListTile(
                            onTap: () => _onTap(n),
                            leading: Stack(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: AppColors.surface,
                                  ),
                                  child: Icon(_icon(n), color: _iconColor(n), size: 20),
                                ),
                                if (!n.read)
                                  Positioned(
                                    right: 0,
                                    top: 0,
                                    child: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: const BoxDecoration(
                                        color: AppColors.secondary,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            title: Text(
                              '${n.actor.nickname} ${_summary(n)}',
                              style: TextStyle(
                                fontWeight: n.read ? FontWeight.normal : FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              formatRelativeTime(n.createdAt),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}