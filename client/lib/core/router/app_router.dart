import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/login_page.dart';
import '../../features/capture/capture_page.dart';
import '../../features/chat/chat_page.dart';
import '../../features/discover/discover_page.dart';
import '../../features/discover/hashtag_page.dart';
import '../../features/feed/feed_page.dart';
import '../../features/inbox/inbox_page.dart';
import '../../features/live/live_page.dart';
import '../../features/notifications/notifications_page.dart';
import '../../features/profile/blocks_page.dart';
import '../../features/profile/profile_page.dart';
import '../../features/profile/user_profile_page.dart';
import '../../features/shell/main_shell.dart';
import '../../features/splash/splash_page.dart';
import '../../features/video/video_player_page.dart';
import '../network/api_client.dart';

/// 会话控制器:驱动 GoRouter 的 redirect(ChangeNotifier 可被
/// refreshListenable 监听,登录/登出后自动重新求值路由)。
class SessionController extends ChangeNotifier {
  bool _loggedIn = false;

  bool get loggedIn => _loggedIn;

  /// 应用启动时调用:读取本地会话,保证首帧 redirect 准确。
  Future<void> bootstrap() async {
    _loggedIn = await ApiClient.instance.hasSession();
    notifyListeners();
  }

  void afterLogin() {
    _loggedIn = true;
    notifyListeners();
  }

  void afterLogout() {
    _loggedIn = false;
    notifyListeners();
  }
}

final sessionControllerProvider =
    ChangeNotifierProvider<SessionController>((ref) => SessionController());

final appRouterProvider = Provider<GoRouter>((ref) {
  final session = ref.watch(sessionControllerProvider);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: session,
    routes: [
      GoRoute(path: '/splash', builder: (_, __) => const SplashPage()),
      GoRoute(path: '/login', builder: (_, __) => const LoginPage()),
      StatefulShellRoute.indexedStack(
        builder: (_, __, shell) => MainShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/', builder: (_, __) => const FeedPage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/discover', builder: (_, __) => const DiscoverPage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/capture', builder: (_, __) => const CapturePage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/inbox', builder: (_, __) => const InboxPage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/profile', builder: (_, __) => const ProfilePage()),
          ]),
        ],
      ),
      // ---- 二级页面(push 路由,不在底部导航壳内)----
      GoRoute(
        path: '/video/:id',
        builder: (_, state) => VideoPlayerPage(videoId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/hashtag/:tag',
        builder: (_, state) =>
            HashtagPage(tag: Uri.decodeComponent(state.pathParameters['tag']!)),
      ),
      GoRoute(
        path: '/user/:id',
        builder: (_, state) => UserProfilePage(userId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/chat/:id',
        builder: (_, state) => ChatPage(conversationId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/notifications',
        builder: (_, __) => const NotificationsPage(),
      ),
      GoRoute(
        path: '/blocks',
        builder: (_, __) => const BlocksPage(),
      ),
      GoRoute(
        path: '/live',
        builder: (_, __) => const LivePage(),
      ),
    ],
    redirect: (context, state) {
      final loggedIn = session.loggedIn;
      final loc = state.matchedLocation;
      if (loc == '/splash') return loggedIn ? '/' : '/login';
      if (!loggedIn) return '/login';
      if (loc == '/login') return '/';
      return null;
    },
  );
});