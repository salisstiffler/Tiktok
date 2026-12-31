import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/apm/apm.dart';
import 'core/network/api_client.dart';
import 'core/router/app_router.dart';

Future<void> main() async {
  Apm.init(); // 阶段 8:冷启动计时基线(APM)
  // APM 样本批量上报服务端(未登录时跳过,避免无意义 401)
  Apm.reporter = (events) async {
    if (!await ApiClient.instance.hasSession()) return;
    await ApiClient.instance.dio.post('/metrics/client', data: {'events': events});
  };
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer();
  // 启动前读取本地会话,保证首帧路由守卫拿到准确状态。
  await container.read(sessionControllerProvider.notifier).bootstrap();
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const RippleApp(),
    ),
  );
  // APM:启动→首帧 UI 完成(与 cold_start「启动→首条视频可播」互补)。
  WidgetsBinding.instance.addPostFrameCallback((_) => Apm.markAppLaunch());
}