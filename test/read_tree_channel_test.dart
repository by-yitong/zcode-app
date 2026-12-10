// readTree 的 channel 记忆 (RelayClient.projectReadTree 用):
// host 不认 window-project 时会先等满自己的 channel 超时 (真机实测 1000ms)
// 才回错误帧 — 记住可用的 channel, 之后不再每次开桥都白等这一秒。
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';

/// 按 ReadTreeChannel 给出的顺序试 channel, 返回第一个「可用」的
String pick(ReadTreeChannel memory, Set<String> working) {
  final first = memory.first;
  if (working.contains(first)) {
    memory.markWorking(first);
    return first;
  }
  final second = memory.second;
  memory.markWorking(second);
  return second;
}

void main() {
  group('ReadTreeChannel', () {
    test('没有记忆时先试 window-project, 失败再换 project', () {
      final memory = ReadTreeChannel();

      expect(memory.first, 'window-project');
      expect(memory.second, 'project');
    });

    test('host 只有 project channel: 第一次回退后记住, 之后直接走 project', () {
      final memory = ReadTreeChannel();

      expect(pick(memory, {'project'}), 'project');

      // 之后每次都直接用 project (不再先等 window-project 超时)
      expect(memory.first, 'project');
      expect(memory.second, 'window-project');
      expect(pick(memory, {'project'}), 'project');
    });

    test('host 两个 channel 都有: 保持先试 window-project', () {
      final memory = ReadTreeChannel();

      expect(pick(memory, {'window-project', 'project'}), 'window-project');
      expect(memory.first, 'window-project');
    });

    test('记住的 channel 后来失效 (如换了桌面端版本): 回退并改记新的', () {
      final memory = ReadTreeChannel();
      expect(pick(memory, {'project'}), 'project');

      expect(pick(memory, {'window-project'}), 'window-project');
      expect(memory.first, 'window-project');
    });
  });
}
