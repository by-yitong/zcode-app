import 'dart:async';
import 'dart:io' show WebSocketException;
import 'dart:math';

/// 重连策略常量 (纯配置, 供 RelayClient 与单测共用)。
class ReconnectPolicy {
  ReconnectPolicy._();

  /// 首档退避时长 (首次重连要快: 1s)
  static const Duration baseDelay = Duration(seconds: 1);

  /// 退避封顶 (指数阶梯最终停留档位)
  static const Duration maxDelay = Duration(seconds: 30);

  /// 最多重连次数 (耗尽 → error 态, UI 引导重登)
  static const int maxAttempts = 10;
}

/// 重连失败分类: 决定退避循环继续还是立即停手。
enum RelayFailureKind {
  /// 网络抖动/超时等可自愈失败 — 继续退避重试
  transient,

  /// 鉴权/Cookie 类失败 (凭据失效) — 重试无意义, 应引导重新登录
  fatal,
}

/// 判断连接失败是否属于鉴权/Cookie 类 (需重新登录, 不应无限重试)。
///
/// 分类依据 (docs/API协议规格.md §一/§二 实测):
/// - Cookie (acw_tc, 30 分钟) 过期 → 服务端**静默丢弃** auth_init、永不回
///   auth_challenge → 表现为 `Auth timeout` (认证超时, 见 _doConnect);
/// - auth_ack `pair_status != matched` (unmatched/pending 等) → 凭据被拒;
/// - WS 握手被 HTTP 401/403 拒绝 → 会话失效。
RelayFailureKind classifyRelayFailure(Object error) {
  final s = '$error';
  // auth_ack pair_status 非 matched: _handleAuthAck 以字符串错误完成认证
  if (error is String && s.startsWith('Pair status:')) {
    return RelayFailureKind.fatal;
  }
  // 认证超时: 服务端不回 auth_challenge (Cookie 过期典型表现)
  if (error is TimeoutException &&
      (error.message?.contains('Auth timeout') ?? false)) {
    return RelayFailureKind.fatal;
  }
  // WS 握手被 HTTP 401/403 拒绝 — 匹配真实错误形态的完整片段, 避免裸子串
  // 误伤 (URL/端口含 '401'/'403' 字样如 wss://…:1401 时会被误判为 fatal)。
  // 实测 dart:io: 握手被拒时 message 不含状态码, 只有 toString() 形如
  // 'Connection to … was not upgraded to websocket, HTTP status code: 401'。
  if (error is WebSocketException &&
      (s.contains('HTTP status code: 401') ||
          s.contains('HTTP status code: 403'))) {
    return RelayFailureKind.fatal;
  }
  return RelayFailureKind.transient;
}

/// 鉴权类失败? (便捷入口)
bool isFatalRelayFailure(Object error) =>
    classifyRelayFailure(error) == RelayFailureKind.fatal;

/// 重连退避阶梯 (纯逻辑, 时间/随机源可注入, 便于单测)。
///
/// 阶梯: 1s → 2s → 4s → 8s … 封顶 [ReconnectPolicy.maxDelay] (30s)。
/// 抖动: 等量抖动 (equal jitter) — 实际等待落在 `[raw/2, raw)`:
/// - 下限为一半 → 保证"首次重连快" (500ms–1s 内);
/// - 随机部分让同一时刻集体断线的客户端错峰 (防雷鸣)。
class ReconnectBackoff {
  ReconnectBackoff({
    this.baseDelay = ReconnectPolicy.baseDelay,
    this.maxDelay = ReconnectPolicy.maxDelay,
    Random? random,
  }) : _random = random ?? Random();

  final Duration baseDelay;
  final Duration maxDelay;
  final Random _random;

  int _attempts = 0;

  /// 已进行的重连次数
  int get attempts => _attempts;

  /// 第 [attempt] 次 (从 1 起) 的原始阶梯时长 (无抖动)。
  ///
  /// 迭代翻倍并提前封顶, 不依赖 pow: attempt 任意大都不会溢出
  /// (pow(2, n).toInt() 在 n≥62 时 int64 溢出变负, 曾导致 nextInt 抛 RangeError)。
  Duration rawDelayFor(int attempt) {
    var ms = baseDelay.inMilliseconds;
    final cap = maxDelay.inMilliseconds;
    for (var i = 1; i < attempt && ms < cap; i++) {
      // 翻倍前先判: ms 已超过 cap 一半时直接落封顶, 避免 ms*2 溢出
      ms = ms > cap ~/ 2 ? cap : ms * 2;
    }
    return Duration(milliseconds: ms);
  }

  /// 下一次重连的等待时长 (含抖动), 并推进计数。
  Duration nextDelay() {
    _attempts++;
    final rawMs = rawDelayFor(_attempts).inMilliseconds;
    // 等量抖动: raw/2 + random[0, raw/2) → [raw/2, raw)
    final half = rawMs ~/ 2;
    final jitter = half == 0 ? 0 : _random.nextInt(half);
    return Duration(milliseconds: half + jitter);
  }

  /// 清零退避 (认证成功 / 网络恢复 / 手动重连时调用)。
  void reset() => _attempts = 0;
}
