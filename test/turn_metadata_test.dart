import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_events.dart';
import 'package:zcode_app/providers/chat_provider.dart';

/// turnHeader 工作时长/文件变更元数据测试 (对齐 ZCode 桌面端 3.7.7 逆向结论)。
void main() {
  group('V4TurnHeaderRow 时间字段解析', () {
    test('完整字段: activeMs 优先于 endedAt-startedAt', () {
      final row = V4TurnHeaderRow.fromJson({
        'kind': 'turnHeader',
        'rowId': 1,
        'turnId': 't1',
        'state': 'completedSuccess',
        'startedAt': 1786800000000,
        'endedAt': 1786800123456,
        'activeMs': 95000, // 与 wall time 123s 不同, 应取 activeMs
        'fileChanges': {'additions': 42, 'deletions': 7, 'files': 3},
      });
      expect(row.startedAt, 1786800000000);
      expect(row.endedAt, 1786800123456);
      expect(row.isRunning, isFalse);
      expect(row.workedMs, 95000);
      expect(row.fileChanges?.additions, 42);
      expect(row.fileChanges?.deletions, 7);
      expect(row.fileChanges?.files, 3);
    });

    test('无 activeMs: 用 endedAt-startedAt', () {
      final row = V4TurnHeaderRow.fromJson({
        'kind': 'turnHeader',
        'rowId': 2,
        'state': 'completedSuccess',
        'startedAt': 1000000,
        'endedAt': 1062000,
      });
      expect(row.workedMs, 62000);
    });

    test('运行中: workedMs 为 null (UI 实时跳动)', () {
      final row = V4TurnHeaderRow.fromJson({
        'kind': 'turnHeader',
        'rowId': 3,
        'state': 'running',
        'startedAt': 1000000,
      });
      expect(row.isRunning, isTrue);
      expect(row.workedMs, isNull);
    });

    test('缺 endedAt 的完成态: 无时长', () {
      final row = V4TurnHeaderRow.fromJson({
        'kind': 'turnHeader',
        'rowId': 4,
        'state': 'failed',
        'startedAt': 1000000,
      });
      expect(row.workedMs, isNull);
    });
  });

  group('文件变更详情 (conversationFileChangesV4)', () {
    test('turnHeader entityId 解析 (target 定位)', () {
      final row = V4TurnHeaderRow.fromJson({
        'kind': 'turnHeader',
        'rowId': 7,
        'turnId': 't7',
        'entityId': 'header-entity-7',
        'state': 'completedSuccess',
        'fileChanges': {'additions': 0, 'deletions': 4680, 'files': 6},
      });
      expect(row.entityId, 'header-entity-7');
      expect(row.toJson()['entityId'], 'header-entity-7');
    });

    test('结果 items 解析: 清单 + patches', () {
      final items = V4FileChangeItem.listFromResult({
        'files': 2,
        'additions': 3,
        'deletions': 4680,
        'items': [
          {
            'path': 'src/game.js',
            'additions': 3,
            'deletions': 10,
            'writeCount': 2,
            'toolNames': ['Bash'],
            'patches': [
              {
                'oldStart': 1,
                'oldLines': 2,
                'newStart': 1,
                'newLines': 3,
                'lines': [' ctx', '-old', '+new', '+more'],
              },
            ],
          },
          {'path': '', 'additions': 0, 'deletions': 1},
          'garbage',
        ],
      });
      expect(items.length, 1);
      expect(items.single.path, 'src/game.js');
      expect(items.single.deletions, 10);
      expect(items.single.patches.single.lines.length, 4);
      expect(items.single.patches.single.oldStart, 1);
    });

    test('结果形状不对返回空清单', () {
      expect(V4FileChangeItem.listFromResult({}), isEmpty);
      expect(V4FileChangeItem.listFromResult({'items': 'x'}), isEmpty);
    });
  });

  group('进行中状态判定 (V4 状态兼容)', () {
    test('inputStreaming / pendingApproval 都算进行中, 过程不收起', () {
      const streaming = ToolActivity(
        toolCallId: 'a',
        toolName: 'Bash',
        status: 'inputStreaming',
      );
      const pending = ToolActivity(
        toolCallId: 'b',
        toolName: 'Edit',
        status: 'pendingApproval',
      );
      const done = ToolActivity(
        toolCallId: 'c',
        toolName: 'Read',
        status: 'success',
      );
      expect(streaming.isRunning, isTrue, reason: '工具参数流式写入中不应判定为完成');
      expect(pending.isRunning, isTrue, reason: '等待用户批准不应判定为完成');
      expect(done.isRunning, isFalse);
    });

    test('V4ToolCallRow.isRunning 含 pendingApproval', () {
      final row = V4ToolCallRow.fromJson({
        'kind': 'toolCall',
        'rowId': 9,
        'toolCallId': 'tc',
        'toolName': 'Write',
        'status': 'pendingApproval',
      });
      expect(row.isRunning, isTrue);
      expect(row.isPendingApproval, isTrue);
    });
  });
}
