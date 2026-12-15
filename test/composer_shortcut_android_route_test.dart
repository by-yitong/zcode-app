import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/features/chat/screens/chat_screen.dart';
import 'package:zcode_app/features/chat/widgets/plan_list.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/providers/chat_provider.dart';
import 'package:zcode_app/providers/git_provider.dart';

const ws = '/composer-fixture';
const chat = ChatRef(workspacePath: ws, workspaceIdentity: ws);
const gitRef = GitRef(workspacePath: ws, workspaceIdentity: ws);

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
      ) {
    state = const ChatState(
      plan: [PlanItem(content: '测试步骤', status: TodoStatus.inProgress)],
    );
  }
}

void main() {
  testWidgets(
    'optional capsules move plan and fetch Git stats only when opted in',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      var reads = 0;
      final container = ProviderContainer(
        overrides: [
          chatProvider(chat).overrideWith((_) => _Chat()),
          gitAvailabilityProvider(ws).overrideWith((_) async => true),
          composerGitStatsProvider(gitRef).overrideWith((_) async {
            reads++;
            return (files: 2, added: 5, removed: 3);
          }),
        ],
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
      await tester.pumpAndSettle();
      expect(find.byType(PlanList), findsOneWidget);
      expect(reads, 0);

      container.read(composerShortcutsProvider.notifier).state = {
        ComposerShortcut.plan,
        ComposerShortcut.files,
      };
      await tester.pumpAndSettle();
      expect(find.byType(PlanList), findsNothing);
      expect(find.text('2 个变更 +5 −3'), findsOneWidget);
      expect(find.byTooltip('查看任务进度'), findsOneWidget);
      expect(reads, 1);
      await tester.tap(find.byTooltip('查看任务进度'));
      await tester.pumpAndSettle();
      expect(find.text('测试步骤'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
