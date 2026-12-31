import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/export_helper.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/user_repository.dart';

/// 我的页:当前用户资料 + 编辑资料 + 真实作品网格 + 退出登录。
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  User? _user;
  List<VideoItem> _videos = [];
  bool _loading = true;
  bool _videosLoading = true;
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
      final user = await ref.read(authRepositoryProvider).me();
      if (!mounted) return;
      setState(() {
        _user = user;
        _loading = false;
      });
      final page = await ref.read(userRepositoryProvider).userVideos(user.id);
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

  /// 编辑资料对话框(昵称/简介),成功后刷新页面数据。
  Future<void> _editProfile(User user) async {
    final nickCtrl = TextEditingController(text: user.nickname);
    final bioCtrl = TextEditingController(text: user.bio);
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('编辑资料'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nickCtrl,
              decoration: const InputDecoration(labelText: '昵称'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: bioCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: '简介'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, (nickCtrl.text.trim(), bioCtrl.text.trim())),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result == null) return;
    final (nickname, bio) = result;
    try {
      final updated = await ref
          .read(userRepositoryProvider)
          .updateMe(nickname: nickname, bio: bio);
      if (!mounted) return;
      setState(() => _user = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('资料已更新')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    }
  }

  Future<void> _logout() async {
    try {
      await ref.read(authRepositoryProvider).logout();
    } catch (_) {
      // 服务端登出失败不阻塞本地清理
    }
    if (!mounted) return;
    // afterLogout 触发 redirect 自动回登录页
    ref.read(sessionControllerProvider.notifier).afterLogout();
  }

  /// 数据导出(阶段 7e):拉取个人信息 JSON,Web 直接下载,其他平台存应用目录。
  Future<void> _exportData(User user) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('正在导出…')));
    try {
      final json = await ref.read(userRepositoryProvider).exportMyData();
      final ts = DateTime.now().toIso8601String().split('.').first.replaceAll(':', '-');
      final filename = 'ripple-export-${user.username}-$ts.json';
      final path = await saveExportFile(filename, json);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(path == null ? '导出已开始下载' : '已导出到:$path')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(e))));
    }
  }

  /// 青少年模式(阶段 7f):开启需设置 4 位 PIN(二次确认);关闭需输入 PIN。
  Future<void> _teenMode(User user) async {
    final enabling = !user.teenMode;
    final pinCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(enabling ? '开启青少年模式' : '关闭青少年模式'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (enabling)
              const Text('开启后将限制:发送礼物、发送私信、开播。\n请设置 4 位数字密码(关闭时需要)。',
                  style: TextStyle(fontSize: 13)),
            if (!enabling)
              const Text('请输入 4 位数字密码以关闭青少年模式。', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: pinCtrl,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: const InputDecoration(labelText: '4 位数字密码', counterText: ''),
            ),
            if (enabling)
              TextField(
                controller: confirmCtrl,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: const InputDecoration(labelText: '再次输入密码', counterText: ''),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final pin = pinCtrl.text.trim();
              if (pin.length != 4 || int.tryParse(pin) == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('密码须为 4 位数字')),
                );
                return;
              }
              if (enabling && pin != confirmCtrl.text.trim()) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('两次输入的密码不一致')),
                );
                return;
              }
              Navigator.pop(context, pin);
            },
            child: Text(enabling ? '开启' : '关闭'),
          ),
        ],
      ),
    );
    if (result == null) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final enabled = await ref
          .read(userRepositoryProvider)
          .setTeenMode(enabling ? 'enable' : 'disable', result);
      if (!mounted) return;
      final fresh = await ref.read(userRepositoryProvider).getUser(user.id);
      if (!mounted) return;
      setState(() => _user = fresh);
      messenger.showSnackBar(
        SnackBar(content: Text(enabled ? '青少年模式已开启' : '青少年模式已关闭')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    final user = _user!;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Container(
                width: 72,
                height: 72,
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
                      fontSize: 28,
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
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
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
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonal(
                  onPressed: () => _editProfile(user),
                  child: const Text('编辑资料'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: _logout,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.secondary,
                    side: const BorderSide(color: AppColors.secondary),
                  ),
                  child: const Text('退出登录'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 拉黑管理入口(阶段 7b)
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: () => context.push('/blocks'),
              icon: const Icon(Icons.block, size: 18),
              label: const Text('拉黑的用户'),
              style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
            ),
          ),
          // 数据导出入口(阶段 7e)
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: () => _exportData(user),
              icon: const Icon(Icons.download, size: 18),
              label: const Text('导出我的数据'),
              style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
            ),
          ),
          // 青少年模式入口(阶段 7f)
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: () => _teenMode(user),
              icon: Icon(user.teenMode ? Icons.shield : Icons.shield_outlined, size: 18),
              label: Text(user.teenMode ? '青少年模式(已开启)' : '青少年模式'),
              style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: 32),
          Text(
            '我的作品',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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
            Container(
              height: 120,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(
                child: Text(
                  '还没有作品,去「拍摄」发布第一条吧',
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
              itemBuilder: (context, i) => _MyVideoTile(video: _videos[i]),
            ),
        ],
      ),
    );
  }
}

/// 我的作品格子:点击跳转全屏播放页。
class _MyVideoTile extends StatelessWidget {
  const _MyVideoTile({required this.video});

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
                  color: AppColors.surface,
                  child: const Icon(
                    Icons.video_library_outlined,
                    color: AppColors.textSecondary,
                  ),
                ),
              )
            else
              Container(
                color: AppColors.surface,
                child: const Icon(
                  Icons.video_library_outlined,
                  color: AppColors.textSecondary,
                ),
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