// test/commit_sheet_test.dart
// Task 4: showCommitSheet (勾选列表 / 按勾选提交 / AI 生成 / 空 message 禁用)
// 终审修复波: 提交失败弹窗保留 + AI 生成中禁用提交按钮
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/git_api.dart';
import 'package:zcode_app/features/git/widgets/commit_sheet.dart';
import 'package:zcode_app/providers/git_provider.dart';

/// git 通道的 RPC 参数是数组包裹的位置参数 (`[{...}]`), 取出里面的对象。
/// (早期版本直接传对象, 测试桩当时按 Map 解; 改成数组包裹后这些桩一直没跟上。)
Map<String, dynamic> gitArgsOf(dynamic args) {
  final inner = args is List ? (args.isEmpty ? const {} : args.first) : args;
  return Map<String, dynamic>.from(inner as Map);
}

Map<String, dynamic> _okSummary() => {
  'branchName': 'main',
  'headRefType': 'branch',
  'ahead': 0,
  'behind': 0,
};

Map<String, dynamic> _changeJson(
  String path, {
  bool isStaged = false,
  String section = 'unstaged',
}) => {
  'path': path,
  'repoRelativePath': path,
  'workspaceRelativePath': path,
  'kind': 'modified',
  'section': section,
  'added': 1,
  'removed': 0,
  'isStaged': isStaged,
  'isUntracked': false,
  'isConflicted': false,
};

/// 假 api: 记录每次 RPC args 到 [calls]; 变更 = a.dart(未暂存) + b.dart(已暂存)。
GitApi _fakeApi(Map<String, Map<String, dynamic>> calls) =>
    GitApi((channel, method, args) async {
      calls[method] = gitArgsOf(args);
      if (method == 'getRepositorySummary') return _okSummary();
      if (method == 'getChanges') {
        return {
          'changes': [
            _changeJson('a.dart'),
            _changeJson('b.dart', isStaged: true, section: 'staged'),
          ],
        };
      }
      if (method == 'generateCommitMessage') return {'message': 'feat: ai'};
      if (method == 'commit') return {'commitHash': 'h1'};
      return <String, dynamic>{};
    });

Future<void> _pumpSheet(
  WidgetTester tester,
  Map<String, Map<String, dynamic>> calls, {
  GitApi? api,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        gitProvider(const GitRef(workspacePath: '/ws')).overrideWith(
          (ref) => GitController(
            const GitRef(workspacePath: '/ws'),
            api ?? _fakeApi(calls),
          ),
        ),
      ],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showCommitSheet(
                  context,
                  ref,
                  const GitRef(workspacePath: '/ws'),
                ),
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('OPEN'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('弹出后渲染勾选列表, 默认全选 (勾选计数 = 变更数)', (tester) async {
    await _pumpSheet(tester, {});
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    final tiles = tester
        .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
        .toList();
    expect(tiles.every((t) => t.value == true), isTrue);
  });

  testWidgets('勾掉一个文件提交 → commit 收到剩余 paths, 弹窗关闭', (tester) async {
    final calls = <String, Map<String, dynamic>>{};
    await _pumpSheet(tester, calls);
    await tester.tap(find.text('b.dart'));
    await tester.pumpAndSettle();
    // message 必填 (空则提交按钮禁用), 先填入再提交。
    await tester.enterText(find.byType(TextField), 'test: msg');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '提交'));
    await tester.pumpAndSettle();
    expect(calls['commit']?['paths'], ['a.dart']);
    expect(find.byType(CheckboxListTile), findsNothing); // 提交成功 → 弹窗已关
  });

  testWidgets('点 AI 生成 → TextField 填入假返回 message', (tester) async {
    await _pumpSheet(tester, {});
    await tester.tap(find.byIcon(Icons.auto_awesome));
    await tester.pumpAndSettle();
    expect(find.text('feat: ai'), findsOneWidget);
  });

  testWidgets('message 为空时提交按钮 onPressed == null; 输入后可用', (tester) async {
    await _pumpSheet(tester, {});
    FilledButton btnOf() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '提交'));
    expect(btnOf().onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'fix: x');
    await tester.pumpAndSettle();
    expect(btnOf().onPressed, isNotNull);
  });

  // 契约 (task-7-brief:16): summary.isDetached=true → 提交弹窗不提供
  // 「提交后推送」入口 (detached 下服务端 push 必拒); summary 为 null
  // 时保持显示, 由服务端兜底 (fix round 2)。
  testWidgets('detached HEAD: 提交弹窗不应提供「提交后推送」入口', (tester) async {
    final calls = <String, Map<String, dynamic>>{};
    final api = GitApi((channel, method, args) async {
      calls[method] = gitArgsOf(args);
      if (method == 'getRepositorySummary') {
        // detached: headRefType 非 'branch' (与 branchName 不同时为 null)。
        return <String, dynamic>{
          'branchName': null,
          'trackingBranchName': null,
          'headRefType': 'commit',
          'ahead': 0,
          'behind': 0,
        };
      }
      if (method == 'getChanges') {
        return {
          'changes': [_changeJson('a.dart')],
        };
      }
      return <String, dynamic>{};
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gitProvider(const GitRef(workspacePath: '/ws')).overrideWith(
            (ref) => GitController(const GitRef(workspacePath: '/ws'), api),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showCommitSheet(
                    context,
                    ref,
                    const GitRef(workspacePath: '/ws'),
                  ),
                  child: const Text('OPEN'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();
    // 契约: detached 时 push 入口不可达 → 「提交后推送」不得出现。
    expect(find.text('提交后推送'), findsNothing);
  });

  // 终审修复 #2: commit RPC 抛错 → commitAndMaybePush 返回 false,
  // 弹窗保留且已输入的 message / 勾选不丢 (错误走 SnackBar 链路)。
  testWidgets('提交失败 (RPC 抛错) → 弹窗保留且 message 输入不丢', (tester) async {
    final api = GitApi((channel, method, args) async {
      if (method == 'getRepositorySummary') return _okSummary();
      if (method == 'getChanges') {
        return {
          'changes': [_changeJson('a.dart')],
        };
      }
      if (method == 'commit') throw Exception('nothing to commit');
      return <String, dynamic>{};
    });
    await _pumpSheet(tester, {}, api: api);
    await tester.enterText(find.byType(TextField), 'fix: keep me');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '提交'));
    await tester.pumpAndSettle();
    // 弹窗仍在 (未 pop), 输入内容原样保留。
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(find.widgetWithText(TextField, 'fix: keep me'), findsOneWidget);
  });

  // 终审修复 #4: AI 生成进行中 (busyOps 含 'ai') → 提交按钮禁用。
  testWidgets('AI 生成中 → 提交按钮 onPressed == null, 生成结束恢复', (tester) async {
    final gate = Completer<void>();
    final api = GitApi((channel, method, args) async {
      if (method == 'getRepositorySummary') return _okSummary();
      if (method == 'getChanges') {
        return {
          'changes': [_changeJson('a.dart')],
        };
      }
      if (method == 'generateCommitMessage') {
        await gate.future; // 挂起, 保持 'ai' busy 态
        return {'message': 'feat: ai'};
      }
      return <String, dynamic>{};
    });
    await _pumpSheet(tester, {}, api: api);
    await tester.enterText(find.byType(TextField), 'wip: msg');
    await tester.pumpAndSettle();
    FilledButton btnOf() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '提交'));
    expect(btnOf().onPressed, isNotNull);
    await tester.tap(find.byIcon(Icons.auto_awesome));
    await tester.pump(); // 只 pump 一帧: spinner 未停, 不能 pumpAndSettle
    expect(btnOf().onPressed, isNull); // 生成中禁用
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('feat: ai'), findsOneWidget);
    expect(btnOf().onPressed, isNotNull); // 生成结束恢复可用
  });
}
