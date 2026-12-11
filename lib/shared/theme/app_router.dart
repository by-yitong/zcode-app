import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logging/app_logger.dart';
import '../../features/auth/screens/account_login_screen.dart';
import '../../features/auth/screens/device_picker_screen.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/splash_screen.dart';
import '../../features/chat/screens/chat_screen.dart';
import '../../features/chat/screens/file_preview_screen.dart';
import '../../features/settings/screens/settings_screen.dart';
import '../../providers/app_providers.dart';
import '../../shared/theme/app_design_tokens.dart';
import '../../shared/entry_workspace.dart';
import '../widgets/app_empty_state.dart';

/// 路由名称
class AppRoutes {
  AppRoutes._();

  static const String splash = '/splash';
  static const String login = '/login';
  static const String home = '/';
  static const String chat = '/chat';
  static const String settings = '/settings';
  static const String filePreview = '/file-preview';

  /// 账号登录 (桌面端 3.16+)
  static const String accountLogin = '/account-login';

  /// 设备选择 (账号登录成功后)
  static const String devicePicker = '/device-picker';
}

/// 根 Navigator (启动自动检查更新等全局弹窗用)
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// GoRouter 配置
final goRouterProvider = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: AppRoutes.splash,
  routes: [
    GoRoute(
      path: AppRoutes.splash,
      builder: (context, state) => const SplashScreen(),
    ),
    GoRoute(
      path: AppRoutes.login,
      builder: (context, state) => const LoginScreen(),
    ),
    GoRoute(
      path: AppRoutes.accountLogin,
      // 登录页的「中国 / 全球」通过 ?provider=zai|bigmodel 传入, 进页即开始授权
      builder: (context, state) => AccountLoginScreen(
        initialProvider: AccountLoginScreen.providerFromName(
          state.uri.queryParameters['provider'],
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.devicePicker,
      builder: (context, state) => const DevicePickerScreen(),
    ),
    GoRoute(
      path: AppRoutes.home,
      builder: (context, state) => const HomeRedirectScreen(),
    ),
    GoRoute(
      path: AppRoutes.settings,
      builder: (context, state) => const SettingsScreen(),
    ),
    GoRoute(
      path: AppRoutes.chat,
      builder: (context, state) {
        final workspaceKey = state.uri.queryParameters['workspace'] ?? '';
        final taskId = state.uri.queryParameters['task'];
        return ChatScreen(workspaceKey: workspaceKey, taskId: taskId);
      },
    ),
    GoRoute(
      path: AppRoutes.filePreview,
      builder: (context, state) {
        final q = state.uri.queryParameters;
        return FilePreviewScreen(
          path: q['path'] ?? '',
          workspace: q['workspace'],
          line: int.tryParse(q['line'] ?? ''),
        );
      },
    ),
  ],
  errorBuilder: (context, state) => Scaffold(
    body: Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, size: 64),
          const SizedBox(height: 16),
          Text('页面不存在: ${state.uri}'),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => context.go(AppRoutes.home),
            child: const Text('返回首页'),
          ),
        ],
      ),
    ),
  ),
);

/// '/' 兜底入口 — 无底部导航, 自动选定入口工作区后直达聊天页
/// (正常流程 Splash 已直达聊天, 这里只处理兜底/回退)。
class HomeRedirectScreen extends ConsumerStatefulWidget {
  const HomeRedirectScreen({super.key});

  @override
  ConsumerState<HomeRedirectScreen> createState() => _HomeRedirectScreenState();
}

class _HomeRedirectScreenState extends ConsumerState<HomeRedirectScreen> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
  }

  Future<void> _resolve() async {
    if (!mounted) return;
    setState(() => _error = null);

    // 未登录 → 登录页
    final session = ref.read(sessionProvider).valueOrNull;
    if (session == null || !session.isValid) {
      context.go(AppRoutes.login);
      return;
    }

    try {
      var workspaces = ref.read(workspaceListProvider).valueOrNull;
      if (workspaces == null) {
        await ref.read(workspaceListProvider.notifier).load();
        workspaces = ref.read(workspaceListProvider).valueOrNull;
      }
      var entry = await pickEntryWorkspace(workspaces ?? const []);
      // 没有项目工作区: 桌面端可能只开着草稿对话 — 借它开桥, 读到全局项目树
      // (含历史项目) 后再定入口; 一个项目都没有就进那个草稿对话
      final host = ref.read(workspaceListProvider.notifier).bridgeHost;
      if (entry == null && host != null) {
        final repo = ref.read(workspaceRepositoryProvider);
        if (repo != null) {
          try {
            await repo.openWorkspace(host.workspaceIdentity);
          } catch (e) {
            appLog.w('[Home] 工作区 bridge 打开失败 (不阻塞): $e');
          }
          await ref.read(workspaceListProvider.notifier).loadTree();
          if (!mounted) return;
          entry = await pickEntryWorkspace(
            ref.read(workspaceListProvider).valueOrNull ?? const [],
          );
        }
        entry ??= host;
      }
      if (!mounted) return;
      if (entry != null) {
        ref.read(selectedWorkspaceProvider.notifier).state = entry;
        context.go(
          '${AppRoutes.chat}?workspace=${Uri.encodeComponent(entry.workspaceKey)}',
        );
      } else {
        setState(() => _error = '电脑端没有打开的工作区。请在电脑端 ZCode 打开一个项目或对话，然后重试');
      }
    } catch (e) {
      appLog.w('[Home] 工作区加载失败: $e');
      if (!mounted) return;
      setState(() => _error = '连接失败，请确认桌面端在线后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        // 出错时用统一的空状态组件 (跟随主题, 深浅色都对); 内容不足一屏时垂直居中
        child: _error == null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      '正在进入对话...',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xxxl),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppEmptyState(
                              icon: Icons.cloud_off_rounded,
                              title: '未能进入对话',
                              subtitle: _error,
                              actionLabel: '重试',
                              actionIcon: Icons.refresh_rounded,
                              onAction: _resolve,
                            ),
                            // 换一台电脑再试: 保留账号与登录态
                            TextButton(
                              onPressed: () =>
                                  context.go(AppRoutes.devicePicker),
                              child: const Text('切换设备'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
