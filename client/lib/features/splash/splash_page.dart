import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 启动页:路由 redirect 会立即离开本页,这里只作视觉兜底。
class SplashPage extends StatelessWidget {
  const SplashPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Ripple',
              style: TextStyle(
                fontSize: 42,
                fontWeight: FontWeight.w900,
                letterSpacing: 3,
                color: AppColors.primary,
              ),
            ),
            SizedBox(height: 8),
            Text(
              '记录每一刻涟漪',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            SizedBox(height: 32),
            CircularProgressIndicator(strokeWidth: 2, color: AppColors.secondary),
          ],
        ),
      ),
    );
  }
}