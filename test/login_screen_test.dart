// 登录页 (对齐网页端 /remote/v4 登录卡) 的界面与跳转:
// - 卡头、说明、区域切换、主按钮文案
// - 区域「中国 / 全球」对应登录平台 bigmodel / zai, 默认中国
// - 「去登录」带着选定的平台跳到账号登录页 (?provider=), 进页即开始授权
// - 路由参数 → 登录平台解析
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/network/zcode_account_api.dart';
import 'package:zcode_app/features/auth/screens/account_login_screen.dart';
import 'package:zcode_app/features/auth/screens/login_screen.dart';
import 'package:zcode_app/shared/theme/app_theme.dart';

/// 带登录页与账号登录页占位的路由; 账号登录页只显示收到的地址 (不创建 WebView)
GoRouter _router() => GoRouter(
  initialLocation: '/login',
  routes: [
    GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
    GoRoute(
      path: '/account-login',
      builder: (_, state) =>
          Text('account-login:${state.uri.query}', key: const Key('target')),
    ),
  ],
);

Future<void> _pumpLogin(WidgetTester tester) async {
  // 每个用例从「没记住过登录区域」开始
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(
    MaterialApp.router(theme: AppTheme.dark, routerConfig: _router()),
  );
  await tester.pumpAndSettle();
}

/// 区域选项的描边色: 选中 = outline, 未选中 = 透明
Color? _sideOf(WidgetTester tester, String label) => tester
    .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label))
    .style
    ?.side
    ?.resolve(<WidgetState>{})
    ?.color;

void main() {
  group('AccountLoginScreen.providerFromName', () {
    test('wire 名 → 登录平台', () {
      expect(AccountLoginScreen.providerFromName('zai'), OAuthProvider.zai);
      expect(
        AccountLoginScreen.providerFromName('bigmodel'),
        OAuthProvider.bigmodel,
      );
    });

    test('缺席 / 不认识 → null (回退到登录平台选择页)', () {
      expect(AccountLoginScreen.providerFromName(null), isNull);
      expect(AccountLoginScreen.providerFromName(''), isNull);
      expect(AccountLoginScreen.providerFromName('zai_cn'), isNull);
    });
  });

  group('LoginScreen (网页端同款登录卡)', () {
    test('默认区域为中国', () {
      expect(LoginScreen.defaultRegion.provider, OAuthProvider.bigmodel);
    });

    testWidgets('渲染卡头、说明、区域切换与主按钮', (tester) async {
      await _pumpLogin(tester);

      expect(find.text('ZCode'), findsOneWidget);
      expect(find.text('登录后继续使用远程控制'), findsOneWidget);
      expect(find.text('请使用与电脑端相同的登录平台和账号。'), findsOneWidget);
      expect(find.text('中国'), findsOneWidget);
      expect(find.text('全球'), findsOneWidget);
      expect(find.text('去登录'), findsOneWidget);
      // App 独有的补充说明
      expect(find.text('如何连接'), findsOneWidget);
    });

    testWidgets('默认选中「中国」, 点「全球」后切换', (tester) async {
      await _pumpLogin(tester);
      final theme = Theme.of(tester.element(find.text('ZCode')));

      expect(_sideOf(tester, '中国'), theme.colorScheme.outline);
      expect(_sideOf(tester, '全球'), Colors.transparent);

      await tester.tap(find.text('全球'));
      await tester.pumpAndSettle();

      expect(_sideOf(tester, '全球'), theme.colorScheme.outline);
      expect(_sideOf(tester, '中国'), Colors.transparent);
    });

    testWidgets('选过的登录区域会记住, 下次进登录页沿用', (tester) async {
      await _pumpLogin(tester);
      await tester.tap(find.text('全球'));
      await tester.pumpAndSettle();

      // 重新进入登录页 (不重置偏好)
      await tester.pumpWidget(
        MaterialApp.router(theme: AppTheme.dark, routerConfig: _router()),
      );
      await tester.pumpAndSettle();

      final theme = Theme.of(tester.element(find.text('ZCode')));
      expect(_sideOf(tester, '全球'), theme.colorScheme.outline);
      expect(_sideOf(tester, '中国'), Colors.transparent);
    });

    testWidgets('「去登录」带选定的登录平台跳到账号登录页', (tester) async {
      await _pumpLogin(tester);

      // 默认中国 → bigmodel
      await tester.tap(find.text('去登录'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('target')), findsOneWidget);
      expect(find.text('account-login:provider=bigmodel'), findsOneWidget);

      // 回到登录页, 选全球 → zai
      GoRouter.of(tester.element(find.byKey(const Key('target')))).go('/login');
      await tester.pumpAndSettle();
      await tester.tap(find.text('全球'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('去登录'));
      await tester.pumpAndSettle();
      expect(find.text('account-login:provider=zai'), findsOneWidget);
    });
  });
}
