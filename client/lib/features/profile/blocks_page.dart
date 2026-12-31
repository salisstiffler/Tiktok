import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';
import '../../data/repositories/user_repository.dart';

/// 拉黑管理(阶段 7b;7c 双列表):「我拉黑的」可解除,「拉黑我的」只读。
class BlocksPage extends ConsumerStatefulWidget {
  const BlocksPage({super.key});

  @override
  ConsumerState<BlocksPage> createState() => _BlocksPageState();
}

class _BlocksPageState extends ConsumerState<BlocksPage> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final _ListState _byMe;
  late final _ListState _byThem;

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _byMe = _ListState(ref, byMe: true, onChanged: _rebuild);
    _byThem = _ListState(ref, byMe: false, onChanged: _rebuild);
    _byMe.load();
    _byThem.load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('拉黑的用户'),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: '我拉黑的(${_byMe.users.length})'),
            Tab(text: '拉黑我的(${_byThem.users.length})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _UserList(state: _byMe, showUnblock: true),
          _UserList(state: _byThem, showUnblock: false),
        ],
      ),
    );
  }
}

/// 单个列表的分页状态。
class _ListState {
  _ListState(this.ref, {required this.byMe, required this.onChanged});

  final WidgetRef ref;
  final bool byMe;
  final VoidCallback onChanged;
  final List<User> users = [];
  String? cursor;
  bool loading = true;
  bool loadingMore = false;
  String? error;
  final Set<String> busy = {};

  Future<void> load() async {
    loading = true;
    error = null;
    onChanged();
    try {
      final repo = ref.read(userRepositoryProvider);
      final page = byMe
          ? await repo.listBlocked(limit: 20)
          : await repo.listBlockedMe(limit: 20);
      users
        ..clear()
        ..addAll(page.items);
      cursor = page.nextCursor;
    } catch (e) {
      error = apiErrorText(e);
    }
    loading = false;
    onChanged();
  }

  Future<void> loadMore() async {
    if (loadingMore || cursor == null) return;
    loadingMore = true;
    onChanged();
    try {
      final repo = ref.read(userRepositoryProvider);
      final page = byMe
          ? await repo.listBlocked(cursor: cursor)
          : await repo.listBlockedMe(cursor: cursor);
      users.addAll(page.items);
      cursor = page.nextCursor;
    } catch (_) {
      // 加载更多失败静默,用户可再点重试
    }
    loadingMore = false;
    onChanged();
  }

  Future<void> unblock(String userId) async {
    busy.add(userId);
    onChanged();
    try {
      await ref.read(userRepositoryProvider).unblock(userId);
      users.removeWhere((u) => u.id == userId);
    } finally {
      busy.remove(userId);
      onChanged();
    }
  }
}

class _UserList extends StatelessWidget {
  const _UserList({required this.state, required this.showUnblock});

  final _ListState state;
  final bool showUnblock;

  @override
  Widget build(BuildContext context) {
    if (state.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(state.error!),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: state.load, child: const Text('重试')),
          ],
        ),
      );
    }
    if (state.users.isEmpty) {
      return Center(
        child: Text(
          state.byMe ? '没有拉黑任何用户' : '没有人拉黑你',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: state.users.length + (state.cursor != null ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        if (i == state.users.length) {
          return Center(
            child: state.loadingMore
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(),
                  )
                : TextButton(onPressed: state.loadMore, child: const Text('加载更多')),
          );
        }
        return _UserTile(state: state, user: state.users[i], showUnblock: showUnblock);
      },
    );
  }
}

class _UserTile extends StatelessWidget {
  const _UserTile({required this.state, required this.user, required this.showUnblock});

  final _ListState state;
  final User user;
  final bool showUnblock;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: () {
              final id = user.id;
              context.push('/user/$id');
            },
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.primary,
                  child: Text(
                    user.nickname.isEmpty ? '?' : user.nickname.substring(0, 1),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.nickname,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '@${user.username}',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Spacer(),
          if (showUnblock)
            OutlinedButton(
              onPressed: state.busy.contains(user.id)
                  ? null
                  : () => _unblock(context),
              child: Text(state.busy.contains(user.id) ? '解除中…' : '解除拉黑'),
            )
          else
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.block, size: 18, color: AppColors.textSecondary),
            ),
        ],
      ),
    );
  }

  Future<void> _unblock(BuildContext context) async {
    try {
      await state.unblock(user.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已解除对 @${user.username} 的拉黑')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
  }
}