import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/features/chat/widgets/activity_history.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const ws = '/activity-fixture';
const chat = ChatRef(workspacePath: ws, workspaceIdentity: ws);

class _Relay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

class _Chat extends ChatNotifier {
  _Chat()
    : super(
        _Relay(),
        chat,
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      );

  void update(List<V4BackgroundWork> works) =>
      state = ChatState(backgroundWorks: works);
}

V4BackgroundWork terminal(String status, {String id = 'work-1'}) =>
    V4BackgroundWork(
      workId: id,
      startedAt: DateTime(2026),
      title: '测试后台终端',
      status: status,
    );

void main() {
  test('never infers success from disappearance; keeps confirmed endings', () {
    final history = ChatActivityHistory();
    final active = terminal('running');
    final ended = terminal('resultPending');
    final snapshot = [terminal('failed', id: 'older')];
    final first = history.observe(
      activeAgents: [],
      backgroundWorks: [active, ...snapshot],
      messages: [],
    );
    expect(first.recent, isEmpty);
    expect(first.older.single.outcome, BackgroundActivityOutcome.failed);
    expect(
      history
          .observe(activeAgents: [], backgroundWorks: [], messages: [])
          .recent,
      isEmpty,
    );
    final confirmed = history.observe(
      activeAgents: [],
      backgroundWorks: [ended],
      messages: [],
    );
    expect(confirmed.recent.single.outcome, BackgroundActivityOutcome.ended);
    expect(confirmed.addedRecent, isTrue);
    expect(
      history
          .observe(activeAgents: [], backgroundWorks: [ended], messages: [])
          .addedRecent,
      isFalse,
    );
    history.clearRecent();
    final older = history.observe(
      activeAgents: [],
      backgroundWorks: [],
      messages: [],
    );
    expect(older.recent, isEmpty);
    expect(older.older.single.key, ('bash', 'work-1'));
  });

  testWidgets('Android chat shows running, ended, then opt-in history', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final notifier = _Chat()..update([terminal('running')]);
    final container = ProviderContainer(
      overrides: [chatProvider(chat).overrideWith((_) => notifier)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: const ChatScreen(workspaceKey: ws),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1 个终端'), findsOneWidget);
    notifier.update([terminal('resultPending')]);
    await tester.pumpAndSettle();
    expect(find.text('已结束 1'), findsOneWidget);
    await tester.tap(find.byTooltip('查看已结束的活动'));
    await tester.pumpAndSettle();
    expect(find.text('测试后台终端'), findsOneWidget);
    expect(find.text('最近结束'), findsOneWidget);
    expect(find.text('取消'), findsNothing);
    await tester.tap(find.text('收起摘要'));
    await tester.pumpAndSettle();
    expect(find.text('已结束 1'), findsNothing);
    expect(find.byTooltip('查看活动历史'), findsNothing);
    notifier.update([]);
    container.read(composerShortcutsProvider.notifier).state = {
      ComposerShortcut.active,
      ComposerShortcut.activityHistory,
    };
    await tester.pumpAndSettle();
    expect(find.byTooltip('查看活动历史'), findsOneWidget);
    await tester.tap(find.byTooltip('查看活动历史'));
    await tester.pumpAndSettle();
    expect(find.text('测试后台终端'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
