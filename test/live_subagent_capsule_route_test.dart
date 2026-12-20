import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/providers/chat_provider.dart';

const _workspace = '/live-capsule-fixture';
const _chatRef = ChatRef(
  workspacePath: _workspace,
  workspaceIdentity: _workspace,
);
const _agent = {
  'childSessionId': 'fixture-child',
  'subagentType': 'Explore',
  'title': '未出现在聊天记录的子智能体',
  'status': 'blocked',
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
}

void main() {
  testWidgets(
    'Android capsule counts live subagents and leaves Bash independent',
    (tester) async {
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
      expect(find.byTooltip('查看活跃任务'), findsNothing);

      chat.send(
        V4SnapshotPayload(
          V4ConversationSnapshot.fromJson({
            'sessionId': 'fixture',
            'backgroundWorks': [_bash],
            'subagents': {
              'running': [_agent],
            },
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('活跃中 2'), findsOneWidget);
      await tester.tap(find.byTooltip('查看活跃任务'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.textContaining('未出现在聊天记录的子智能体', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('等待中'), findsOneWidget);
      expect(find.text('保留这个后台终端'), findsOneWidget);
      Navigator.of(tester.element(find.text('等待中'))).pop();
      await tester.pumpAndSettle();

      chat.send(
        V4DeltasPayload([
          V4Delta.fromJson({
            'op': 'state.updated',
            'patch': {
              'subagents': {'running': []},
            },
          }),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('活跃中 2'), findsNothing);
      expect(find.text('活跃中 1'), findsOneWidget);
      // A reconnect may offer current state but no message rows. Keep the
      // previously visible history without leaving its old active badge behind.
      chat.send(
        V4SnapshotPayload(
          V4ConversationSnapshot.fromJson({
            'sessionId': 'fixture',
            'rows': {
              'window': [
                {
                  'kind': 'userInput',
                  'rowId': 1,
                  'turnId': 'fixture-turn',
                  'text': '这条旧消息仍然可见',
                },
              ],
            },
            'subagents': {
              'running': [_agent],
            },
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('活跃中 1'), findsOneWidget);
      expect(find.text('这条旧消息仍然可见'), findsOneWidget);

      chat.send(
        V4SnapshotPayload(
          V4ConversationSnapshot.fromJson({
            'sessionId': 'fixture',
            'subagents': {'running': []},
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('查看活跃任务'), findsNothing);
      expect(find.text('这条旧消息仍然可见'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
