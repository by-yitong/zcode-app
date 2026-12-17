import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/relay/relay_protocol.dart';
import '../../../core/feedback/notification_sound.dart';
import '../../../core/services/display_service.dart';
import '../../../core/services/pip_service.dart';
import '../../../core/services/update_service.dart';
import '../../../core/storage/secure_storage.dart';
import '../../../providers/app_providers.dart';
import '../../../shared/theme/app_router.dart';
import '../../../providers/pip_providers.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/widgets/update_dialog.dart';
import '../../agent/screens/cap_pages.dart';
import '../../agent/widgets/caps_page_chrome.dart';
import '../../chat/screens/usage_stats_page.dart';
import 'remote_settings_screen.dart';
import 'composer_shortcut_settings_screen.dart';

/// 设置页 — DNA 提取自参考截图 (hallmark study):
/// - 页面底: 全局浅色底即紫灰分组底 #F2F2F7 (AppColors.lightBg), 白卡无边框无阴影
/// - 分组标题: 45% 灰 12px 小字, 左缘与行内图标对齐
/// - 行: 描边图标 20 + 标题 14 + 右灰值 13/细箭头 18, 行高 ~44 (紧凑)
/// - 底部独立操作卡 (断开连接): 黑字 + logout 图标, 无箭头, 乐观执行 + 撤销
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    // 提示音开关回填: 进入设置页时读一次持久化偏好 (默认开)。
    // 实际播放以触发时的偏好为准, provider 仅驱动开关 UI 显示。
    SharedPreferences.getInstance()
        .then(
          (prefs) =>
              prefs.getBool(kNotificationSoundPrefKey) != false, // null 视为开
        )
        .then((on) {
          if (!mounted) return;
          ref.read(soundOnProvider.notifier).state = on;
        })
        .catchError((_) {}); // 偏好读取失败保持默认开
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ref.watch(sessionProvider);
    final connectionAsync = ref.watch(relayConnectionStateProvider);

    final user = session.valueOrNull;
    final userName = user?.deviceName ?? '未登录';
    final connectionLabel = connectionAsync.maybeWhen(
      data: (state) => switch (state) {
        RelayConnectionState.ready => '已连接到 ZCode',
        RelayConnectionState.connecting => '正在连接...',
        RelayConnectionState.reconnecting => '正在重连...',
        RelayConnectionState.disconnected => '未连接',
        _ => '—',
      },
      orElse: () => '—',
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: CapsPageHeader.overlayStyle(context),
      child: Scaffold(
        appBar: const CapsPageHeader(title: '设置'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xs,
            AppSpacing.lg,
            AppSpacing.xxl,
          ),
          children: [
            _sectionLabel(context, '账户'),
            _SettingsCard(
              child: Column(
                children: [
                  // 个人账号信息行: 头像 + 账号名 + 连接状态 (点进设备选择)
                  InkWell(
                    onTap: () => context.go(AppRoutes.devicePicker),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: const BoxDecoration(
                              color: AppColors.accent,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.person_outline,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  userName,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  connectionLabel,
                                  style: TextStyle(
                                    fontSize: AppTextSizes.label,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Icon(
                            Icons.chevron_right,
                            size: 18,
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? AppColors.darkInkLabel
                                : AppColors.lightInkLabel,
                          ),
                        ],
                      ),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.swap_horiz_rounded,
                    title: '切换设备',
                    onTap: () => context.go(AppRoutes.devicePicker),
                  ),
                  _SettingsRow(
                    icon: Icons.key_outlined,
                    title: 'GLM 配置',
                    value: (ref.watch(glmCredentialProvider)?.isValid ?? false)
                        ? '已配置'
                        : '未配置',
                    onTap: () => _showGlmCredentialEditor(context, ref),
                  ),
                  _SettingsRow(
                    icon: Icons.bar_chart_rounded,
                    title: '使用统计',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const UsageStatsPage()),
                    ),
                  ),
                ],
              ),
            ),

            _sectionLabel(context, 'Agent 能力'),
            _SettingsCard(
              child: Column(
                children: [
                  _SettingsRow(
                    icon: Icons.auto_awesome_outlined,
                    title: '技能',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SkillsPage(
                          onNewSkill: () {
                            Navigator.of(context).popUntil(
                              (r) => r.isFirst || r is! MaterialPageRoute,
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.smart_toy_outlined,
                    title: '子智能体',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SubagentsPage()),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.dns_outlined,
                    title: 'MCP',
                    onTap: () => Navigator.of(
                      context,
                    ).push(MaterialPageRoute(builder: (_) => const McpPage())),
                  ),
                  _SettingsRow(
                    icon: Icons.terminal_outlined,
                    title: '命令',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const CommandsPage()),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.webhook_outlined,
                    title: '钩子',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const HooksPage()),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.extension_outlined,
                    title: '插件',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PluginsPage()),
                    ),
                  ),
                ],
              ),
            ),

            _sectionLabel(context, '应用'),
            _SettingsCard(
              child: Column(
                children: [
                  _SettingsRow(
                    icon: Icons.dark_mode_outlined,
                    title: '主题',
                    value: themeModeLabel(ref.watch(themeModeProvider)),
                    onTap: () => _showThemePicker(context, ref),
                  ),
                  _SettingsRow(
                    icon: Icons.view_week_outlined,
                    title: '底部胶囊',
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => const ComposerShortcutSettingsScreen(),
                      ),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.picture_in_picture_alt_outlined,
                    title: '悬浮窗行数',
                    value: '${ref.watch(pipLinesProvider)} 行',
                    onTap: () => _showPipLinesPicker(context, ref),
                  ),
                  // 后台自动打开小窗 (悬浮窗 v2): 切后台且有进行中会话时自动
                  // 弹出; 无悬浮窗权限静默跳过只落日志, 不打扰
                  _SettingsRow(
                    icon: Icons.add_to_home_screen_outlined,
                    title: '后台自动打开小窗',
                    subtitle: '切到其他应用时自动弹出悬浮窗 (需有进行中会话)',
                    trailing: Switch(
                      value: ref.watch(pipAutoOpenProvider),
                      onChanged: (v) => _applyPipAutoOpen(ref, v),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.psychology_outlined,
                    title: '自动展开执行过程',
                    subtitle: '开启后自动展开正在执行的过程；关闭时可手动查看',
                    trailing: Switch(
                      value: ref.watch(autoExpandExecutionProvider),
                      onChanged: (enabled) =>
                          _applyAutoExpandExecution(ref, enabled),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.brightness_high_outlined,
                    title: '屏幕常亮',
                    trailing: Switch(
                      value: ref.watch(keepScreenOnProvider),
                      onChanged: (v) => _applyKeepScreenOn(ref, v),
                    ),
                  ),
                  // 任务事件提示音 (对齐桌面端): 完成/AI 提问/权限请求各响一声
                  _SettingsRow(
                    icon: Icons.music_note_outlined,
                    title: '提示音',
                    subtitle: '任务完成/AI 提问/权限请求时响铃',
                    trailing: Switch(
                      value: ref.watch(soundOnProvider),
                      onChanged: (v) => _applySoundOn(ref, v),
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.settings_remote_outlined,
                    title: '远程设置',
                    onTap: () {
                      final ws =
                          ref.read(workspaceListProvider).valueOrNull ?? [];
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RemoteSettingsScreen(
                            workspacePath: ws.isNotEmpty
                                ? ws.first.workspacePath
                                : '',
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

            _sectionLabel(context, '关于'),
            _SettingsCard(
              child: Column(
                children: [
                  FutureBuilder<String>(
                    future: UpdateService.localVersion(),
                    builder: (_, snap) => _SettingsRow(
                      icon: Icons.info_outline,
                      title: '版本',
                      value: 'v${snap.data ?? '…'}',
                    ),
                  ),
                  _SettingsRow(
                    icon: Icons.system_update_alt,
                    title: '检查更新',
                    onTap: () => _checkUpdate(context),
                  ),
                  _SettingsRow(
                    icon: Icons.description_outlined,
                    title: '开源协议',
                    value: 'MIT',
                    onTap: () => _showLicenseDialog(context),
                  ),
                  _SettingsRow(
                    icon: Icons.code_outlined,
                    title: 'GitHub',
                    onTap: () =>
                        _openUrl('https://github.com/by-yitong/zcode-app'),
                  ),
                  _SettingsRow(
                    icon: Icons.bug_report_outlined,
                    title: '导出连接凭证 (调试)',
                    value: '复制',
                    onTap: () => _exportCredentials(context, ref),
                  ),
                  _SettingsRow(
                    icon: Icons.article_outlined,
                    title: '导出调试日志',
                    value: '复制',
                    onTap: () => _exportLogs(context),
                  ),
                  _SettingsRow(
                    icon: Icons.logout,
                    title: '断开连接',
                    showChevron: false,
                    onTap: () => _logout(context, ref),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 分组标题 (参考截图: 45% 浅灰小字, 左缘与行内图标对齐, 无大写/无箭头)
  Widget _sectionLabel(BuildContext context, String label) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: AppTextSizes.label,
          color: dark ? AppColors.darkInkLabel : AppColors.lightInkLabel,
        ),
      ),
    );
  }

  /// 断开连接 — 乐观执行 + 5s 撤销 (hallmark: 可逆操作不弹确认框)。
  /// 一并清账号凭据 + 上次设备 (否则下次启动会凭账号直达设备选择页);
  /// 撤销时三样 (会话/账号/上次设备) 原样恢复。
  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final session = ref.read(sessionProvider).valueOrNull;
    final authRepo = ref.read(authRepositoryProvider);
    final storage = ref.read(secureStorageProvider);
    // 先取快照再清理 (撤销恢复用)
    final account = await authRepo.restoreAccount();
    final lastDevice = await storage.getLastDevice();

    await ref.read(sessionProvider.notifier).logout();
    await authRepo.clearAccount();
    await storage.clearLastDevice();

    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('已断开与 ZCode 的连接'),
          duration: const Duration(seconds: 5),
          action: session == null
              ? null
              : SnackBarAction(
                  label: '撤销',
                  onPressed: () async {
                    if (account != null) await authRepo.saveAccount(account);
                    if (lastDevice != null) {
                      await storage.saveLastDevice(lastDevice);
                    }
                    await ref
                        .read(sessionProvider.notifier)
                        .loginWithSession(session);
                  },
                ),
        ),
      );
  }

  /// 打开外部链接 (浏览器 / GitHub app)
  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // 无可处理的应用时静默忽略
    }
  }

  /// 导出连接凭证 (调试用): device_sid/mid/deviceName/appVersion + 账号 JWT。
  /// 含敏感凭据, 仅本人调试自用, 不要分享给他人。
  Future<void> _exportCredentials(BuildContext context, WidgetRef ref) async {
    final storage = ref.read(secureStorageProvider);
    final session = await storage.getSession();
    final account = await storage.getAccount();
    if (session == null || !session.isValid || account == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未登录，无可导出凭证')));
      return;
    }
    final payload = jsonEncode({
      'origin': 'https://zcode.z.ai',
      'deviceSid': session.deviceSid,
      'mid': session.mid,
      'deviceName': session.deviceName,
      'appVersion': session.appVersion,
      'jwt': account.jwt,
    });
    await Clipboard.setData(ClipboardData(text: payload));
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('连接凭证已复制'),
        content: const Text(
          '剪贴板里是 JSON (deviceSid/mid/jwt)。仅用于协议调试，'
          '请勿转发他人; 调试完成后可重新登录使该 JWT 失效。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 导出调试日志: 复制进程内日志缓冲全文 (含 relay 协议日志), 便于排查。
  /// 复制后清空缓冲, 下次导出只含新问题。
  void _exportLogs(BuildContext context) {
    final text = appLog.exportLog();
    if (text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('暂无日志')));
      return;
    }
    Clipboard.setData(ClipboardData(text: text));
    appLog.clearLog();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制 ${text.length} 字符日志 (缓冲已清空)'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// 手动检查更新 (GitHub Releases)
  Future<void> _checkUpdate(BuildContext context) async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('正在检查更新…'), duration: Duration(seconds: 1)),
    );
    final (:info, :ok) = await UpdateService.checkDetailed();
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('检查更新失败，请检查网络后重试'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    if (info == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已是最新版本 v${await UpdateService.localVersion()}'),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    await UpdateService.markChecked();
    if (!context.mounted) return;
    final dismissed = await showUpdateDialog(context, info);
    if (dismissed) await UpdateService.dismiss(info.tag);
  }

  /// MIT 开源协议弹窗 (完整协议文本)
  void _showLicenseDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('MIT License'),
        content: SingleChildScrollView(
          child: Text(
            kMitLicenseText,
            style: AppText.mono(
              context,
              size: AppTextSizes.monoSm,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// 弹出主题选择器 (深色 / 浅色 / 跟随系统)
  void _showThemePicker(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      constraints: BoxConstraints(
        maxWidth: 640,
        minHeight:
            MediaQuery.of(context).size.height * AppSheet.minHeightFactor,
      ),
      showDragHandle: true,
      // ⚠️ 不透明背景, 避免深色主题的半透明 surface 透出底层卡片重叠。
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppColors.darkBg
          : AppColors.lightSurface,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '选择主题',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              for (final entry in const [
                (ThemeMode.dark, '深色', '默认'),
                (ThemeMode.light, '浅色', null),
                (ThemeMode.system, '跟随系统', '随设备设置自动切换'),
              ])
                Consumer(
                  builder: (context, ref, _) {
                    final current = ref.watch(themeModeProvider);
                    final selected = entry.$1 == current;
                    return ListTile(
                      leading: Icon(
                        entry.$1 == ThemeMode.dark
                            ? Icons.dark_mode_outlined
                            : entry.$1 == ThemeMode.light
                            ? Icons.light_mode_outlined
                            : Icons.brightness_auto_outlined,
                      ),
                      title: Text(entry.$2),
                      subtitle: entry.$3 != null ? Text(entry.$3!) : null,
                      trailing: selected
                          ? Icon(
                              Icons.check,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : null,
                      onTap: () => _applyTheme(sheetContext, ref, entry.$1),
                    );
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  /// 应用主题: 更新 provider 状态 + 持久化到 SharedPreferences, 然后关闭选择器
  Future<void> _applyTheme(
    BuildContext sheetContext,
    WidgetRef ref,
    ThemeMode mode,
  ) async {
    ref.read(themeModeProvider.notifier).state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kThemeModePrefKey, themeModeToString(mode));
    if (sheetContext.mounted) Navigator.of(sheetContext).pop();
  }

  /// 弹出悬浮窗行数选择器 (1–10, 交互仿主题选择)
  void _showPipLinesPicker(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      // ⚠️ 不透明背景, 避免深色主题的半透明 surface 透出底层卡片重叠。
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppColors.darkBg
          : AppColors.lightSurface,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '悬浮窗行数',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '画中画小窗正文的可视行数，修改后即时生效',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
              // 1–10 选项
              for (var n = pipMinLines; n <= pipMaxLines; n++)
                Consumer(
                  builder: (context, ref, _) {
                    final current = ref.watch(pipLinesProvider);
                    final selected = n == current;
                    return ListTile(
                      leading: const Icon(
                        Icons.picture_in_picture_alt_outlined,
                      ),
                      title: Text('$n 行'),
                      trailing: selected
                          ? Icon(
                              Icons.check,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : null,
                      onTap: () => _applyPipLines(sheetContext, ref, n),
                    );
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  /// 应用悬浮窗行数: 更新 provider 状态 + 持久化, 然后关闭选择器。
  /// 悬浮窗开着时由 PipMonitorService 监听 pipLinesProvider 自动
  /// resizeOverlay + 立即重推, 无需在此处理。
  Future<void> _applyPipLines(
    BuildContext sheetContext,
    WidgetRef ref,
    int lines,
  ) async {
    ref.read(pipLinesProvider.notifier).state = lines;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(kPipLinesPrefKey, lines);
    if (sheetContext.mounted) Navigator.of(sheetContext).pop();
  }

  Future<void> _applyAutoExpandExecution(WidgetRef ref, bool enabled) async {
    ref.read(autoExpandExecutionProvider.notifier).state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kAutoExpandExecutionPrefKey, enabled);
  }

  /// 应用屏幕常亮: 更新 provider 状态 + 持久化 + 同步原生
  /// FLAG_KEEP_SCREEN_ON (重启后由 main() 恢复)。
  Future<void> _applyKeepScreenOn(WidgetRef ref, bool enabled) async {
    ref.read(keepScreenOnProvider.notifier).state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kKeepScreenOnPrefKey, enabled);
    await DisplayService.setKeepScreenOn(enabled);
  }

  /// 应用提示音: 更新 provider 状态 + 持久化
  /// (播放侧 NotificationSound 触发时直读同一 key, 关闭即时生效;
  /// 重启后由 initState 回填)。
  Future<void> _applySoundOn(WidgetRef ref, bool enabled) async {
    ref.read(soundOnProvider.notifier).state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kNotificationSoundPrefKey, enabled);
  }

  /// 应用后台自动打开小窗: 更新 provider 状态 + 持久化
  /// (重启后由 main() 恢复; 生效逻辑在 ZcodeApp 生命周期 paused 分支)。
  Future<void> _applyPipAutoOpen(WidgetRef ref, bool enabled) async {
    ref.read(pipAutoOpenProvider.notifier).state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kPipAutoOpenPrefKey, enabled);
  }
}

/// 白色分组卡片 (无边框; 深色 darkSurfaceElevated), 圆角 20。
/// 用 Material 而非 Container: 行内 InkWell 的水波纹才能透出。
class _SettingsCard extends StatelessWidget {
  final Widget child;

  const _SettingsCard({required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: dark ? AppColors.darkSurfaceElevated : Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// 设置行 — 描边图标 + 标题 (+ 可选副标题) + 右侧灰值/自定义尾部/箭头,
/// 单行无分隔线。紧凑节奏: 行高 ~44 (图标 20 + 上下 12)。
class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;

  /// 可选副标题 (标题下方小灰字, 如「后台自动打开小窗」的说明)
  final String? subtitle;
  final String? value;
  final Widget? trailing; // Switch 等, 给定后不再画箭头

  /// null = 跟随 onTap (可点才画); false = 强制不画 (如断开连接)
  final bool? showChevron;
  final VoidCallback? onTap;

  const _SettingsRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.showChevron,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final chevronColor = dark
        ? AppColors.darkInkLabel
        : AppColors.lightInkLabel;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: 12,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: cs.onSurface),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: subtitle == null
                  ? Text(
                      title,
                      style: TextStyle(
                        fontSize: AppTextSizes.bodyMd,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: AppTextSizes.bodyMd,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontSize: AppTextSizes.label,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
            ),
            if (value != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Text(
                value!,
                style: TextStyle(
                  fontSize: AppTextSizes.bodySm,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
            if (trailing != null) ...[
              const SizedBox(width: AppSpacing.sm),
              trailing!,
            ] else if (onTap != null && (showChevron ?? true)) ...[
              const SizedBox(width: AppSpacing.sm),
              Icon(Icons.chevron_right, size: 18, color: chevronColor),
            ],
          ],
        ),
      ),
    );
  }
}

/// 凭据编辑 BottomSheet (Base URL + API Key)
Future<void> _showGlmCredentialEditor(
  BuildContext context,
  WidgetRef ref,
) async {
  final cred = ref.read(glmCredentialProvider);
  final baseUrlCtrl = TextEditingController(
    text: cred?.baseUrl ?? SecureStorageService.defaultGlmBaseUrl,
  );
  final apiKeyCtrl = TextEditingController(text: cred?.apiKey);
  var obscure = true;
  String? sheetError;
  var saved = false;

  final theme = Theme.of(context);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (context, setSheetState) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              16 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '配置 GLM Coding Plan',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'API Key 在智谱开放平台 → API Keys 获取。'
                  '默认走 open.bigmodel.cn，z.ai 国际站可改 Base URL。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: baseUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Base URL',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: apiKeyCtrl,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: 'API Key',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.key_outlined),
                    suffixIcon: IconButton(
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setSheetState(() => obscure = !obscure),
                    ),
                  ),
                ),
                if (sheetError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    sheetError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.danger,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (cred != null)
                      TextButton(
                        onPressed: () async {
                          await ref
                              .read(glmCredentialProvider.notifier)
                              .clear();
                          await ref.read(glmQuotaProvider.notifier).refresh();
                          if (sheetContext.mounted) Navigator.pop(sheetContext);
                        },
                        child: const Text(
                          '清除',
                          style: TextStyle(color: AppColors.danger),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    FilledButton(
                      onPressed: () async {
                        // 保存前校验, 不合格就地提示、不关闭弹窗。
                        final baseUrl = baseUrlCtrl.text.trim();
                        final apiKey = apiKeyCtrl.text.trim();
                        String? error;
                        if (apiKey.isEmpty) {
                          error = '请填写 API Key';
                        } else {
                          final uri = Uri.tryParse(baseUrl);
                          if (baseUrl.isEmpty ||
                              uri == null ||
                              !uri.isAbsolute ||
                              uri.scheme != 'https' ||
                              uri.host.isEmpty) {
                            error = 'Base URL 不合法，请填写 https 开头的完整地址';
                          }
                        }
                        if (error != null) {
                          setSheetState(() => sheetError = error);
                          return;
                        }
                        await ref
                            .read(glmCredentialProvider.notifier)
                            .save(baseUrl: baseUrl, apiKey: apiKey);
                        await ref.read(glmQuotaProvider.notifier).refresh();
                        saved = true;
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      );
    },
  );
  if (saved && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('GLM 凭据已保存')));
  }
}

/// MIT 协议全文 (与仓库根 LICENSE 一致)
const String kMitLicenseText = '''
MIT License

Copyright (c) 2026 zcode-app contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
''';
