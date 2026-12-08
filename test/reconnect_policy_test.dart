// 重连退避策略单测 — 阶梯 / 封顶 / 抖动 / 溢出防护 / 失败分类。
//
// 覆盖历史上真实踩过的坑:
// - pow(2,attempt).toInt() 在 attempt>=61 时 int64 溢出变负 → 负延迟
// - 退避每次重连都清零 → 永远 2s 猛重连 (应只在认证成功后清零)
// - 裸子串匹配 '401'/'403' 误伤含该字样的 URL/端口 (如 :1401)
import 'dart:async';
import 'dart:io' show WebSocketException;
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:zcode_app/core/network/reconnect_policy.dart';

void main() {
  group('ReconnectBackoff 阶梯', () {
    test('前四档为 1s/2s/4s/8s 原始阶梯', () {
      final b = ReconnectBackoff(random: Random(1));
      expect(b.rawDelayFor(1), const Duration(seconds: 1));
      expect(b.rawDelayFor(2), const Duration(seconds: 2));
      expect(b.rawDelayFor(3), const Duration(seconds: 4));
      expect(b.rawDelayFor(4), const Duration(seconds: 8));
    });

    test('封顶 30s, 且远超封顶点仍返回封顶值 (无溢出)', () {
      final b = ReconnectBackoff(random: Random(1));
      expect(b.rawDelayFor(10), ReconnectPolicy.maxDelay);
      // 溢出回归: attempt=200 曾得到负数
      expect(b.rawDelayFor(200), ReconnectPolicy.maxDelay);
      expect(b.rawDelayFor(200).inMilliseconds, greaterThan(0));
    });

    test('等量抖动: 实际等待落在 [raw/2, raw)', () {
      final b = ReconnectBackoff(random: Random(7));
      for (var i = 0; i < 20; i++) {
        final before = b.attempts;
        final raw = b.rawDelayFor(before + 1).inMilliseconds;
        final d = b.nextDelay();
        expect(d.inMilliseconds, greaterThanOrEqualTo(raw ~/ 2));
        expect(d.inMilliseconds, lessThan(raw == 0 ? 1 : raw));
      }
    });

    test('reset() 把计数清零, 下一次回到首档', () {
      final b = ReconnectBackoff(random: Random(3));
      b.nextDelay();
      b.nextDelay();
      expect(b.attempts, 2);
      b.reset();
      expect(b.attempts, 0);
      expect(
        b.rawDelayFor(b.attempts + 1),
        ReconnectPolicy.baseDelay,
      );
    });

    test('首次重连足够快 (抖动下限 ≤ 1s)', () {
      final b = ReconnectBackoff(random: Random(11));
      expect(b.nextDelay(), lessThanOrEqualTo(ReconnectPolicy.baseDelay));
    });
  });

  group('失败分类', () {
    test('认证超时判 fatal (服务端静默丢弃 = 凭据失效)', () {
      expect(
        classifyRelayFailure(TimeoutException('Auth timeout')),
        RelayFailureKind.fatal,
      );
    });

    test('pair_status 非 matched 判 fatal', () {
      expect(
        classifyRelayFailure('Pair status: pending'),
        RelayFailureKind.fatal,
      );
    });

    test('WS 握手 401/403 判 fatal', () {
      expect(
        classifyRelayFailure(
          WebSocketException(
            'Connection to x was not upgraded to websocket, '
            'HTTP status code: 401',
          ),
        ),
        RelayFailureKind.fatal,
      );
      expect(
        classifyRelayFailure(
          WebSocketException(
            'Connection to x was not upgraded to websocket, '
            'HTTP status code: 403',
          ),
        ),
        RelayFailureKind.fatal,
      );
    });

    test('端口含 401/403 字样不误判 fatal', () {
      // 裸子串匹配曾把 wss://host:1401 判成鉴权失败
      expect(
        classifyRelayFailure(
          WebSocketException('Connection to wss://host:1401 refused'),
        ),
        RelayFailureKind.transient,
      );
    });

    test('普通网络错误判 transient (应继续退避重试)', () {
      expect(
        classifyRelayFailure(Exception('SocketException: network unreachable')),
        RelayFailureKind.transient,
      );
    });
  });
}
