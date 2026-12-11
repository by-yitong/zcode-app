import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/relay/relay_events.dart';
import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/widgets/ai_markdown.dart';
import '../screens/file_preview_screen.dart';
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

/// 变更文件摘要 (折叠式 — 展示 N 个文件已更改 +N -M)
class ChangedFilesSummary extends StatefulWidget {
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

  /// 文件变更详情加载器 (展开时拉清单+diff; null 回退工具活动刮取)
  final Future<Map<String, dynamic>> Function(int rowId, String entityId)?
  loader;

  const ChangedFilesSummary({
    required this.activities,
    required this.theme,
    required this.inkColor,
    this.fileChanges,
    required this.workspacePath,
    this.target,
    this.loader,
  });

  @override
  State<ChangedFilesSummary> createState() => ChangedFilesSummaryState();
}

class ChangedFilesSummaryState extends State<ChangedFilesSummary> {
  bool _expanded = false;
  bool _loading = false;
  String? _error;

  /// conversationFileChangesV4 拉到的权威清单 (null = 还没拉/拉不到)
  List<V4FileChangeItem>? _items;

  /// 已展开 diff 的文件路径
  final Set<String> _openDiffs = {};

  bool get _canFetch => widget.target != null && widget.loader != null;

  Future<void> _fetch() async {
    if (!_canFetch || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.loader!(
        widget.target!.rowId,
        widget.target!.entityId,
      );
      if (!mounted) return;
      setState(() {
        _items = V4FileChangeItem.listFromResult(result);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (_expanded && _items == null && _error == null) _fetch();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final isDark = theme.brightness == Brightness.dark;
    final fileActivities = widget.activities
        .where((a) => isFileActivity(a) && !isTodoTool(a))
        .toList();

    // 提取唯一文件路径 (刮取兜底: 权威清单拉不到时用)
    final fileMap = <String, ToolActivity>{};
    for (final a in fileActivities) {
      final path = extractFilePath(a);
      if (path != null && path.isNotEmpty) {
        fileMap[path] = a;
      }
    }
    final files = fileMap.keys.toList();

    // 增删行数: 优先 turnHeader.fileChanges 权威数据, 否则从 result 刮 +N -M
    final fc = widget.fileChanges;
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

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头部: "N 个文件已更改  +N -M"
          InkWell(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 2,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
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
                      color: widget.inkColor,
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
                  AnimatedRotation(
                    turns: _expanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 展开详情: 权威清单 (含 diff) > 刮取清单 > 空/错误态, 永不空白
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.sm + 2,
                      0,
                      AppSpacing.sm + 2,
                      AppSpacing.sm,
                    ),
                    child: _buildExpanded(context, files),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildExpanded(BuildContext context, List<String> scrapedFiles) {
    final theme = widget.theme;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('正在获取文件变更…', style: TextStyle(fontSize: AppTextSizes.label)),
          ],
        ),
      );
    }
    final items = _items;
    if (items != null && items.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final item in items) _buildItemRow(context, item)],
      );
    }
    if (scrapedFiles.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final path in scrapedFiles) _buildScrapedRow(context, path),
        ],
      );
    }
    // 拉不到也没有可刮的: 明说 + 可重试, 不再点开一片空白
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _error != null ? '获取文件变更失败' : '没有可展示的文件变更详情',
              style: TextStyle(
                fontSize: AppTextSizes.label,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (_canFetch)
            TextButton(
              onPressed: _fetch,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('重试'),
            ),
        ],
      ),
    );
  }

  /// 权威清单行: 点行展开/收起 diff, 右侧图标打开文件预览
  Widget _buildItemRow(BuildContext context, V4FileChangeItem item) {
    final theme = widget.theme;
    final open = _openDiffs.contains(item.path);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(
            () => open ? _openDiffs.remove(item.path) : _openDiffs.add(item.path),
          ),
          borderRadius: BorderRadius.circular(AppRadius.xs),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(
                  _fileIcon(item.path),
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    item.path.split('/').last,
                    style: TextStyle(
                      fontSize: AppTextSizes.label,
                      fontFamily: kMonoFont,
                      color: widget.inkColor,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                if (item.additions > 0)
                  Text(
                    '+${item.additions}',
                    style: const TextStyle(
                      fontSize: AppTextSizes.caption,
                      color: AppColors.success,
                    ),
                  ),
                if (item.deletions > 0) ...[
                  const SizedBox(width: 4),
                  Text(
                    '-${item.deletions}',
                    style: const TextStyle(
                      fontSize: AppTextSizes.caption,
                      color: AppColors.danger,
                    ),
                  ),
                ],
                const Spacer(),
                AnimatedRotation(
                  turns: open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    Icons.chevron_right,
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.open_in_new, size: 14),
                  tooltip: '打开文件',
                  onPressed: () => _openFile(context, item.path),
                  style: IconButton.styleFrom(
                    foregroundColor: theme.colorScheme.onSurfaceVariant,
                    minimumSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (open) _buildDiff(context, item),
      ],
    );
  }

  /// diff 视图: hunk 头 + 逐行 +/- 着色, 横向滚动看长行
  Widget _buildDiff(BuildContext context, V4FileChangeItem item) {
    final theme = widget.theme;
    final isDark = theme.brightness == Brightness.dark;
    if (item.patches.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(left: 20, bottom: 6),
        child: Text(
          item.path,
          style: TextStyle(
            fontSize: 10,
            fontFamily: kMonoFont,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    const maxLines = 500;
    var shown = 0;
    final rows = <Widget>[];
    for (final hunk in item.patches) {
      rows.add(
        _diffLine(
          '@@ -${hunk.oldStart},${hunk.oldLines} '
          '+${hunk.newStart},${hunk.newLines} @@',
          theme.colorScheme.onSurfaceVariant,
          theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        ),
      );
      for (final line in hunk.lines) {
        if (shown >= maxLines) break;
        shown++;
        final (color, bg) = switch (line.isEmpty ? ' ' : line[0]) {
          '+' => (
            AppColors.success,
            AppColors.success.withValues(alpha: isDark ? 0.16 : 0.10),
          ),
          '-' => (
            AppColors.danger,
            AppColors.danger.withValues(alpha: isDark ? 0.16 : 0.10),
          ),
          _ => (widget.inkColor, Colors.transparent),
        };
        rows.add(_diffLine(line.isEmpty ? ' ' : line, color, bg));
      }
      if (shown >= maxLines) break;
    }
    final totalLines = item.patches.fold(0, (n, h) => n + h.lines.length);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerLowest
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: IntrinsicWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              ),
            ),
          ),
          if (totalLines > shown)
            Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                '… 还有 ${totalLines - shown} 行未展示, 打开文件看全文',
                style: TextStyle(
                  fontSize: AppTextSizes.caption,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _diffLine(String text, Color color, Color bg) {
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontFamily: kMonoFont, color: color),
        softWrap: false,
      ),
    );
  }

  /// 刮取兜底行 (无权威清单时): 点行打开文件预览
  Widget _buildScrapedRow(BuildContext context, String path) {
    final theme = widget.theme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        onTap: () => _openFile(context, path),
        borderRadius: BorderRadius.circular(AppRadius.xs),
        child: Row(
          children: [
            Icon(
              _fileIcon(path),
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                path.split('/').last,
                style: TextStyle(
                  fontSize: AppTextSizes.label,
                  fontFamily: kMonoFont,
                  color: widget.inkColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                path,
                style: TextStyle(
                  fontSize: 10,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 文件条目点击 → App 内文件预览页 (相对路径按 workspace 拼接)
  void _openFile(BuildContext context, String path) {
    final target = parseFileLinkTarget(path, workspace: widget.workspacePath);
    if (target.path.isEmpty) return;
    context.push(
      filePreviewRouteUrl(
        target.path,
        workspace: widget.workspacePath,
        line: target.line,
      ),
    );
  }

  IconData _fileIcon(String path) {
    final ext = path.split('.').last.toLowerCase();
    return switch (ext) {
      'dart' => Icons.flutter_dash,
      'py' => Icons.code,
      'js' || 'ts' || 'jsx' || 'tsx' => Icons.javascript,
      'json' || 'yaml' || 'yml' || 'toml' || 'xml' => Icons.settings,
      'md' => Icons.description,
      'png' ||
      'jpg' ||
      'jpeg' ||
      'gif' ||
      'svg' ||
      'webp' => Icons.image_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }
}

/// 工具调用统一折叠容器 (所有工具调用合并到一张卡, 节省空间)
///
/// 折叠态: 头部一行摘要 "🔧 N 个工具调用 · M 完成 / K 运行中"
/// 展开态: 内部按工具类型分组:
///   - 子代理 (Agent/Explore/Task): 整体折叠成 "🤖 调用了 N 个子任务"
///   - 普通工具: 精简行列表 (图标+名+状态), 点击单行展开详情
