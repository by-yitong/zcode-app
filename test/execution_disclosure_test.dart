import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/chat/widgets/message_bubble.dart';
import 'package:zcode_app/features/chat/widgets/plan_card.dart';
import 'package:zcode_app/features/chat/widgets/work_history.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const shell = ToolActivity(
  toolCallId: 'fixture-tool',
  toolName: 'Bash',
  status: 'running',
  input: {'command': 'echo synthetic-only'},
);
const synthPlan = ToolActivity(
  toolCallId: 'fixture-plan',
  toolName: 'ExitPlanMode',
  status: 'pendingApproval',
  input: {'plan': 'Review this fixture'},
);

Widget screen({
  List<MessagePart> parts = const [],
  bool running = true,
  bool auto = false,
  bool legacy = false,
  bool interrupted = false,
  bool reduceMotion = false,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: MessageBubble(
        message: DisplayMessage(
          id: 'fixture-turn',
          role: 'assistant',
          content: legacy ? '旧版正文' : '',
          isStreaming: running,
          interrupted: interrupted,
          parts: parts,
          thought: legacy ? '旧版思考片段' : null,
          activities: legacy ? const [shell] : const [],
        ),
        autoExpandExecution: auto,
        theme: ThemeData(),
        workspacePath: '/fixture',
      ),
    ),
  ),
);

void main() {
  const mixed = [
    ThoughtPart('前面想法'),
    TextPart('正文第一段'),
    StepPart(false),
    ToolPart(shell),
    ThoughtPart('后面想法'),
    TextPart('正文第二段'),
    ToolPart(shell),
    ThoughtPart('仍在运行'),
  ];

  testWidgets('all diagnostics collapse, prose remains and plan is outside', (
    tester,
  ) async {
    await tester.pumpWidget(
      screen(parts: [...mixed, const ToolPart(synthPlan)]),
    );
    expect(find.byType(PlanCard), findsOneWidget);
    expect(find.text('工作中'), findsOneWidget);
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    expect(find.text('正文第一段', findRichText: true), findsOneWidget);
    expect(find.text('正文第二段', findRichText: true), findsOneWidget);
    expect(find.text('思考过程'), findsNothing);
    expect(find.textContaining('Bash'), findsNothing);
    await tester.ensureVisible(find.text('工作中'));
    await tester.tap(find.text('工作中'));
    await tester.pump();
    expect(find.text('思考过程'), findsNWidgets(3));
    expect(find.textContaining('Bash'), findsWidgets);

    await tester.pumpWidget(screen(parts: mixed, running: false));
    expect(find.byType(ZWorkIndicator), findsNothing);
    expect(find.text('思考过程'), findsNWidgets(3));
    await tester.tap(find.text('已工作'));
    await tester.pumpAndSettle();
    expect(find.text('思考过程'), findsNothing);
  });

  testWidgets('the work indicator appears before the first event', (
    tester,
  ) async {
    await tester.pumpWidget(screen());
    expect(find.text('工作中'), findsOneWidget);
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 5200));
    await tester.pumpWidget(screen(parts: mixed));
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    expect(find.text('思考过程'), findsNothing);
    await tester.pumpWidget(
      screen(parts: mixed, running: false, interrupted: true),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ZWorkIndicator), findsNothing);
    expect(find.text('已停止'), findsOneWidget);
  });

  testWidgets('Z schedules animation frames only while motion is enabled', (
    tester,
  ) async {
    await tester.pumpWidget(screen());
    await tester.pump(const Duration(seconds: 5));
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.pumpWidget(screen(reduceMotion: true));
    await tester.pumpAndSettle();
    expect(find.byType(ZWorkIndicator), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(screen(running: false));
    await tester.pumpAndSettle();
    expect(find.byType(ZWorkIndicator), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('legacy cache groups tools and auto-expand is opt-in', (
    tester,
  ) async {
    await tester.pumpWidget(screen(legacy: true, reduceMotion: true));
    expect(find.text('思考过程'), findsNothing);
    expect(find.textContaining('Bash'), findsNothing);
    // In reduced-motion mode the decorative Z is static and can settle.
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      screen(legacy: true, auto: true, reduceMotion: true),
    );
    expect(find.text('旧版思考片段'), findsOneWidget);
    expect(find.textContaining('Bash'), findsWidgets);
  });
}
