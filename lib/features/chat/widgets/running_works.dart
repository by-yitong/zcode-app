import 'package:flutter/material.dart';

import '../../../core/relay/relay_events.dart';
import '../../../core/relay/workflow_runs.dart';
import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';
import 'activity_history.dart';
import 'thought_block.dart';

/// 输入框顶部"后台运行"胶囊 — 运行中子智能体 + 后台终端计数。
/// 悬浮居中不占满宽, 点击弹清单面板 (showRunningWorksSheet);
/// 呼吸点示意"正在跑", 入场淡入+上浮。调用方保证 totalCount > 0。
class RunningWorkBar extends StatelessWidget {
  final int subagentCount;
  final int bashCount;
  final int workflowCount;
  final VoidCallback onTap;

  const RunningWorkBar({
    super.key,
    required this.subagentCount,
    required this.bashCount,
    this.workflowCount = 0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconColor = theme.colorScheme.onSurfaceVariant;
    final textStyle = theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: theme.colorScheme.onSurface,
    );
    final metrics = <Widget>[];
    void addMetric(IconData icon, String label) {
      if (metrics.isNotEmpty) {
        metrics.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm - 2),
            child: Text('·', style: textStyle?.copyWith(color: iconColor)),
          ),
        );
      }
      metrics.addAll([
        Icon(icon, size: 15, color: iconColor),
        const SizedBox(width: 4),
        Text(label, style: textStyle),
      ]);
    }

    if (workflowCount > 0) addMetric(Icons.hub_outlined, '$workflowCount 个工作流');
    if (subagentCount > 0) {
      addMetric(Icons.account_tree_outlined, '$subagentCount 个智能体');
    }
    if (bashCount > 0) addMetric(Icons.terminal_outlined, '$bashCount 个终端');

    // 入场: 轻微缩放 + 上浮淡入 (一次性, 出现即提示"后台有活动")
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 6 * (1 - t)),
          child: Transform.scale(scale: 0.92 + 0.08 * t, child: child),
        ),
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: Semantics(
          button: true,
          label: '查看后台运行任务',
          child: Material(
            color: Color.alphaBlend(
              theme.colorScheme.surfaceContainerHigh,
              theme.colorScheme.surfaceContainerLowest,
            ),
            elevation: 3,
            shadowColor: Colors.black.withValues(alpha: 0.25),
            shape: const StadiumBorder(),
            child: InkWell(
              onTap: onTap,
              customBorder: const StadiumBorder(),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _BreathDot(),
                    const SizedBox(width: AppSpacing.sm),
                    ...metrics,
                    const SizedBox(width: 2),
                    Icon(
                      Icons.keyboard_double_arrow_down_rounded,
                      size: 16,
                      color: iconColor,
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
}

/// 呼吸点 — 胶囊左侧 6px 圆点, 缩放+透明度循环呼吸, 示意"正在进行"。
/// 用 warning 琥珀色 (与清单面板 RunningDot 同族, 区别于静态状态点)。
class _BreathDot extends StatefulWidget {
  const _BreathDot();

  @override
  State<_BreathDot> createState() => _BreathDotState();
}

class _BreathDotState extends State<_BreathDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        // 呼吸曲线: 0→1→0 平滑往返
        final t = (Curves.easeInOut.transform(_controller.value) * 2 - 1).abs();
        return Opacity(
          opacity: 0.45 + 0.55 * (1 - t),
          child: Transform.scale(scale: 0.75 + 0.45 * (1 - t), child: child),
        );
      },
      child: Container(
        width: 7,
        height: 7,
        decoration: const BoxDecoration(
          color: AppColors.warning,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// 后台运行清单底部面板 — 运行中的子智能体 (点击进详情弹窗)
/// + 后台终端 (取消按钮)。
/// 打开时传入当时的快照即可 (面板短生命周期, 不订阅后续更新)。
Future<void> showRunningWorksSheet(
  BuildContext context, {
  required List<SubagentPart> subagents,
  required List<V4BackgroundWork> bashWorks,
  required ThemeData theme,
  List<WorkflowRun> workflows = const [],
  void Function(WorkflowRun run)? onOpenWorkflow,
  List<FinishedBackgroundActivity> recent = const [],
  List<FinishedBackgroundActivity> older = const [],
  VoidCallback? onClearRecent,
  required void Function(SubagentPart part) onOpenSubagent,
  required void Function(V4BackgroundWork work) onCancelBash,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _RunningWorksSheet(
      subagents: subagents,
      workflows: workflows,
      onOpenWorkflow: onOpenWorkflow,
      recent: recent,
      older: older,
      onClearRecent: onClearRecent,
      bashWorks: bashWorks,
      theme: theme,
      onOpenSubagent: onOpenSubagent,
      onCancelBash: onCancelBash,
    ),
  );
}

class _RunningWorksSheet extends StatelessWidget {
  final List<SubagentPart> subagents;
  final List<WorkflowRun> workflows;
  final void Function(WorkflowRun run)? onOpenWorkflow;
  final List<V4BackgroundWork> bashWorks;
  final ThemeData theme;
  final List<FinishedBackgroundActivity> recent;
  final List<FinishedBackgroundActivity> older;
  final VoidCallback? onClearRecent;
  final void Function(SubagentPart part) onOpenSubagent;
  final void Function(V4BackgroundWork work) onCancelBash;

  const _RunningWorksSheet({
    required this.subagents,
    required this.workflows,
    required this.onOpenWorkflow,
    required this.bashWorks,
    required this.theme,
    required this.recent,
    required this.older,
    required this.onClearRecent,
    required this.onOpenSubagent,
    required this.onCancelBash,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      // 内容超高时封顶 0.7, 内部滚动 (question_sheet 同款)
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      decoration: BoxDecoration(
        // 与全 app 底部弹层一致的不透明提升面 (execution_trace 同款)
        color: Color.alphaBlend(
          theme.colorScheme.surfaceContainerHigh,
          theme.colorScheme.surfaceContainerLowest,
        ),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.lg),
        ),
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.2),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.4,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            // 标题行: 后台运行 + 关闭
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      recent.isEmpty && older.isEmpty ? '后台运行' : '活动',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    tooltip: '关闭',
                  ),
                ],
              ),
            ),
            // 清单 (超高内部滚动)
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child:
                    workflows.isEmpty &&
                        subagents.isEmpty &&
                        bashWorks.isEmpty &&
                        recent.isEmpty &&
                        older.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.xl,
                        ),
                        child: Center(
                          child: Text(
                            '没有正在运行的后台任务',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (recent.isNotEmpty) ...[
                            Row(
                              children: [
                                Expanded(child: _sectionLabel('最近结束')),
                                if (onClearRecent != null)
                                  TextButton(
                                    onPressed: () {
                                      Navigator.of(context).pop();
                                      onClearRecent!();
                                    },
                                    child: const Text('收起摘要'),
                                  ),
                              ],
                            ),
                            for (final item in recent) _finishedRow(item),
                          ],
                          if (workflows.isNotEmpty) ...[
                            _sectionLabel('运行中的工作流'),
                            for (final run in workflows)
                              _workflowRow(context, run),
                          ],
                          if (subagents.isNotEmpty) ...[
                            if (workflows.isNotEmpty)
                              const SizedBox(height: AppSpacing.md),
                            _sectionLabel('运行中的子智能体'),
                            for (final s in subagents) _subagentRow(context, s),
                          ],
                          if (bashWorks.isNotEmpty) ...[
                            if (subagents.isNotEmpty)
                              const SizedBox(height: AppSpacing.md),
                            _sectionLabel('后台终端'),
                            for (final w in bashWorks) _bashRow(w),
                          ],
                          if (older.isNotEmpty) ...[
                            _sectionLabel('活动历史'),
                            for (final item in older) _finishedRow(item),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _finishedRow(FinishedBackgroundActivity item) {
    final (icon, status) = switch (item.outcome) {
      BackgroundActivityOutcome.completed => (Icons.check_circle_outline, '完成'),
      BackgroundActivityOutcome.ended => (Icons.stop_circle_outlined, '已结束'),
      BackgroundActivityOutcome.failed => (Icons.error_outline, '失败'),
      BackgroundActivityOutcome.stopped => (Icons.stop_circle_outlined, '停止'),
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(status),
    );
  }

  Widget _sectionLabel(String s) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Text(
      s,
      style: theme.textTheme.labelMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  /// 工作流行: 名称 + 状态/当前阶段, 点击进工作流详情
  Widget _workflowRow(BuildContext context, WorkflowRun run) {
    final subtitle = [
      run.statusLabel,
      if (run.currentPhase.isNotEmpty) '当前阶段：${run.currentPhase}',
      if (run.total > 0) '${run.settled}/${run.total} 节点已结束',
    ].join(' · ');
    return InkWell(
      onTap: onOpenWorkflow == null ? null : () => onOpenWorkflow!(run),
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.sm + 2,
        ),
        child: Row(
          children: [
            Icon(
              Icons.hub_outlined,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    run.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (onOpenWorkflow != null)
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }

  /// 子代理行: 类型 + 摘要一行截断 + 运行点, 点击进详情弹窗
  Widget _subagentRow(BuildContext context, SubagentPart s) {
    return InkWell(
      onTap: () => onOpenSubagent(s),
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.sm + 2,
        ),
        child: Row(
          children: [
            Icon(
              Icons.account_tree_outlined,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: s.subagentType.isEmpty ? '子智能体' : s.subagentType,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    if (s.summaryText.isNotEmpty) ...[
                      TextSpan(text: '  ', style: theme.textTheme.bodyMedium),
                      TextSpan(
                        text: s.summaryText,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (s.status == 'blocked')
              Text('等待中', style: theme.textTheme.labelSmall)
            else
              const RunningDot(size: 6),
          ],
        ),
      ),
    );
  }

  /// 后台终端行: 命令 (mono 一行截断, 空 title 回退 workId 前 8 位) + 取消
  Widget _bashRow(V4BackgroundWork w) {
    final title = w.title.isNotEmpty
        ? w.title
        : w.workId.length > 8
        ? w.workId.substring(0, 8)
        : w.workId;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xs,
      ),
      child: Row(
        children: [
          Icon(
            Icons.terminal_outlined,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppTextSizes.label,
                fontFamily: kMonoFont,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton(
            onPressed: () => onCancelBash(w),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.danger,
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('取消', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
