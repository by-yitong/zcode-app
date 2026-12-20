import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/relay/workflow_runs.dart';
import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/widgets/app_section_header.dart';

/// 工作流阶段顺序: phaseNames / phases / currentPhase / 节点所属阶段。
List<String> workflowStagesFor(WorkflowRun run) {
  final stages = <String>{};
  final phaseNames = run.data['phaseNames'];
  if (phaseNames is List) {
    for (final phase in phaseNames.whereType<String>()) {
      if (phase.isNotEmpty) stages.add(phase);
    }
  }
  for (final phase in run.phases) {
    final name = workflowText(phase['name']);
    if (name.isNotEmpty) stages.add(name);
  }
  if (run.currentPhase.isNotEmpty) stages.add(run.currentPhase);
  for (final node in run.nodes) {
    final name = workflowText(node['phaseName']);
    if (name.isNotEmpty) stages.add(name);
  }
  return stages.toList(growable: false);
}

/// 工作流内子代理状态文案 (未结束的工作流才显示运行中/等待中)。
String workflowActorStatusLabel(String status, bool runActive) =>
    switch (status) {
      'running' || 'executing' => runActive ? '运行中' : '运行已结束',
      'waiting' || 'queued' || 'pending' => runActive ? '等待中' : '未执行',
      'completed' || 'success' || 'idle' => '已结束',
      'failed' || 'error' || 'errored' => '失败',
      'stopped' || 'cancelled' => '已停止',
      _ => '状态未知',
    };

/// 工作流详情页 — 名称、当前阶段、阶段列表与流程内子代理。
///
/// 只消费会话快照/增量里的工作流状态, 不重放历史事件。
class WorkflowRunDetailScreen extends ConsumerWidget {
  final WorkflowRun initial;
  final ChatRef? chatRef;

  const WorkflowRunDetailScreen({
    super.key,
    required this.initial,
    this.chatRef,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    var run = initial;
    final chat = chatRef;
    if (chat != null) {
      final state = ref.watch(chatProvider(chat));
      run = workflowRunsFor(state)[initial.id]?.withSummary(initial) ?? initial;
    }
    final stages = workflowStagesFor(run);
    final current = stages.indexOf(run.currentPhase);
    final actors = workflowActorsFor(run, const []);
    final statusColor = run.status == 'errored' ? cs.error : cs.primary;

    return Scaffold(
      appBar: AppBar(title: const Text('工作流详情')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.xl,
          ),
          children: [
            Text(
              run.label,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: AppTextSizes.headline,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _StatusPill(label: run.statusLabel, color: statusColor),
                if (run.currentPhase.isNotEmpty)
                  Text(
                    '当前阶段：${run.currentPhase}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                if (run.total > 0)
                  Text(
                    '${run.settled}/${run.total} 节点已结束',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            if (run.error.isNotEmpty) ...[
              const AppSectionHeader(title: '失败信息'),
              Text(
                run.error,
                style: theme.textTheme.bodyMedium?.copyWith(color: cs.error),
              ),
            ],
            if (run.result.isNotEmpty) ...[
              const AppSectionHeader(title: '结果摘要'),
              Text(
                run.result,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: cs.onSurface,
                ),
              ),
            ],
            if (actors.isNotEmpty) ...[
              AppSectionHeader(title: '子代理 · ${actors.length}'),
              for (var i = 0; i < actors.length; i++)
                _actorRow(theme, actors[i], run, i),
            ],
            const AppSectionHeader(title: '阶段'),
            if (stages.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Text(
                  '暂无阶段信息',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (var i = 0; i < stages.length; i++)
                _stageRow(theme, run, stages[i], i, current),
          ],
        ),
      ),
    );
  }

  Widget _actorRow(
    ThemeData theme,
    Map<String, dynamic> actor,
    WorkflowRun run,
    int index,
  ) {
    final cs = theme.colorScheme;
    final rawName = workflowText(actor['name']).trim();
    final name = rawName.isNotEmpty ? rawName : '子代理 ${index + 1}';
    final phase = workflowText(actor['phaseName']);
    final sessionId = workflowText(actor['sessionId']).trim();
    final rawStatus = workflowText(actor['status']);
    final active =
        run.isActive && (rawStatus == 'running' || rawStatus == 'executing');
    final subtitle = [
      workflowActorStatusLabel(rawStatus, run.isActive),
      if (phase.isNotEmpty) phase,
      if (sessionId.isEmpty) '暂无会话',
    ].join(' · ');
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        Icons.smart_toy_outlined,
        size: 20,
        color: active ? cs.primary : cs.onSurfaceVariant,
      ),
      title: Text(
        name,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    );
  }

  Widget _stageRow(
    ThemeData theme,
    WorkflowRun run,
    String phase,
    int index,
    int current,
  ) {
    final cs = theme.colorScheme;
    final nodes = run.nodes
        .where((node) => workflowText(node['phaseName']) == phase)
        .toList();
    final settled = nodes.where((node) => node['phase'] == 'settled').length;
    final now = run.isActive && current == index;
    final done =
        !now &&
        (run.status == 'completed' ||
            (nodes.isNotEmpty && settled == nodes.length));
    final tint = now || done ? cs.primary : cs.onSurfaceVariant;
    final meta = [
      if (now) '当前阶段' else if (done) '已结束' else '未开始',
      if (nodes.isNotEmpty) '$settled/${nodes.length} 节点',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: AppSpacing.xl,
            height: AppSpacing.xl,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tint.withValues(alpha: now ? 0.20 : 0.10),
            ),
            child: done
                ? Icon(Icons.check_rounded, size: 14, color: tint)
                : Text(
                    '${index + 1}',
                    style: theme.textTheme.labelSmall?.copyWith(color: tint),
                  ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  phase,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: now ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  meta.join(' · '),
                  style: theme.textTheme.labelSmall?.copyWith(color: tint),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 3,
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
