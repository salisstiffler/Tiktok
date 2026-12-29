import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ripple/app.dart';

void main() {
  testWidgets('未登录时重定向到登录页', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: RippleApp()));
    await tester.pumpAndSettle();

    // SessionController 默认未登录 → redirect 到 /login
    expect(find.text('Ripple'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);
    expect(find.text('验证码登录'), findsOneWidget);
  });
}