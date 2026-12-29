import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/search_repository.dart';

/// 发现页(阶段 4):搜索(视频/用户)+ 联想 + 热门话题 + 直播入口。
class DiscoverPage extends ConsumerStatefulWidget {
  const DiscoverPage({super.key});

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends ConsumerState<DiscoverPage> with SingleTickerProviderStateMixin {
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  TabController? _tabController;

  bool _resultMode = false;
  List<VideoItem> _videos = [];
  List<User> _users = [];
  List<HashtagItem> _tags = [];
  bool _videosLoading = false;
  bool _usersLoading = false;
  bool _tagsLoading = true;
  String? _tagsError;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadTags();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    _tabController?.dispose();
    super.dispose();
  }

  SearchRepository get _repo => ref.read(searchRepositoryProvider);

  /// 热门话题(失败时降级为空态,不阻塞页面)。
  Future<void> _loadTags() async {
    setState(() {
      _tagsLoading = true;
      _tagsError = null;
    });
    try {
      final tags = await _repo.popularTags(limit: 20);
      if (!mounted) return;
      setState(() {
        _tags = tags;
        _tagsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _tagsLoading = false;
        _tagsError = apiErrorText(e);
      });
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      final q = value.trim();
      if (q.isEmpty) {
        if (_resultMode && mounted) setState(() => _resultMode = false);
        return;
      }
      _search(q);
    });
  }

  Future<void> _search(String q) async {
    if (!mounted) return;
    setState(() {
      _resultMode = true;
      _videosLoading = true;
      _usersLoading = true;
      _videos = [];
      _users = [];
    });
    // 视频与用户并行拉取,各自独立失败。
    _repo.searchVideos(q).then((page) {
      if (!mounted) return;
      setState(() {
        _videos = page.items;
        _videosLoading = false;
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() => _videosLoading = false);
    });
    _repo.searchUsers(q).then((users) {
      if (!mounted) return;
      setState(() {
        _users = users;
        _usersLoading = false;
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() => _usersLoading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: _onQueryChanged,
                    onSubmitted: (v) {
                      _debounce?.cancel();
                      final q = v.trim();
                      if (q.isNotEmpty) _search(q);
                    },
                    style: const TextStyle(color: AppColors.textPrimary),
                    decoration: InputDecoration(
                      hintText: '搜索视频、用户或话题',
                      hintStyle: const TextStyle(color: AppColors.textSecondary),
                      prefixIcon: const Icon(Icons.search, color: AppColors.textSecondary),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, color: AppColors.textSecondary),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _resultMode = false);
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: AppColors.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // 直播入口(阶段 6)
                Tooltip(
                  message: '直播',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => context.push('/live'),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.sensors, color: AppColors.primary),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _resultMode ? _buildResults() : _buildDiscoverHome(),
          ),
        ],
      ),
    );
  }

  // ---------- 搜索结果 ----------

  Widget _buildResults() {
    return Column(
      children: [
        TabBar(
          controller: _tabController,
          labelColor: AppColors.textPrimary,
          unselectedLabelColor: AppColors.textSecondary,
          indicatorColor: AppColors.primary,
          tabs: const [
            Tab(text: '视频'),
            Tab(text: '用户'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [_buildVideoResults(), _buildUserResults()],
          ),
        ),
      ],
    );
  }

  Widget _buildVideoResults() {
    if (_videosLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_videos.isEmpty) {
      return const Center(
        child: Text(
          '没有找到相关视频',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        childAspectRatio: 9 / 14,
      ),
      itemCount: _videos.length,
      itemBuilder: (context, i) => _VideoTile(video: _videos[i]),
    );
  }

  Widget _buildUserResults() {
    if (_usersLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_users.isEmpty) {
      return const Center(
        child: Text(
          '没有找到相关用户',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _users.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) => ListTile(
        leading: _Avatar(user: _users[i]),
        title: Text(_users[i].nickname),
        subtitle: Text('@${_users[i].username}'),
        trailing: const Icon(Icons.chevron_right, color: AppColors.textSecondary),
        onTap: () => context.push('/user/${_users[i].id}'),
      ),
    );
  }

  // ---------- 发现首页(热门话题) ----------

  Widget _buildDiscoverHome() {
    return RefreshIndicator(
      onRefresh: _loadTags,
      child: CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                '热门话题',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          if (_tagsLoading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_tagsError != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_tagsError!, style: const TextStyle(color: AppColors.textSecondary)),
                    const SizedBox(height: 12),
                    FilledButton.tonal(onPressed: _loadTags, child: const Text('重试')),
                  ],
                ),
              ),
            )
          else if (_tags.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  '暂无热门话题\n发布视频时带上 #话题 即可参与',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary, height: 1.8),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 2.4,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _TopicCard(
                    tag: _tags[i].tag,
                    videoCount: _tags[i].videoCount,
                  ),
                  childCount: _tags.length,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 搜索/话题页视频格子:封面 + 点赞数,点击进入播放页。
class _VideoTile extends StatelessWidget {
  const _VideoTile({required this.video});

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
        borderRadius: BorderRadius.circular(8),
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

class _Avatar extends StatelessWidget {
  const _Avatar({required this.user});

  final User user;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [AppColors.primary, AppColors.secondary]),
      ),
      child: Center(
        child: Text(
          user.nickname.isEmpty ? '?' : user.nickname.substring(0, 1),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
      ),
    );
  }
}

class _TopicCard extends StatelessWidget {
  const _TopicCard({required this.tag, required this.videoCount});

  final String tag;
  final int videoCount;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => context.push('/hashtag/${Uri.encodeComponent(tag)}'),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '#$tag',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              '${formatCount(videoCount)} 个视频',
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}