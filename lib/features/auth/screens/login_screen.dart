import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/network/zcode_account_api.dart';
import '../../../../shared/theme/app_design_tokens.dart';
import '../../../../shared/theme/app_router.dart';
import '../../../shared/widgets/app_section_header.dart';

/// 登录区域 — 与网页端登录页的「中国 / 全球」一致, 各对应一个登录平台
enum _LoginRegion {
  cn('中国', OAuthProvider.bigmodel),
  global('全球', OAuthProvider.zai);

  const _LoginRegion(this.label, this.provider);

  final String label;
  final OAuthProvider provider;
}

/// 登录页 — 账号登录引导 (账号链路, 桌面端 3.16+)
///
/// 「中国 / 全球」选择登录平台 → 「去登录」→ app 内 OAuth 授权 (跳过登录平台
/// 选择页, 直接开始授权) → 设备选择页 → 连接。
/// 旧「扫码/URL + hash」链路已删除。
///
/// 版式: 内容与网页端 /remote/v4 登录页一致 (品牌标 + 产品名 / 标题、说明、
/// 区域切换、主按钮), 但不套卡片 — 直接排在页面背景上, 整体垂直居中。
/// 「如何连接」是 App 独有的补充说明 (网页端由桌面端二维码进入, 不需要)。
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  /// 默认选中的登录区域 (与网页端一致)
  static const defaultRegion = _LoginRegion.cn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  /// 上次选的登录区域存在本地偏好里 (下次进登录页沿用)
  static const _regionPrefKey = 'lastLoginRegion';

  _LoginRegion _region = LoginScreen.defaultRegion;

  @override
  void initState() {
    super.initState();
    _restoreRegion();
  }

  Future<void> _restoreRegion() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_regionPrefKey);
      final saved = _LoginRegion.values
          .where((r) => r.name == name)
          .firstOrNull;
      if (saved != null && mounted) setState(() => _region = saved);
    } catch (_) {
      // 偏好读不到就用默认区域
    }
  }

  void _selectRegion(_LoginRegion region) {
    setState(() => _region = region);
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString(_regionPrefKey, region.name))
        .catchError((_) => false);
  }

  /// 品牌标边长 (网页端登录页图标的大小)
  static const double _brandSize = AppSpacing.lg + AppSpacing.xl;

  void _login() {
    context.go('${AppRoutes.accountLogin}?provider=${_region.provider.name}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              // 内容不足一屏时撑满, 让内容整体垂直居中
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 品牌标 + 产品名 / 标题
                    Row(
                      children: [
                        Image.asset(
                          'assets/images/app_icon.png',
                          width: _brandSize,
                          height: _brandSize,
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'ZCode',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontSize: AppTextSizes.label,
                                  fontWeight: FontWeight.w500,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                              Text(
                                '登录后继续使用远程控制',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: AppTextSizes.title,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 0,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    Text(
                      '请使用与电脑端相同的登录平台和账号。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: AppTextSizes.bodySm,
                        height: 1.6,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    Row(
                      children: [
                        Expanded(child: _regionOption(theme, _LoginRegion.cn)),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: _regionOption(theme, _LoginRegion.global),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    // 主 CTA — 唯一入口
                    FilledButton.icon(
                      onPressed: _login,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(
                          AppTouch.comfortable,
                        ),
                        textStyle: theme.textTheme.labelLarge?.copyWith(
                          fontSize: AppTextSizes.body,
                        ),
                      ),
                      icon: const Icon(
                        Icons.login_rounded,
                        size: AppSpacing.lg,
                      ),
                      label: const Text('去登录'),
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    // 补充说明: 首次使用需先在电脑端开启远程控制
                    const AppSectionHeader(title: '如何连接'),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                      ),
                      child: Column(
                        children: [
                          _step(context, '1', '在电脑端登录 ZCode，并开启远程控制'),
                          const SizedBox(height: AppSpacing.md),
                          _step(context, '2', '在这里登录同一个账号'),
                          const SizedBox(height: AppSpacing.md),
                          _step(context, '3', '选择你的电脑'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 登录区域选项: 选中的带描边并提亮底色, 未选中为纯文字 (网页端同款两态)
  Widget _regionOption(ThemeData theme, _LoginRegion region) {
    final selected = _region == region;
    return OutlinedButton(
      onPressed: () => _selectRegion(region),
      style: OutlinedButton.styleFrom(
        foregroundColor: theme.colorScheme.onSurface,
        backgroundColor: selected
            ? theme.colorScheme.surfaceContainerHighest
            : Colors.transparent,
        side: BorderSide(
          color: selected ? theme.colorScheme.outline : Colors.transparent,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        minimumSize: const Size.fromHeight(AppTouch.min),
        textStyle: theme.textTheme.labelLarge,
      ),
      child: Text(region.label),
    );
  }

  /// 步骤行: mono 序号 (步骤号属于元信息) + 说明, 基线对齐
  Widget _step(BuildContext context, String num, String text) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          num,
          style: AppText.mono(
            context,
            size: AppTextSizes.monoSm,
            weight: FontWeight.w600,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: AppTextSizes.bodySm,
              height: 1.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
