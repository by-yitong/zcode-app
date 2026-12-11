import 'package:flutter/material.dart';

import '../../../core/relay/relay_events.dart';
import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/widgets/ai_markdown.dart';
import '../screens/file_changes_screen.dart';
import 'chat_helpers.dart';

class PlanCard extends StatefulWidget {
  final ToolActivity activity;
  final ThemeData theme;
  final Color inkColor;

  /// ★ 权限确认按钮直接内嵌在卡片底部 (不再弹底部弹窗)
  final PendingPermission? permission;
  final void Function(
    String permissionId,
    String optionId,
    String decision,
    List<PermissionOption>? options,
    String? traceId,
  )?
  onRespondPermission;

  const PlanCard({
    required this.activity,
    required this.theme,
    required this.inkColor,
    this.permission,
    this.onRespondPermission,
  });

  @override
  State<PlanCard> createState() => PlanCardState();
}

class PlanCardState extends State<PlanCard>
    with SingleTickerProviderStateMixin {
  /// 历史计划默认折叠; 待确认(plan permission pending)时默认展开
  bool get _defaultExpanded => widget.permission != null;
  late bool _expanded = _defaultExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    // plan 可能在 result (已完成的 ExitPlanMode output) 或 input.plan (待确认, wire 实测 state.input.plan)
    final planText =
        widget.activity.result ??
        widget.activity.input?['plan'] as String? ??
        '';
    if (planText.isEmpty) return const SizedBox.shrink();

    final perm = widget.permission;
    final isPending = perm != null;

    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark
        ? theme.colorScheme.surfaceContainerHighest
        : theme.colorScheme.surfaceContainerHigh;
    final accent = widget.inkColor;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: accent.withValues(alpha: 0.3), width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题行: 📋 计划 + 折叠按钮 + 待确认标签
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 2,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(Icons.checklist_rtl, size: 16, color: accent),
                  const SizedBox(width: 6),
                  Text(
                    '计划',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (isPending) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '待确认',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          // markdown 正文
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: _expanded
                ? Padding(
                    padding: EdgeInsets.only(
                      left: AppSpacing.sm + 2,
                      right: AppSpacing.sm + 2,
                      bottom: isPending ? 0 : AppSpacing.sm + 2,
                    ),
                    child: AiMarkdown(
                      data: planText,
                      ink: theme.colorScheme.onSurface,
                      codeBg: theme.colorScheme.surfaceContainerLowest,
                      minimal: true,
                      bodyStyle: theme.textTheme.bodySmall,
                      // 旧 fromTheme 把 h1-h3 降为 titleSmall; 这里整体覆盖
                      headingBase: theme.textTheme.titleSmall,
                    ),
                  )
                // 收起时显示前几行预览 (取纯文本, 最多7行)
                : Padding(
                    padding: const EdgeInsets.only(
                      left: AppSpacing.sm + 2,
                      right: AppSpacing.sm + 2,
                      bottom: AppSpacing.sm,
                    ),
                    child: Text(
                      planText
                          .split('\n')
                          .where((l) => l.trim().isNotEmpty)
                          .take(7)
                          .join('\n')
                          .replaceAll(mdLeadRe, ''),
                      maxLines: 7,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.3,
                      ),
                    ),
                  ),
          ),
          // ★ 内嵌权限按钮 (待确认时显示)
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: (isPending && _expanded)
                ? Padding(
                    padding: const EdgeInsets.only(
                      left: AppSpacing.sm + 2,
                      right: AppSpacing.sm + 2,
                      top: AppSpacing.sm,
                      bottom: AppSpacing.sm + 2,
                    ),
                    child: Row(
                      children: perm.options.map((opt) {
                        final cnLabel = switch (opt.normKind) {
                          'allowonce' => '允许',
                          'allowalways' => '始终允许',
                          'deny' => '拒绝',
                          'escalate' => '上报',
                          'modify' => '修改',
                          _ => opt.name,
                        };
                        final isDeny = opt.decision == 'deny';
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: opt != perm.options.last
                                  ? AppSpacing.xs
                                  : 0,
                            ),
                            child: isDeny
                                ? OutlinedButton.icon(
                                    onPressed: () =>
                                        widget.onRespondPermission?.call(
                                          perm.id,
                                          opt.optionId,
                                          opt.decision,
                                          perm.options,
                                          perm.traceId,
                                        ),
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      cnLabel,
                                      style: const TextStyle(
                                        fontSize: AppTextSizes.bodySm,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColors.danger,
                                      minimumSize: const Size.fromHeight(38),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                  )
                                : FilledButton.icon(
                                    onPressed: () =>
                                        widget.onRespondPermission?.call(
                                          perm.id,
                                          opt.optionId,
                                          opt.decision,
                                          perm.options,
                                          perm.traceId,
                                        ),
                                    icon: const Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      cnLabel,
                                      style: const TextStyle(
                                        fontSize: AppTextSizes.bodySm,
                                      ),
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.success,
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size.fromHeight(38),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                  ),
                          ),
                        );
                      }).toList(),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 变更文件摘要卡: 只展示「N 个文件已更改 +N -M」一行,
/// 点击进文件变更子页面整页看清单+diff (不在消息里展开)。
class ChangedFilesSummary extends StatelessWidget {
  final List<ToolActivity> activities;
  final ThemeData theme;
  final Color inkColor;

  /// turnHeader.fileChanges 权威统计 (additions/deletions/files);
  /// null 时回退到从工具活动刮取
  final V4TurnFileChanges? fileChanges;

  /// ★ 工作区路径 (文件条目点击 → 预览页拼相对路径)
  final String workspacePath;

  /// 本轮 turnHeader 定位 (conversationFileChangesV4 的 target)
  final ({int rowId, String entityId})? target;

  /// 文件变更详情加载器 (子页面拉清单+diff; null 回退工具活动刮取)
  final Future<Map<String, dynamic>> Function(int rowId, String entityId)?
  loader;

  const ChangedFilesSummary({
    super.key,
    required this.activities,
    required this.theme,
    required this.inkColor,
    this.fileChanges,
    required this.workspacePath,
    this.target,
    this.loader,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = theme.brightness == Brightness.dark;
    final fileActivities = activities
        .where((a) => isFileActivity(a) && !isTodoTool(a))
        .toList();

    // 提取唯一文件路径 (刮取兜底: 权威清单拉不到时子页面用)
    final fileMap = <String, ToolActivity>{};
    for (final a in fileActivities) {
      final path = extractFilePath(a);
      if (path != null && path.isNotEmpty) {
        fileMap[path] = a;
      }
    }
    final files = fileMap.keys.toList();

    // 增删行数: 优先 turnHeader.fileChanges 权威数据, 否则从 result 刮 +N -M
    final fc = fileChanges;
    var totalAdded = 0;
    var totalRemoved = 0;
    if (fc != null) {
      totalAdded = fc.additions;
      totalRemoved = fc.deletions;
    } else {
      for (final a in fileActivities) {
        final (add, del) = extractDiffCounts(a.result ?? '');
        totalAdded += add;
        totalRemoved += del;
      }
    }
    final fileCount = fc != null && fc.files > 0 ? fc.files : files.length;

    final cardBg = isDark
        ? theme.colorScheme.surfaceContainerHighest
        : theme.colorScheme.surfaceContainerHigh;

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FileChangesScreen(
              scrapedFiles: files,
              fileChanges: fc,
              workspacePath: workspacePath,
              target: target,
              loader: loader,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm + 2,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              const Icon(
                Icons.difference_outlined,
                size: 16,
                color: AppColors.accent,
              ),
              const SizedBox(width: 6),
              Text(
                '$fileCount 个文件已更改',
                style: TextStyle(
                  fontSize: AppTextSizes.label,
                  fontWeight: FontWeight.w500,
                  color: inkColor,
                ),
              ),
              const SizedBox(width: 8),
              if (totalAdded > 0)
                Text(
                  '+$totalAdded',
                  style: const TextStyle(
                    fontSize: AppTextSizes.caption,
                    color: AppColors.success,
                  ),
                ),
              if (totalRemoved > 0) ...[
                const SizedBox(width: 4),
                Text(
                  '-$totalRemoved',
                  style: const TextStyle(
                    fontSize: AppTextSizes.caption,
                    color: AppColors.danger,
                  ),
                ),
              ],
              const Spacer(),
              Icon(
                Icons.chevron_right,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 工具调用统一折叠容器 (所有工具调用合并到一张卡, 节省空间)
///
/// 折叠态: 头部一行摘要 "🔧 N 个工具调用 · M 完成 / K 运行中"
/// 展开态: 内部按工具类型分组:
///   - 子代理 (Agent/Explore/Task): 整体折叠成 "🤖 调用了 N 个子任务"
///   - 普通工具: 精简行列表 (图标+名+状态), 点击单行展开详情
