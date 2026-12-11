import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../shared/theme/app_design_tokens.dart';

/// 聊天页三段式悬浮胶囊 Header (非连续式 AppBar)
///
/// [左圆钮: 菜单(=打开会话抽屉)] 12px [中间胶囊: 会话标题 + 状态行] 弹性空隙
/// [右圆钮: 更多菜单]。两侧为正圆 (48×48), 中间为不透明胶囊且宽度贴内容
/// (不撑满), 三者等高 48。每个胶囊独立圆角底 (ClipRRect + BackdropFilter
/// 结构保留, 但底色已改为不透明, 模糊不再可见), 无边框; 超长标题在剩余
/// 空间内省略。
///
/// 纯展示 + 回调组件 (无 ref 依赖): 标题/状态行数据与动作均由 ChatScreen
/// 组装传入。配色与 GlassAppBar 一致, 但底色已改为不透明 (亮: 实白;
/// 暗: surfaceContainerHigh 在 surface 上混合后的实色), 避免消息上滑时
/// 从胶囊底下透出。
class ChatFloatingHeader extends StatelessWidget
    implements PreferredSizeWidget {
  final String title;

  /// 上下文用量指示 (会话有消息时由 ChatScreen 传入, 空会话传 null 不占位)
  final Widget? contextIndicator;

  /// GLM 用量 pill (无配额数据时 UsagePill 自身渲染为空)
  final Widget? usagePill;

  /// 返回按钮 (= 打开历史会话抽屉; 聊天页是根页面无上级可返回)
  final VoidCallback onMenuTap;

  /// 更多菜单 → 新对话 (跳回不带 task 的聊天页)
  final VoidCallback onNewChat;

  /// 更多菜单 → 悬浮窗监视 (null = 非 Android, 菜单项隐藏)
  final VoidCallback? onOpenPip;

  /// Git 工具全屏页 (null = 不显示入口胶囊)
  final VoidCallback? onOpenGit;

  /// 更多菜单 → 项目文件树 (null = 菜单项隐藏; chat_screen 恒传, 预留门控缝)。
  final VoidCallback? onOpenFileTree;

  /// 更多菜单 → 设置页
  final VoidCallback onOpenSettings;

  const ChatFloatingHeader({
    super.key,
    required this.title,
    this.contextIndicator,
    this.usagePill,
    required this.onMenuTap,
    required this.onNewChat,
    this.onOpenPip,
    this.onOpenGit,
    this.onOpenFileTree,
    required this.onOpenSettings,
  });

  /// 主体高度 (不含状态栏)。注意: extendBodyBehindAppBar 时 Scaffold
  /// 已把 状态栏+该值 算进 body 的 MediaQuery.padding.top, body 内
  /// 不要再 +barHeight, 否则整体下移 (真机截图实证)。
  static const double barHeight = 64;

  /// 三枚胶囊统一高度 (等高, 两侧宽度=高度 → 正圆)。48 而非 44:
  /// 中间胶囊两行内容 (标题+状态行) 在系统大字体下会撑过 44,
  /// 导致中间比两侧圆钮高一截 (真机截图实证), 48 留足余量。
  static const double pillHeight = 48;

  @override
  Size get preferredSize => const Size.fromHeight(barHeight);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    // 不透明底: 深色沿用与输入框同色的 surfaceContainerHigh 色调、
    // 浅色沿用白色, 但把半透明底色在 surface 上混合成实色, 消息上滑
    // 时不再从胶囊底下透出 (鬼影)。原半透明底 (亮: 白 0.72; 暗:
    // surfaceContainerHigh 本身带透明度) 在内容滚过时会被透出的文字
    // 干扰, 故改为实色; 外观与之前基本一致。
    final bg = Color.alphaBlend(
      isDark
          ? theme.colorScheme.surfaceContainerHigh
          : Colors.white.withValues(alpha: 0.72),
      theme.colorScheme.surface,
    );
    final inkColor = isDark ? const Color(0xFFF7F8F8) : Colors.black;

    // 本组件是聊天页状态栏样式的唯一来源 (非真正 AppBar, 需 AnnotatedRegion
    // 跟随主题切换状态栏图标亮度), 不能丢。
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: barHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 左圆钮: 菜单 (= 打开会话列表抽屉); 48×48 正圆
                _GlassPill(
                  key: const ValueKey('chatHeaderPillLeft'),
                  bg: bg,
                  child: IconButton(
                    icon: Icon(Icons.menu, size: 22, color: inkColor),
                    tooltip: '会话列表',
                    onPressed: onMenuTap,
                    style: IconButton.styleFrom(
                      foregroundColor: inkColor,
                      minimumSize: const Size(48, 48),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                // 中间胶囊: 会话信息卡片 (标题 + 上下文/用量状态行)。
                // 贴左侧排列: Expanded 吃掉全部剩余空间, Align 让卡片在
                // 剩余空间内贴左且宽度贴内容 — 空隙只会出现在卡片与右圆钮
                // 之间 (Flexible+Spacer 的组合会把没用完的弹性配额堆到行尾,
                // 右圆钮就悬在半路了); 超长标题被钳到可用宽后省略。
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _GlassPill(
                      key: const ValueKey('chatHeaderPillCenter'),
                      bg: bg,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 2,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppTextSizes.titleSm,
                                fontWeight: FontWeight.w600,
                                height: 1.15, // 收紧行高, 两行内容塞进 48 高
                                color: inkColor,
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (contextIndicator != null) ...[
                                  contextIndicator!,
                                  const SizedBox(width: 6),
                                ],
                                if (usagePill != null) usagePill!,
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // Git 工具入口胶囊 (null 不占位); 48×48 正圆
                if (onOpenGit != null) ...[
                  _GlassPill(
                    bg: bg,
                    child: IconButton(
                      icon: Icon(
                        Icons.account_tree_outlined,
                        size: 20,
                        color: inkColor,
                      ),
                      tooltip: 'Git 工具',
                      onPressed: onOpenGit,
                      style: IconButton.styleFrom(
                        foregroundColor: inkColor,
                        minimumSize: const Size(48, 48),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                // 右圆钮: 更多菜单; 48×48 正圆
                _GlassPill(
                  key: const ValueKey('chatHeaderPillRight'),
                  bg: bg,
                  child: IconButton(
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: inkColor,
                    ),
                    tooltip: '更多',
                    onPressed: () => _openMoreMenu(context),
                    style: IconButton.styleFrom(
                      foregroundColor: inkColor,
                      minimumSize: const Size(48, 48),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 更多菜单 (风格对齐 ModeSelector 的 sheet: showDragHandle + 混合底色)
  void _openMoreMenu(BuildContext context) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      constraints: BoxConstraints(
        maxWidth: 640,
        minHeight: MediaQuery.of(context).size.height * AppSheet.minHeightFactor,
      ),
      showDragHandle: true,
      backgroundColor: Color.alphaBlend(
        theme.colorScheme.surfaceContainerHigh,
        theme.colorScheme.surfaceContainerLowest,
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('更多', style: theme.textTheme.titleMedium),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('新对话'),
                onTap: () {
                  Navigator.pop(ctx);
                  onNewChat();
                },
              ),
              if (onOpenFileTree != null)
                ListTile(
                  leading: const Icon(Icons.folder_open_rounded),
                  title: const Text('文件树'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenFileTree!();
                  },
                ),
              if (onOpenPip != null)
                ListTile(
                  leading: const Icon(Icons.picture_in_picture_alt_rounded),
                  title: const Text('悬浮窗监视'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onOpenPip!();
                  },
                ),
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('设置'),
                onTap: () {
                  Navigator.pop(ctx);
                  onOpenSettings();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}

/// 单个悬浮胶囊: 圆角 + 不透明底, 无边框 (三段共用)。
/// BackdropFilter 结构保留, 但底色不透明后模糊不再可见 (后续可移除
/// 以省一层 backdrop 采样)。
/// 最小高度 48 (三段等高); 宽度贴内容 — 关键是容器不用 alignment
/// (alignment 会让 Container 撑满父给的宽松约束 → 中间胶囊变全宽的根因)。
/// 两侧 48×48 时半径钳到半高 → 正圆; 中间内容更高时按内容撑高。
class _GlassPill extends StatelessWidget {
  final Color bg;
  final Widget child;

  const _GlassPill({super.key, required this.bg, required this.child});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(32),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: ChatFloatingHeader.pillHeight,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(32),
          ),
          child: child,
        ),
      ),
    );
  }
}
