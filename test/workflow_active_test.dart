import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/core/relay/workflow_runs.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const _workspace = '/workflow-active-fixture';
const _chatRef = ChatRef(
  workspacePath: _workspace,
  workspaceIdentity: _workspace,
);
const _liveRun = {
  'runId': 'live',
  'label': '仅用于测试的工作流',
  'status': 'running',
  'currentPhase': '评审阶段',
  'phaseNames': ['设计阶段', '评审阶段', '归档阶段'],
  'usage': {'nodesUnlisted': 2, 'nodesUnlistedSettled': 1},
  'actors': [
    {
      'siteId': 'actor',
      'ordinal': 1,
      'name': '流程内审核员',
      'status': 'running',
      'sessionId': 'attached-child',
      'phaseName': '评审阶段',
    },
  ],
  'nodes': [
    {'siteId': 'node', 'ordinal': 1, 'phase': 'settled', 'phaseName': '设计阶段'},
    {'siteId': 'node', 'ordinal': 2, 'phase': 'queued', 'phaseName': '评审阶段'},
  ],
};
const _attachedAgent = {
  'childSessionId': 'attached-child',
  'subagentType': '流程内审核员',
  'title': '流程内子代理',
  'status': 'running',
};
const _independentAgent = {
  'childSessionId': 'independent-child',
  'subagentType': '独立检查员',
  'title': '独立检查任务',
  'status': 'running',
};
const _bash = {
  'workId': 'shell-fixture',
  'kind': 'bash',
  'title': '保留这个后台终端',
  'status': 'running',
};

class _FixtureRelay extends Fake implements RelayClient {
  @override
  Stream<bool> get onRpcReadyChange => const Stream.empty();
}

class _FixtureChat extends ChatNotifier {
  _FixtureChat()
    : super(
        _FixtureRelay(),
        _chatRef,
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      );

  void send(V4FramePayload payload) {
    debugHandleFrameForTest(
      V4Frame(
        topic: 'conversation/fixture',
        subscriptionId: 'fixture-subscription',
        fromSeq: 0,
        toSeq: 0,
        sentAt: DateTime.utc(2026),
        payload: payload,
      ),
    );
  }

  void sendDelta(Map<String, dynamic> delta) =>
      send(V4DeltasPayload([V4Delta.fromJson(delta)]));
}

void main() {
  test('snapshot、增量、patch 与旧端后台工作标记合并', () {
    final chat = _FixtureChat();
    addTearDown(chat.dispose);

    chat.send(
      V4SnapshotPayload(
        V4ConversationSnapshot.fromJson({
          'sessionId': 'fixture',
          'workflowRuns': {
            'revision': 1,
            'runs': [_liveRun],
          },
        }),
      ),
    );
    expect(activeWorkflowsFor(chat.state).single.label, '仅用于测试的工作流');
    expect(chat.state.workflowRuns.runs['live']?.currentPhase, '评审阶段');

    // 节点按键替换、移除 actor、currentPhase 更新。
    chat.sendDelta({
      'op': 'workflowRun.updated',
      'revision': 2,
      'runId': 'live',
      'run': {'currentPhase': '归档阶段'},
      'nodes': [
        {
          'siteId': 'node',
          'ordinal': 2,
          'phase': 'settled',
          'phaseName': '评审阶段',
        },
      ],
      'removedActors': [
        {'siteId': 'actor', 'ordinal': 1},
      ],
    });
    final updated = chat.state.workflowRuns.runs['live']!;
    expect(updated.currentPhase, '归档阶段');
    expect(updated.nodes.length, 2);
    expect(updated.actors, isEmpty);
    expect(updated.total, 4);
    expect(updated.settled, 3);

    // 旧 revision 不覆盖新状态。
    chat.sendDelta({
      'op': 'workflowRun.updated',
      'revision': 1,
      'runId': 'live',
      'run': {'currentPhase': '设计阶段'},
    });
    expect(chat.state.workflowRuns.runs['live']?.currentPhase, '归档阶段');

    // state.updated patch 替换权威工作流列表。
    final completedRun = <String, Object?>{
      ..._liveRun,
      'status': 'completed',
      'currentPhase': '归档阶段',
    };
    chat.send(
      V4DeltasPayload([
        V4StateUpdated({
          'workflowRuns': {
            'revision': 3,
            'runs': [completedRun],
          },
        }),
      ]),
    );
    expect(activeWorkflowsFor(chat.state), isEmpty);

    // 终态 run 不会被旧端同 runId 的 running 后台标记重新激活。
    chat.send(
      V4DeltasPayload([
        const V4StateUpdated({
          'backgroundWorks': [
            {
              'workId': 'live',
              'kind': 'workflow',
              'title': '仅用于测试的工作流',
              'status': 'running',
            },
          ],
        }),
      ]),
    );
    expect(activeWorkflowsFor(chat.state), isEmpty);
    expect(workflowRunsFor(chat.state)['live']?.status, 'completed');

    chat.sendDelta({
      'op': 'workflowRun.removed',
      'revision': 4,
      'runId': 'live',
    });
    expect(chat.state.workflowRuns.runs, isEmpty);
  });

  test('旧端 workflow 后台标记可单独兜底且不混入终端或子代理', () {
    final view = workflowRunsFor(
      ChatState(
        backgroundWorks: [
          V4BackgroundWork(
            workId: 'w',
            kind: 'workflow',
            title: 'legacy',
            startedAt: DateTime(2026),
          ),
          V4BackgroundWork(
            workId: 'b',
            kind: 'bash',
            startedAt: DateTime(2026),
          ),
          V4BackgroundWork(
            workId: 's',
            kind: 'subagent',
            startedAt: DateTime(2026),
          ),
        ],
      ),
    );
    expect(view.keys, ['w']);
    expect(view['w']?.isActive, isTrue);
    expect(view['w']?.total, 0);
  });

  test('工作流内子代理 id 单独归属，不计入独立子代理', () {
    const state = ChatState(
      workflowRuns: WorkflowRuns(runs: {'live': WorkflowRun(_liveRun)}),
    );
    expect(workflowOwnedSessions(state), {'attached-child'});
  });

  testWidgets('默认底部胶囊直接显示工作流计数并打开活跃清单', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final chat = _FixtureChat();
    final container = ProviderContainer(
      overrides: [chatProvider(_chatRef).overrideWith((_) => chat)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: const ChatScreen(workspaceKey: _workspace),
        ),
      ),
    );
    await tester.pumpAndSettle();
    chat.send(
      V4SnapshotPayload(
        V4ConversationSnapshot.fromJson({
          'sessionId': 'fixture',
          'backgroundWorks': [_bash],
          'subagents': {
            'running': [_attachedAgent, _independentAgent],
          },
          'workflowRuns': {
            'revision': 1,
            'runs': [_liveRun],
          },
        }),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1 个工作流'), findsOneWidget);
    expect(find.text('1 个智能体'), findsOneWidget);
    expect(find.text('1 个终端'), findsOneWidget);
    expect(find.text('2 个智能体'), findsNothing);

    await tester.tap(find.text('1 个工作流'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('运行中的工作流'), findsOneWidget);
    expect(find.text('仅用于测试的工作流'), findsOneWidget);
    expect(find.textContaining('流程内审核员'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('活跃中计入工作流但排除其子代理，详情展示阶段与流程内子代理', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final chat = _FixtureChat();
    final container = ProviderContainer(
      overrides: [chatProvider(_chatRef).overrideWith((_) => chat)],
    );
    addTearDown(container.dispose);
    container.read(composerShortcutsProvider.notifier).state = {
      ComposerShortcut.plan,
      ComposerShortcut.active,
    };

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: const ChatScreen(workspaceKey: _workspace),
        ),
      ),
    );
    await tester.pumpAndSettle();
    chat.send(
      V4SnapshotPayload(
        V4ConversationSnapshot.fromJson({
          'sessionId': 'fixture',
          'backgroundWorks': [_bash],
          'subagents': {
            'running': [_attachedAgent, _independentAgent],
          },
          'workflowRuns': {
            'revision': 1,
            'runs': [_liveRun],
          },
        }),
      ),
    );
    await tester.pumpAndSettle();
    // 1 工作流 + 1 独立子智能体 + 1 终端；流程内审核员不重复计数。
    expect(find.text('活跃中 3'), findsOneWidget);
    expect(find.text('活跃中 4'), findsNothing);

    await tester.tap(find.byTooltip('查看活跃任务'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('运行中的工作流'), findsOneWidget);
    expect(find.text('仅用于测试的工作流'), findsOneWidget);
    expect(find.textContaining('当前阶段：评审阶段'), findsOneWidget);
    expect(find.textContaining('独立检查任务', findRichText: true), findsOneWidget);
    expect(find.text('保留这个后台终端'), findsOneWidget);
    expect(find.textContaining('流程内审核员'), findsNothing);

    await tester.tap(find.text('仅用于测试的工作流'));
    await tester.pumpAndSettle();
    expect(find.text('工作流详情'), findsOneWidget);
    expect(find.text('仅用于测试的工作流'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('当前阶段：评审阶段'), findsOneWidget);
    expect(find.text('流程内审核员'), findsOneWidget);
    expect(find.text('运行中 · 评审阶段'), findsOneWidget);
    expect(find.text('设计阶段'), findsOneWidget);
    expect(find.text('评审阶段'), findsOneWidget);
    expect(find.text('归档阶段'), findsOneWidget);
    expect(find.text('已结束 · 1/1 节点'), findsOneWidget);
    expect(find.text('当前阶段 · 0/1 节点'), findsOneWidget);
    expect(find.text('未开始'), findsOneWidget);

    // 详情页跟随增量实时更新。
    chat.sendDelta({
      'op': 'workflowRun.updated',
      'revision': 2,
      'runId': 'live',
      'run': {'status': 'completed'},
      'nodes': [
        {
          'siteId': 'node',
          'ordinal': 2,
          'phase': 'settled',
          'phaseName': '评审阶段',
        },
      ],
    });
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('已完成'), findsOneWidget);
    expect(find.text('3/4 节点已结束'), findsOneWidget);
    expect(find.text('已结束 · 1/1 节点'), findsNWidgets(2));
    expect(find.text('已结束'), findsOneWidget);
    expect(find.text('运行已结束 · 评审阶段'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
