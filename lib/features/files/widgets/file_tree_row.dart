// lib/features/files/widgets/file_tree_row.dart

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../providers/file_tree_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';

/// 长按操作菜单 (对齐网页端右键: 复制双路径 / 加入对话 / 打开预览)。
/// [onOpenPreview] 仅文件项出现; 页面侧注入 (负责 pop 页面 + push 预览路由)。
Future<void> showFileEntryActionsSheet(
  BuildContext context, {
  required FileTreeNode node,
  required String workspacePath,
  required void Function(String relativePath) onAddToChat,
  VoidCallback? onOpenPreview,
}) {
  final e = node.entry;
  final rel = relativePathOf(e.path, workspacePath);
  return showModalBottomSheet<void>(
    context: context,
    constraints: BoxConstraints(
      maxWidth: 640,
      minHeight: MediaQuery.of(context).size.height * AppSheet.minHeightFactor,
    ),
    showDragHandle: true,
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                e.name,
                style: Theme.of(sheetCtx).textTheme.titleMedium,
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.copy_rounded),
            title: const Text('复制绝对路径'),
            onTap: () {
              Clipboard.setData(ClipboardData(text: e.path));
              Navigator.pop(sheetCtx);
            },
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded),
            title: const Text('复制相对路径'),
            onTap: () {
              Clipboard.setData(ClipboardData(text: rel));
              Navigator.pop(sheetCtx);
            },
          ),
          if (!e.isDirectory)
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline_rounded),
              title: const Text('加入对话'),
              onTap: () {
                Navigator.pop(sheetCtx); // 关 sheet
                Navigator.pop(context); // 关文件树页
                onAddToChat(rel);
              },
            ),
          if (!e.isDirectory)
            ListTile(
              leading: const Icon(Icons.visibility_outlined),
              title: const Text('打开预览'),
              onTap: () {
                Navigator.pop(sheetCtx);
                onOpenPreview?.call();
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// 树行 (对齐网页端 WorkspaceFileTree): 层级参考线 + 目录展开箭头 (在左) +
/// 文件/目录图标 + 名称 + git 状态字母 (等宽字, 靠右)。
///
/// - 目录的箭头在行左侧, 展开时转 90°; 文件行留同样宽度的空位, 图标对齐。
/// - 每一级缩进处画一条竖向参考线, 嵌套深度一眼可辨。
/// - 目录图标用次要文字色 (不抢眼); 文件图标按类型着色: 代码 = 主题蓝,
///   配置/数据 = 琥珀, 其余中性。
/// - git 状态用等宽字母 (M/A/U/D…), 不套色块 — 颜色即状态。
class FileTreeRow extends StatelessWidget {
  final FileTreeNode node;
  final int depth;

  /// 文件: 自身状态字母; 目录: 子树聚合字母; null = 无。
  final String? badge;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 每一级缩进的宽度 (网页端 0.75rem, 触屏上放宽)
  static const double indentStep = AppSpacing.md + AppSpacing.sm;

  const FileTreeRow({
    super.key,
    required this.node,
    required this.depth,
    this.badge,
    this.onTap,
    this.onLongPress,
  });

  /// 文件图标颜色: 代码 / 配置数据 / 其余
  static Color fileIconColor(String name, Color neutral) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    const code = {
      'dart',
      'kt',
      'kts',
      'swift',
      'm',
      'mm',
      'rs',
      'go',
      'py',
      'java',
      'ts',
      'tsx',
      'js',
      'jsx',
      'c',
      'h',
      'cpp',
      'hpp',
      'cs',
      'rb',
      'php',
      'sh',
    };
    const config = {
      'yaml',
      'yml',
      'json',
      'toml',
      'lock',
      'xml',
      'plist',
      'gradle',
      'properties',
      'ini',
      'cfg',
      'conf',
      'env',
      'arb',
    };
    if (code.contains(ext)) return AppColors.accent;
    if (config.contains(ext)) return AppColors.warning;
    return neutral;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final e = node.entry;
    final isDir = e.isDirectory;
    // 中性色: 深色用次要文字色; 浅色主题的次要文字色是纯黑, 图标会过重,
    // 改用 alpha 阶梯里的 60% 黑
    final muted = theme.brightness == Brightness.dark
        ? theme.colorScheme.onSurfaceVariant
        : AppColors.lightInkSecondary;
    final icon = isDir
        ? (e.isSymbolicLink
              // 简报给的 Icons.folder_symlink_rounded 在本 SDK 图标集不存在,
              // 取 folder_copy_outlined (双轮廓 = 指向他处的链接)。
              ? Icons.folder_copy_outlined
              : Icons.folder_rounded)
        : Icons.description_outlined;
    final iconColor = isDir ? muted : fileIconColor(e.name, muted);
    // 箭头列的宽度: 目录放箭头, 文件留空, 保证图标列对齐
    const iconBox = AppSpacing.lg + AppSpacing.xs;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      // 层级参考线画在行的前景上 (竖线贯穿整行高度), 不依赖拉伸布局
      child: CustomPaint(
        foregroundPainter: depth == 0
            ? null
            : _IndentGuidesPainter(
                depth: depth,
                color: theme.colorScheme.outlineVariant,
              ),
        child: Padding(
          padding: EdgeInsets.only(
            left: AppSpacing.sm + depth * indentStep,
            right: AppSpacing.md,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppSpacing.xxl + AppSpacing.sm,
            ),
            child: Row(
              children: [
                // 箭头列: 目录放展开箭头 (展开时转 90°), 文件留空 → 图标列对齐
                SizedBox(
                  width: iconBox,
                  child: isDir
                      // 展开态只做旋转 (transform), 不动布局
                      ? Transform.rotate(
                          angle: node.expanded ? math.pi / 2 : 0,
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: iconBox,
                            color: muted,
                          ),
                        )
                      : null,
                ),
                Icon(icon, size: iconBox, color: iconColor),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    e.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (node.loading)
                  const SizedBox(
                    width: AppSpacing.sm + AppSpacing.xs,
                    height: AppSpacing.sm + AppSpacing.xs,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (badge != null)
                  Text(
                    badge!,
                    style: AppText.mono(
                      context,
                      size: AppTextSizes.monoSm,
                      weight: FontWeight.w700,
                      color: statusColor(badge!),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 层级参考线: 每一级缩进的中线 (= 上级目录箭头列的中心) 画一条竖线,
/// 对齐网页端 WorkspaceFileTree 的 hierarchy guides。
class _IndentGuidesPainter extends CustomPainter {
  final int depth;
  final Color color;

  const _IndentGuidesPainter({required this.depth, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    // 行内容起点 = 左边距 sm; 第 k 级的箭头列中心再往右半个图标宽
    for (var level = 0; level < depth; level++) {
      final x =
          AppSpacing.sm +
          level * FileTreeRow.indentStep +
          (AppSpacing.lg + AppSpacing.xs) / 2;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_IndentGuidesPainter old) =>
      old.depth != depth || old.color != color;
}
