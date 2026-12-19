import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zcode_app/features/chat/widgets/frozen_markdown.dart';
import 'package:zcode_app/features/chat/widgets/message_bubble.dart';
import 'package:zcode_app/providers/chat_provider.dart';
import 'package:zcode_app/shared/widgets/markdown_table_tools.dart';

Widget host(String source, {bool live = false}) => MaterialApp(
  theme: ThemeData(platform: TargetPlatform.android),
  home: Scaffold(
    body: SingleChildScrollView(
      child: FrozenTailMarkdown(
        data: source,
        isLive: live,
        ink: Colors.black,
        codeBg: Colors.grey,
      ),
    ),
  ),
);

const sample = '| 标题 | 第二列 |\n|---|---|\n| **你好**, "表格" | A\\|B |';

void main() {
  test('parse escaped pipe, formatted Chinese and ignore fenced code', () {
    expect(chatMarkdownTables(sample).single, [
      ['标题', '第二列'],
      ['你好, "表格"', 'A|B'],
    ]);
    expect(chatMarkdownTables('```md\n$sample\n```'), isEmpty);
  });

  test(
    'CSV encodes BOM, quotes, newlines and spreadsheet formula prefixes',
    () {
      expect(
        chatTableCsv([
          ['你好', 'a"b', 'a\nb', ' =x', '@x', '＋x'],
        ]),
        '\uFEFF"你好","a""b","a\nb","\' =x","\'@x","\'＋x"\r\n',
      );
    },
  );

  test('shares the named UTF-8 CSV with the share plugin', () async {
    final rows = chatMarkdownTables(sample).single;
    const rect = Rect.fromLTWH(120, 12, 44, 44);
    final payload = chatTableShareParams(rows, rect);
    expect(payload.sharePositionOrigin, rect);
    expect(payload.fileNameOverrides, ['zcode-table.csv']);
    expect(payload.files!.single.mimeType, 'text/csv');
    expect(
      await payload.files!.single.readAsBytes(),
      utf8.encode(chatTableCsv(rows)),
    );
  });

  testWidgets('assistant chat bubble keeps Markdown and opens table preview', (
    tester,
  ) async {
    final theme = ThemeData(platform: TargetPlatform.android);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: MessageBubble(
            message: DisplayMessage(
              id: 'agent',
              role: 'assistant',
              content: sample,
            ),
            theme: theme,
            workspacePath: '/workspace',
          ),
        ),
      ),
    );
    final button = find.text('预览表格');
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(ChatTablePreview), findsOneWidget);
    expect(find.text('A|B'), findsOneWidget);
  });

  testWidgets('each table opens its matching preview', (tester) async {
    const source = '$sample\n\n| 另一表 |\n|---|\n| 独立内容 |';
    await tester.pumpWidget(host(source));
    expect(find.text('预览表格 1'), findsOneWidget);
    await tester.tap(find.text('预览表格 2'));
    await tester.pumpAndSettle();
    expect(find.text('独立内容'), findsOneWidget);
    expect(find.text('A|B'), findsNothing);
  });

  testWidgets('preview, clipboard, visible native share action and return', (
    tester,
  ) async {
    MethodCall? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(host(sample));
    await tester.tap(find.text('预览表格'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatTablePreview), findsOneWidget);
    expect(find.text('A|B'), findsOneWidget);
    expect(find.byTooltip('分享 CSV'), findsOneWidget);
    await tester.tap(find.byTooltip('复制表格'));
    await tester.pumpAndSettle();
    expect(copied?.arguments, {'text': '标题\t第二列\n你好, "表格"\tA|B'});
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('预览表格'), findsOneWidget);
  });

  testWidgets('export shares a CSV file without altering copied cell text', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    ShareParams? shared;
    MethodCall? clipboard;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = call;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    const value = '\u200b=1+1';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: ChatTablePreview(
          rows: const [
            ['值'],
            [value],
          ],
          shareCsv: (params) async {
            shared = params;
            return ShareResult.unavailable;
          },
        ),
      ),
    );
    await tester.tap(find.byTooltip('复制表格'));
    await tester.pumpAndSettle();
    expect(clipboard?.arguments, {'text': '值\n$value'});
    await tester.tap(find.byTooltip('分享 CSV'));
    await tester.pumpAndSettle();
    expect(shared?.fileNameOverrides, ['zcode-table.csv']);
    final file = shared!.files!.single;
    expect(file.mimeType, 'text/csv');
    expect(
      await file.readAsBytes(),
      utf8.encode('\uFEFF"值"\r\n"\'$value"\r\n'),
    );
  });

  testWidgets('no action on non-tables or unfinished stream', (tester) async {
    await tester.pumpWidget(host('不是表格 A | B'));
    expect(find.text('预览表格'), findsNothing);
    await tester.pumpWidget(host(sample, live: true));
    expect(find.text('预览表格'), findsNothing);
  });

  testWidgets('wide preview scrolls horizontally and builds rows lazily', (
    tester,
  ) async {
    final rows = List.generate(100, (i) => List.generate(10, (j) => '$i:$j'));
    await tester.pumpWidget(MaterialApp(home: ChatTablePreview(rows: rows)));
    final scrollables = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .toList();
    final horizontal = scrollables.firstWhere(
      (s) => axisDirectionToAxis(s.axisDirection) == Axis.horizontal,
    );
    final vertical = scrollables.firstWhere(
      (s) => axisDirectionToAxis(s.axisDirection) == Axis.vertical,
    );
    expect(horizontal.position.maxScrollExtent, greaterThan(0));
    expect(find.text('99:0'), findsNothing);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    expect(horizontal.position.pixels, greaterThan(0));
    expect(vertical.position.maxScrollExtent, greaterThan(0));
  });
}
