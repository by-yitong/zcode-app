// 输入框顶部的活跃子智能体：V4 快照、增量和旧端回退。
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/providers/chat_provider.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/relay_events.dart';

DisplayMessage _msg(String id, List<MessagePart> parts) =>
    DisplayMessage(id: id, role: 'assistant', content: '', parts: parts);

SubagentPart _subagent(String rowIdKey, String status) => SubagentPart(
  subagentType: 'Explore',
  status: status,
  summaryText: '',
  rowIdKey: rowIdKey,
);

const _remoteRunning = {
  'childSessionId': 'child-fixture',
  'subagentType': 'Explore',
  'title': '检查示例文件',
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
        const ChatRef(workspacePath: '/fixture'),
        preferredModelReader: () => null,
        preferredModelSetter: (_) {},
        mergeDiscovered: (_) {},
      );
  List<SubagentPart> get active => liveSubagentsFor(state);
}

void main() {
  test('没有聊天记录或工作流时，快照和增量驱动真实活跃状态', () {
    final chat = _FixtureChat();
    addTearDown(chat.dispose);
    V4Frame frame(V4FramePayload payload) => V4Frame(
      topic: 'conversation/fixture',
      subscriptionId: 'sub',
      fromSeq: 0,
      toSeq: 0,
      sentAt: DateTime(2026),
      payload: payload,
    );
    void snapshot(Map<String, dynamic> raw) => chat.debugHandleFrameForTest(
      frame(
        V4SnapshotPayload(
          V4ConversationSnapshot.fromJson({'sessionId': 'fixture', ...raw}),
        ),
      ),
    );
    void patch(Map<String, dynamic> data) => chat.debugHandleFrameForTest(
      frame(
        V4DeltasPayload([
          V4Delta.fromJson({'op': 'state.updated', 'patch': data}),
        ]),
      ),
    );

    snapshot({
      'subagents': {
        'running': [_remoteRunning],
      },
    });
    expect(chat.active.single.childSessionId, 'child-fixture');
    expect(chat.active.single.summaryText, '检查示例文件');
    expect(chat.findSubagentStatus('child-fixture'), 'running');
    patch({
      'subagents': {
        'running': [
          {..._remoteRunning, 'status': 'blocked'},
        ],
      },
    });
    expect(chat.active.single.status, 'blocked');
    expect(chat.findSubagentStatus('child-fixture'), 'blocked');
    patch({
      'subagents': {'running': []},
    });
    expect(chat.active, isEmpty);

    snapshot({
      'subagents': {
        'running': [_remoteRunning],
      },
    });
    snapshot({
      'backgroundWorks': [
        {
          'kind': 'subagent',
          'status': 'running',
          'childSessionId': 'legacy-child',
        },
      ],
    });
    expect(chat.active.single.childSessionId, 'legacy-child');
  });

  test('权威空列表不被旧消息或残留后台条目覆盖', () {
    final messages = [
      _msg('m', [_subagent('old-row', 'running')]),
    ];
    final work = V4BackgroundWork(
      workId: 'w',
      kind: 'subagent',
      childSessionId: 'old-child',
      startedAt: DateTime(2026),
    );
    expect(
      liveSubagentsFor(
        ChatState(
          messages: messages,
          backgroundWorks: [work],
          subagents: V4Subagents.fromJson({'running': []}),
        ),
      ),
      isEmpty,
    );
  });

  test('旧端后台条目同一子会话只计一次，终端和没有 ID 的条目不误计', () {
    V4BackgroundWork work(String id, String kind, String? child) =>
        V4BackgroundWork(
          workId: id,
          kind: kind,
          childSessionId: child,
          startedAt: DateTime(2026),
        );
    final agent = liveSubagentsFor(
      ChatState(
        backgroundWorks: [
          work('a', 'subagent', 'child'),
          work('b', 'subagent', 'child'),
          work('c', 'bash', 'terminal'),
          work('d', 'subagent', null),
        ],
      ),
    ).single;
    expect(agent.childSessionId, 'child');
  });

  test('空消息列表 → 空', () {
    expect(liveSubagentsFor(const ChatState()), isEmpty);
  });

  test('含 running SubagentPart → 含它', () {
    final s = _subagent('subagent_1', 'running');
    final out = liveSubagentsFor(
      ChatState(
        messages: [
          _msg('m1', [s]),
        ],
      ),
    );
    expect(out, hasLength(1));
    expect(out.first, same(s));
  });

  test('success 状态的 SubagentPart → 不含', () {
    final out = liveSubagentsFor(
      ChatState(
        messages: [
          _msg('m1', [_subagent('subagent_1', 'success')]),
        ],
      ),
    );
    expect(out, isEmpty);
  });

  test('多消息多个 running → 全部按序', () {
    final a = _subagent('subagent_1', 'running');
    final b = _subagent('subagent_2', 'running');
    final c = _subagent('subagent_3', 'running');
    final out = liveSubagentsFor(
      ChatState(
        messages: [
          _msg('m1', [TextPart('hi'), a]),
          _msg('m2', [_subagent('x', 'failed'), b]),
          _msg('m3', [c, _subagent('y', 'cancelled')]),
        ],
      ),
    );
    expect(out, hasLength(3));
    expect(out[0], same(a));
    expect(out[1], same(b));
    expect(out[2], same(c));
  });

  test('ToolPart running 不算', () {
    final out = liveSubagentsFor(
      ChatState(
        messages: [
          _msg('m1', [
            ToolPart(
              ToolActivity(
                toolCallId: 'tc_1',
                toolName: 'Bash',
                status: 'running',
              ),
            ),
          ]),
        ],
      ),
    );
    expect(out, isEmpty);
  });
}
