import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';
import 'thought_block.dart';

class TurnStatusLine extends StatefulWidget {
  final bool running;
  final bool interrupted;
  final int? workedMs;
  final DateTime? startedAt;
  final ThemeData theme;

  /// 折叠历史的展开态 (显示旋转箭头); null = 不作为折叠头
  final bool? expanded;
  final VoidCallback? onToggle;

  const TurnStatusLine({
    super.key,
    required this.running,
    this.interrupted = false,
    required this.workedMs,
    required this.startedAt,
    required this.theme,
    this.expanded,
    this.onToggle,
  });

  @override
  State<TurnStatusLine> createState() => TurnStatusLineState();
}

class TurnStatusLineState extends State<TurnStatusLine> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant TurnStatusLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.running != widget.running ||
        oldWidget.startedAt != widget.startedAt) {
      _syncTicker();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// 运行中且有起点 → 每秒跳动刷新 "工作中 X"
  void _syncTicker() {
    _ticker?.cancel();
    _ticker = null;
    if (widget.running && widget.startedAt != null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final ms =
        widget.workedMs ??
        (widget.running && widget.startedAt != null
            ? DateTime.now().difference(widget.startedAt!).inMilliseconds
            : null);
    final duration = ms != null ? formatWorkDuration(ms) : '';
    final label = widget.running
        ? (duration.isEmpty ? '工作中' : '工作中 $duration')
        : '${widget.interrupted ? '已停止' : '已工作'}${duration.isEmpty ? '' : ' $duration'}';

    final color = theme.colorScheme.onSurfaceVariant;
    return Semantics(
      button: widget.onToggle != null,
      expanded: widget.expanded,
      child: InkWell(
        onTap: widget.onToggle,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              if (widget.running) ...[
                const ZWorkIndicator(),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: AppTextSizes.label, color: color),
                ),
              ),
              if (widget.expanded != null) ...[
                const SizedBox(width: 4),
                Icon(
                  widget.expanded! ? Icons.expand_more : Icons.chevron_right,
                  size: 16,
                  color: color,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 参考桌面端的粒子云与 Z 字切换，不依赖资源文件或网络。
class ZWorkIndicator extends StatelessWidget {
  const ZWorkIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: 22,
          child: MediaQuery.disableAnimationsOf(context)
              ? CustomPaint(painter: _ZWorkPainter(color))
              : _AnimatedZWork(color),
        ),
      ),
    );
  }
}

class _AnimatedZWork extends StatefulWidget {
  const _AnimatedZWork(this.color);
  final Color color;

  @override
  State<_AnimatedZWork> createState() => _AnimatedZWorkState();
}

class _AnimatedZWorkState extends State<_AnimatedZWork>
    with SingleTickerProviderStateMixin {
  late final AnimationController _cycle;

  @override
  void initState() {
    super.initState();
    _cycle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 8000),
    )..repeat();
  }

  @override
  void dispose() {
    _cycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _ZWorkPainter(widget.color, _cycle));
}

class _ZWorkPainter extends CustomPainter {
  _ZWorkPainter(this.color, [this.cycle]) : super(repaint: cycle);
  final Color color;
  final Animation<double>? cycle;

  static final List<Offset> _letter = [
    for (var y = 0; y < 7; y++)
      for (var x = 0; x < 7; x++)
        if (y == 0 || y == 6 || x == 6 - y) Offset(4 + x * 2.3, 4 + y * 2.3),
  ];
  static final _cloud = [
    for (var i = 0; i < 38; i++)
      (
        latitude: math.acos(1 - 2 * (i + 0.5) / 38),
        longitude: i * math.pi * (3 - math.sqrt(5)),
      ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 22, size.height / 22);
    final paint = Paint()..color = color;
    final phase = cycle?.value;
    if (phase == null) {
      for (final dot in _letter) {
        canvas.drawCircle(dot, 0.82, paint);
      }
    } else {
      final amount = switch (phase) {
        < 0.48 => 0.0,
        < 0.68 => Curves.easeInOut.transform((phase - 0.48) / 0.20),
        < 0.84 => 1.0,
        _ => 1 - Curves.easeInOut.transform((phase - 0.84) / 0.16),
      };
      for (var i = 0; i < _cloud.length; i++) {
        final dot = _cloud[i];
        final phi = dot.longitude + phase * 6 * math.pi;
        final r = math.sin(dot.latitude);
        final depth = (1 + r * math.cos(phi)) / 2;
        final from = Offset(
          11 + 8 * r * math.sin(phi),
          11 + 8 * math.cos(dot.latitude),
        );
        final letterDot = i < _letter.length;
        final to = letterDot ? _letter[i] : from;
        final alpha =
            (0.20 + depth * 0.58) * (1 - amount) + (letterDot ? amount : 0);
        paint.color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
        canvas.drawCircle(Offset.lerp(from, to, amount)!, 0.72, paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ZWorkPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.cycle != cycle;
}

/// 只在展开时构建该轮的执行详情。
class WorkHistory extends StatefulWidget {
  final DisplayMessage message;
  final ThemeData theme;
  final bool defaultOpen;
  final WidgetBuilder? contentBuilder;

  const WorkHistory({
    super.key,
    required this.message,
    required this.theme,
    required this.defaultOpen,
    required this.contentBuilder,
  });

  @override
  State<WorkHistory> createState() => WorkHistoryState();
}

class WorkHistoryState extends State<WorkHistory> {
  bool? _userOpen;

  @override
  Widget build(BuildContext context) {
    final builder = widget.contentBuilder;
    final open = builder != null && (_userOpen ?? widget.defaultOpen);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TurnStatusLine(
            running: widget.message.isStreaming,
            interrupted: widget.message.interrupted,
            workedMs: widget.message.workedMs,
            startedAt: widget.message.turnStartedAt,
            theme: widget.theme,
            expanded: builder == null ? null : open,
            onToggle: builder == null
                ? null
                : () => setState(() => _userOpen = !open),
          ),
          if (open) Builder(builder: builder),
        ],
      ),
    );
  }
}

/// 思考过程折叠块 (ZCode 风格: 可带耗时, 左侧发丝线, 弱化墨色)
