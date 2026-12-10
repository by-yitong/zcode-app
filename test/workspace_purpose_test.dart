import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/data/models/workspace.dart';

/// 3.16 workspacePurpose 解析 + 项目列表过滤 (对齐网页「对话」分区)
void main() {
  group('Workspace.workspacePurpose', () {
    test("purpose=conversation → isConversation=true, 不进项目列表", () {
      final resp = {
        'result': {
          'workspaces': [
            {
              'workspacePath': '/home/u/proj-a',
              'kind': 'local',
              'workspacePurpose': 'project',
            },
            {
              'workspacePath': '/home/u/.zcode/workspace/draft-abc123',
              'kind': 'local',
              'workspacePurpose': 'conversation',
            },
          ],
        },
      };
      final list = Workspace.parseList(resp);
      expect(list.length, 1);
      expect(list.first.workspacePath, '/home/u/proj-a');
      expect(list.first.isConversation, isFalse);
    });

    test('旧协议无 purpose 键 → 全部保留 (兼容 <3.16)', () {
      final resp = {
        'result': {
          'workspaces': [
            {'workspacePath': '/a', 'kind': 'local'},
            {'workspacePath': '/b', 'kind': 'remote'},
          ],
        },
      };
      expect(Workspace.parseList(resp).length, 2);
    });

    test('非法 purpose 值 → 当 null 处理 (不误过滤)', () {
      final w = Workspace.fromJson({
        'workspacePath': '/x',
        'workspacePurpose': 'weird-value',
      });
      expect(w.purpose, isNull);
      expect(w.isConversation, isFalse);
    });

    test('purpose 缺省但路径是 draft- 形态 → 仍保留 (以服务端字段为准)', () {
      // 3.16 一定带 purpose; 只按字段过滤, 不按路径猜 — 避免误伤
      // 用户真实名为 draft-xxx 的项目
      final w = Workspace.fromJson({
        'workspacePath': '/home/u/draft-looks-like',
      });
      expect(w.isConversation, isFalse);
    });
  });

  group('Task.hostId (readTree 行自带, bridge-open 切窗用)', () {
    test('fromJson 解析 hostId (本地任务为 local)', () {
      final t = Task.fromJson({
        'taskId': 't1',
        'workspacePath': '/home/u/proj-a',
        'hostId': 'local',
        'projectId': 'p1',
      });
      expect(t.hostId, 'local');
      expect(t.projectId, 'p1');
    });

    test('hostId 缺省 → null (旧链路 bootstrap 任务)', () {
      final t = Task.fromJson({'taskId': 't2', 'workspacePath': '/a'});
      expect(t.hostId, isNull);
    });

    test('parseTreeTasks 保留每行 hostId, copyWith 透传', () {
      final tasks = Task.parseTreeTasks({
        'tasks': [
          {'taskId': 'a', 'workspacePath': '/p1', 'hostId': 'local'},
          {
            'taskId': 'b',
            'workspacePath': '/remote/p2',
            'hostId': 'host-uuid-1',
          },
        ],
      });
      expect(tasks.map((t) => t.hostId).toList(), ['local', 'host-uuid-1']);
      expect(tasks.last.copyWith(title: '新标题').hostId, 'host-uuid-1');
    });
  });

  group('开桥用的活跃工作区 (桌面端只开着草稿对话的场景)', () {
    // 2026-12-02 真机日志: 桌面端 4.1.2 只开着一个草稿对话时, bootstrap 的
    // workspaces 里只有这一个 conversation 工作区 (没有 project 工作区)
    // wire 上这些字段在 bootstrap-response 的 result 里
    Map<String, dynamic> bootstrapWith(List<Map<String, dynamic>> ws) => {
      'result': {'desktopAppVersion': '4.1.2', 'workspaces': ws},
    };
    const draft = {
      'kind': 'local',
      'label': 'draft-e9b6faa9',
      'workspacePath': '/home/u/.zcode/workspace/draft-e9b6faa9',
      'workspacePurpose': 'conversation',
    };
    const project = {
      'kind': 'local',
      'label': 'proj-a',
      'workspacePath': '/home/u/proj-a',
      'workspacePurpose': 'project',
    };

    test('项目列表为空, 但活跃工作区里留着那个草稿对话工作区', () {
      final resp = bootstrapWith([draft]);

      expect(Workspace.parseList(resp), isEmpty);
      final active = Workspace.parseActiveList(resp);
      expect(active, hasLength(1));
      expect(active.single.isConversation, isTrue);
      expect(active.single.workspaceIdentity, draft['workspacePath']);
    });

    test('bridgeHost: 没有项目工作区时用草稿对话工作区开桥', () {
      final host = Workspace.bridgeHostOf(
        Workspace.parseActiveList(bootstrapWith([draft])),
      );
      expect(host?.workspacePath, draft['workspacePath']);
    });

    test('bridgeHost: 有项目工作区时优先项目 (草稿排前也不例外)', () {
      final host = Workspace.bridgeHostOf(
        Workspace.parseActiveList(bootstrapWith([draft, project])),
      );
      expect(host?.workspacePath, project['workspacePath']);
    });

    test('bridgeHost: 没有任何活跃工作区 → null', () {
      expect(Workspace.bridgeHostOf(const []), isNull);
    });
  });
}
