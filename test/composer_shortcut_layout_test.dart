import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zcode_app/features/chat/widgets/composer_status.dart';
import 'package:zcode_app/features/settings/screens/composer_shortcut_settings_screen.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/providers/chat_provider.dart';

Widget bar({double scale = 1}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: ComposerStatusBar(
      plan: const [PlanItem(content: '任务', status: TodoStatus.inProgress)],
      responding: true,
      active: 12,
      changes: (files: 173, added: 22206, removed: 77),
      onPlan: () {},
      onAgents: () {},
      onChanges: () {},
    ),
  ),
);

void main() {
  testWidgets(
    'fits in one centered row with no horizontal scrolling when wide',
    (tester) async {
      await tester.pumpWidget(bar());
      await tester.pumpAndSettle();
      final state = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(state.position.maxScrollExtent, 0);
      expect(
        tester.getTopLeft(find.text('活跃中 12')).dy,
        tester.getTopLeft(find.text('处理中 0/1')).dy,
      );
      expect(find.text('173 个变更 +22206 −77'), findsOneWidget);
    },
  );

  testWidgets(
    'only an overflowing row peeks on both sides and can scroll end-to-end',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(bar(scale: 1.35));
      await tester.pumpAndSettle();
      final state = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(state.position.pixels, greaterThan(0));
      expect(state.position.pixels, lessThan(state.position.maxScrollExtent));
      final rail = find.byKey(const ValueKey('composer-shortcut-scroll'));
      await tester.drag(rail, const Offset(-280, 0));
      await tester.pumpAndSettle();
      expect(
        state.position.pixels,
        closeTo(state.position.maxScrollExtent, .01),
      );
      await tester.drag(rail, const Offset(280, 0));
      await tester.pumpAndSettle();
      expect(state.position.pixels, closeTo(0, .01));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('three switches persist independently and all can be disabled', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(composerShortcutsFromPrefs(prefs), defaultComposerShortcuts);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ComposerShortcutSettingsScreen()),
      ),
    );
    for (final item in ComposerShortcut.values.where(
      defaultComposerShortcuts.contains,
    )) {
      await tester.tap(find.text(item.label));
      await tester.pumpAndSettle();
      expect(composerShortcutsFromPrefs(prefs).contains(item), isFalse);
    }
    expect(composerShortcutsFromPrefs(prefs), isEmpty);
    await tester.tap(find.text('文件变更'));
    await tester.pumpAndSettle();
    expect(composerShortcutsFromPrefs(prefs), {ComposerShortcut.files});
  });
}
