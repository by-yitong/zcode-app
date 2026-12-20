import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart' as connectivity_plus;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/logging/app_logger.dart';
import '../core/network/zcode_api_client.dart';
import '../core/network/zcode_account_api.dart';
import '../core/notifications/notification_service.dart';
import '../core/relay/relay_client.dart';
import '../core/relay/relay_protocol.dart';
import '../core/services/device_info_service.dart';
import '../core/services/glm_quota_service.dart';
import '../core/services/session_usage_service.dart';
import '../core/storage/secure_storage.dart';
import '../data/models/glm_quota.dart';
import '../data/models/workspace.dart';
import '../data/models/zcode_session.dart';
import '../data/repositories/repositories.dart';

// ================================================================
// 基础设施 Providers
// ================================================================

/// 统一走全局 [appLog] 门面 (级别随 kDebugMode 收敛)。
/// 注意不能在 dispose 时 close — 它是全局单例, 关掉会导致全应用无日志。
final loggerProvider = Provider<Logger>((ref) => appLog.logger);

final secureStorageProvider = Provider<SecureStorageService>((ref) {
  return SecureStorageService();
});

final preferencesProvider = FutureProvider<PreferencesService>((ref) async {
  final prefs = PreferencesService();
  await prefs.init();
  return prefs;
});

// ================================================================
// 网络状态
// ================================================================

/// 网络连接状态变化 (connectivity_plus 6.x: 每次发出 List<ConnectivityResult>)。
///
/// 单独维护 `wasOffline`: 仅在网络从 `ConnectivityResult.none` 恢复到任意在线
/// 类型时输出 info 日志, 供上层监听并触发自动刷新。
final networkInfoProvider =
    StreamProvider<List<connectivity_plus.ConnectivityResult>>((ref) async* {
      final connectivity = connectivity_plus.Connectivity();
      var wasOffline = false;
      List<connectivity_plus.ConnectivityResult>? lastResults;
      yield* connectivity.onConnectivityChanged.map((results) {
        final logger = ref.read(loggerProvider);
        final offline = results.contains(
          connectivity_plus.ConnectivityResult.none,
        );
        if (offline) {
          wasOffline = true;
        } else if (wasOffline) {
          wasOffline = false;
          logger.i('[Network] 网络已恢复: $results');
          // 网络恢复 → 清退避并立即重连 (否则要等完整退避阶梯, 体感「等半天」)
          unawaited(
            ref.read(relayClientProvider)?.onNetworkRestored() ?? Future.value(),
          );
        }
        // 在线状态下接口切换 (wifi↔蜂窝) 也探活一次, 半开连接不必等心跳超时
        final prev = lastResults;
        final sameResults =
            prev != null &&
            prev.length == results.length &&
            prev.toSet().containsAll(results);
        if (!offline && prev != null && !sameResults) {
          final hadOnline = prev.any(
            (r) => r != connectivity_plus.ConnectivityResult.none,
          );
          if (hadOnline) {
            logger.i('[Network] 接口切换: $prev → $results');
            unawaited(
              ref.read(relayClientProvider)?.onNetworkRestored() ??
                  Future.value(),
            );
          }
        }
        lastResults = results;
        return results;
      });
    });

// ================================================================
// 主题模式
// ================================================================

/// 主题模式状态 (深色 / 浅色 / 跟随系统)。默认深色 (dev tool 主场)。
/// 初始值在 main() 中根据 SharedPreferences 持久化数据 override。
final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.dark);

/// SharedPreferences 中存储的主题字符串 key
const kThemeModePrefKey = 'themeMode';

enum ComposerShortcut {
  plan('任务进度'),
  active('活跃中'),
  files('文件变更'),
  activityHistory('活动历史');

  const ComposerShortcut(this.label);
  final String label;
}

const kComposerShortcutsPrefKey = 'composerShortcutVisibility';
// 上游默认保留既有界面：任务计划仍在顶部，文件变更统计需主动开启。
const defaultComposerShortcuts = {ComposerShortcut.active};
final composerShortcutsProvider = StateProvider<Set<ComposerShortcut>>(
  (ref) => defaultComposerShortcuts,
);

Set<ComposerShortcut> composerShortcutsFromPrefs(SharedPreferences prefs) {
  final saved = prefs.get(kComposerShortcutsPrefKey);
  if (saved is! List || saved.any((v) => v is! String))
    return defaultComposerShortcuts;
  return {
    for (final item in ComposerShortcut.values)
      if (saved.contains(item.name)) item,
  };
}

/// 屏幕常亮开关 (会话进行中不熄屏)。默认关。
/// 初始值在 main() 中根据 SharedPreferences 持久化数据 override;
/// 切换时由设置页同步原生 FLAG_KEEP_SCREEN_ON (DisplayService)。
final keepScreenOnProvider = StateProvider<bool>((ref) => false);

/// SharedPreferences 中存储的屏幕常亮 bool key
const kKeepScreenOnPrefKey = 'keepScreenOn';

/// 默认折叠执行过程，仅在用户主动开启时自动展开。
const kAutoExpandExecutionPrefKey = 'autoExpandExecution';
final autoExpandExecutionProvider = StateProvider<bool>((ref) => false);

/// 任务事件提示音开关 (任务完成/AI 提问/权限请求时播系统提示音)。默认开。
/// 初始值在设置页进入时按 SharedPreferences 回填;
/// 实际播放由 NotificationSound 在触发时直接读偏好, 与本 provider 共享
/// 同一 key (kNotificationSoundPrefKey), 关闭即时生效。
final soundOnProvider = StateProvider<bool>((ref) => true);

/// SharedPreferences 字符串 → ThemeMode。null / 未知值回退到深色。
ThemeMode themeModeFromString(String? value) {
  switch (value) {
    case 'light':
      return ThemeMode.light;
    case 'system':
      return ThemeMode.system;
    case 'dark':
    default:
      return ThemeMode.dark;
  }
}

/// ThemeMode → 持久化字符串
String themeModeToString(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.light:
      return 'light';
    case ThemeMode.system:
      return 'system';
    case ThemeMode.dark:
      return 'dark';
  }
}

/// 中文显示标签
String themeModeLabel(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.dark:
      return '深色';
    case ThemeMode.light:
      return '浅色';
    case ThemeMode.system:
      return '跟随系统';
  }
}

final zcodeApiClientProvider = Provider<ZcodeApiClient>((ref) {
  return ZcodeApiClient();
});

// ================================================================
// Session / Auth
// ================================================================

/// 当前会话
final sessionProvider =
    StateNotifierProvider<SessionNotifier, AsyncValue<ZcodeSession?>>((ref) {
      return SessionNotifier(ref.watch(secureStorageProvider));
    });

class SessionNotifier extends StateNotifier<AsyncValue<ZcodeSession?>> {
  final SecureStorageService _storage;

  SessionNotifier(this._storage) : super(const AsyncValue.loading()) {
    _restore();
  }

  Future<void> _restore() async {
    try {
      final session = await _storage.getSession();
      if (session != null && session.isValid) {
        appLog.i('[Session] 恢复已保存的会话');
        state = AsyncValue.data(session);
      } else {
        appLog.i(
          '[Session] 无可用会话 (session=${session == null ? "未存储" : "已失效"})',
        );
        state = const AsyncValue.data(null);
      }
    } catch (e, st) {
      appLog.e('[Session] 恢复会话异常', e, st);
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> loginWithSession(ZcodeSession session) async {
    appLog.i('[Session] 登录成功, 保存会话');
    await _storage.saveSession(session);
    state = AsyncValue.data(session);
  }

  Future<void> logout() async {
    appLog.i('[Session] 退出登录, 清除本地会话');
    await _storage.clearSession();
    state = const AsyncValue.data(null);
  }
}

// ================================================================
// RelayClient
// ================================================================

/// 当前活跃的 RelayClient (依赖 session)
final relayClientProvider = Provider<RelayClient?>((ref) {
  final session = ref.watch(sessionProvider);

  return session.whenOrNull(
    data: (session) {
      if (session == null || !session.isValid) return null;

      final logger = ref.read(loggerProvider);

      // 账号链路 (桌面端 3.16+): ws2 + JWT 换短时票
      final config = RelayConfig.forAccount(
        deviceSid: session.deviceSid,
        mid: session.mid,
        deviceName: session.deviceName,
        appVersion: session.appVersion,
        jwtProvider: () async =>
            (await ref.read(secureStorageProvider).getAccount())?.jwt,
        terminalTokenFetcher: (jwt) async =>
            (await ZcodeAccountApi().issueTerminalToken(
              jwtOverride: jwt,
            )).token,
      );

      final client = RelayClient(
        config: config,
        logger: (level, message) {
          switch (level) {
            case 'error':
              logger.e('[Relay] $message');
            case 'warn':
              logger.w('[Relay] $message');
            case 'info':
              logger.i('[Relay] $message');
            default:
              logger.d('[Relay] $message');
          }
        },
      );

      ref.onDispose(client.dispose);
      return client;
    },
  );
});

/// Relay 连接状态
final relayConnectionStateProvider = StreamProvider<RelayConnectionState>((
  ref,
) async* {
  final client = ref.watch(relayClientProvider);
  if (client == null) return;
  // 先 yield 当前状态, 避免 StreamProvider 卡在 loading (broadcast stream 不重放缓存)
  yield client.state;
  yield* client.onStateChange;
});

// ================================================================
// 后台保活 (前台服务)
// ================================================================

/// 登录 → 启动前台服务 (常驻通知, 进程保活, 后台持续收 WS 消息);
/// 登出 → 停止。需被 UI 长期 watch 才激活 (ZcodeApp build 中 watch)。
final keepAliveProvider = Provider<bool>((ref) {
  final client = ref.watch(relayClientProvider);
  if (client != null) {
    NotificationService.startKeepAlive();
  } else {
    NotificationService.stopKeepAlive();
  }
  return client != null;
});

// ================================================================
// Repositories
// ================================================================

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(ref.watch(secureStorageProvider));
});

final workspaceRepositoryProvider = Provider<WorkspaceRepository?>((ref) {
  final client = ref.watch(relayClientProvider);
  if (client == null) return null;
  return WorkspaceRepository(client);
});

final chatRepositoryProvider = Provider<ChatRepository?>((ref) {
  final client = ref.watch(relayClientProvider);
  if (client == null) return null;
  return ChatRepository(client);
});

// ================================================================
// 工作区列表
// ================================================================

/// 工作区列表
final workspaceListProvider =
    StateNotifierProvider<WorkspaceListNotifier, AsyncValue<List<Workspace>>>((
      ref,
    ) {
      final repo = ref.watch(workspaceRepositoryProvider);
      return WorkspaceListNotifier(repo, ref);
    });

class WorkspaceListNotifier extends StateNotifier<AsyncValue<List<Workspace>>> {
  final WorkspaceRepository? _repo;
  final Ref _ref;
  StreamSubscription<Map<String, dynamic>>? _pushSub;

  WorkspaceListNotifier(this._repo, this._ref)
    : super(const AsyncValue.loading()) {
    // 3.7.7: 服务端 workspace-list-updated 推送 (payload.result 与 bootstrap 同构),
    // 接入后任务/工作区列表实时更新, 不再依赖手动 refresh
    final client = _ref.read(relayClientProvider);
    _pushSub = client?.onWorkspaceListUpdated.listen(_onPushUpdate);
    // bridge 重开 (重连/切工作区) 后全局任务库重拉 (window-project 随 bridge 重建)
    _readySub = client?.onRpcReadyChange.listen((ready) {
      if (ready) unawaited(loadTree());
    });
  }

  StreamSubscription<bool>? _readySub;

  /// bootstrap / workspace-list 推送给出的全部活跃工作区 (含草稿对话工作区);
  /// [state] 里只放项目工作区
  List<Workspace> _activeWorkspaces = const [];

  /// 开桥用的活跃工作区: 项目工作区优先, 桌面端只开着草稿对话时用草稿的
  /// (全局项目树是 RPC, 得先有桥才读得到项目列表)
  Workspace? get bridgeHost => Workspace.bridgeHostOf(_activeWorkspaces);

  /// 进行中的全局项目树拉取 (并发调用共用同一次)
  Future<void>? _treeInFlight;

  /// 等桥就绪后拉全局项目树 (见 [_refreshTreeTasks]); 同一时刻只拉一次
  Future<void> loadTree({bool notify = false}) {
    return _treeInFlight ??= _refreshTreeTasks(
      notify: notify,
    ).whenComplete(() => _treeInFlight = null);
  }

  /// 解析推送 payload 并更新 state; 任务列表改由全局任务库刷新
  /// (3.16 起 workspace-list 推送不再含 tasks)
  void _onPushUpdate(Map<String, dynamic> payload) {
    if (payload['result'] is! Map) return;
    try {
      _activeWorkspaces = Workspace.parseActiveList(payload);
      final workspaces = Workspace.parseList(payload);
      unawaited(loadTree(notify: true));
      state = AsyncValue.data(workspaces);
      appLog.d('[Workspace] 推送更新: ${workspaces.length} 工作区');
    } catch (e) {
      appLog.w('[Workspace] 推送 payload 解析失败: $e');
    }
  }

  /// 全局任务库 (window-project.readTree, 网页侧栏同源)
  ///
  /// 3.16 起 bootstrap/workspace-list 不含 tasks — 全局任务列表由此填充;
  /// 每条含 workspacePath/pinned/archived, UI 各处按需过滤。
  /// readTree 的 projects (含历史项目) 是项目列表主体, bootstrap 活跃工作区保底。
  /// [notify] = true 时做任务完成检测 (running → 非 running 通知)。
  /// readTree 走 RPC (需 bridge), bridge 未开时等就绪。
  Future<void> _refreshTreeTasks({bool notify = false}) async {
    final client = _ref.read(relayClientProvider);
    if (client == null) return;
    try {
      await client.waitRpcReady(const Duration(seconds: 30));
    } catch (_) {
      appLog.d('[Workspace] 全局任务库: bridge 未就绪, 跳过');
      return;
    }
    Map<String, dynamic> tree;
    try {
      tree = await client.projectReadTree();
    } catch (e) {
      appLog.w('[Workspace] 全局任务库拉取失败 (保持现值): $e');
      return;
    }
    final tasks = Task.parseTreeTasks(tree);
    final current = state.asData?.value ?? const <Workspace>[];
    final merged = Workspace.parseTreeProjects(tree, current);
    appLog.d(
      '[Workspace] 全局任务库: keys=${tree.keys.toList()} '
      'tasks=${tasks.length} projects合并=${merged.length}',
    );
    if (notify) {
      // ★ 任务完成通知: displayStatus running → 非 running (任何页面/任何任务,
      // 含桌面端跑的会话)。
      final prevTasks = {for (final p in _ref.read(allTasksProvider)) p.id: p};
      for (final t in tasks) {
        if (t.archived) continue;
        final prev = prevTasks[t.id];
        if (prev == null || prev.archived) continue;
        if (prev.status == TaskStatus.running &&
            t.status != TaskStatus.running) {
          appLog.i('[Workspace] 任务完成: ${t.title} (${t.id})');
          NotificationService.notifyTurnComplete(
            taskId: t.id,
            workspaceKey: t.workspaceKey,
            sessionTitle: t.title,
          );
        }
      }
    }
    _ref.read(allTasksProvider.notifier).state = tasks;
    state = AsyncValue.data(merged);
    appLog.d('[Workspace] 全局任务库: ${tasks.length} 条');
  }

  Future<void> load() async {
    if (_repo == null) {
      state = AsyncValue.error('No relay client', StackTrace.current);
      return;
    }
    state = const AsyncValue.loading();
    try {
      final resp = await _repo!.bootstrap();
      appLog.d('[Workspace] bootstrap 原始响应: ${briefJson(resp['result'])}');
      _activeWorkspaces = Workspace.parseActiveList(resp);
      final workspaces = Workspace.parseList(resp);
      // 先出工作区列表 (启动不被任务库阻塞); 任务库后台拉取 —
      // readTree 需 bridge, 启动阶段 bridge 未开, 进聊天页 rpcReady 后
      // 由 _readySub 自动补拉
      state = AsyncValue.data(workspaces);
      appLog.i('[Workspace] bootstrap 完成: ${workspaces.length} 个工作区');
      unawaited(loadTree());
    } catch (e, st) {
      appLog.e('[Workspace] bootstrap 加载失败', e, st);
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> refresh() async {
    if (_repo == null) return;
    try {
      final resp = await _repo!.refresh();
      _activeWorkspaces = Workspace.parseActiveList(resp);
      final workspaces = Workspace.parseList(resp);
      state = AsyncValue.data(workspaces);
      unawaited(loadTree());
      appLog.d(
        '[Workspace] 列表刷新完成: ${workspaces.length} 个工作区, ${_ref.read(allTasksProvider).length} 个任务',
      );
    } catch (e, st) {
      appLog.e('[Workspace] 列表刷新失败', e, st);
      state = AsyncValue.error(e, st);
    }
  }

  @override
  void dispose() {
    _pushSub?.cancel();
    _readySub?.cancel();
    super.dispose();
  }
}

/// 诊断用: 截断的 JSON 摘要 (bootstrap / workspace-list 等原始响应入日志)
String briefJson(Object? value, [int max = 1500]) {
  String text;
  try {
    text = jsonEncode(value);
  } catch (_) {
    text = '$value';
  }
  return text.length > max ? '${text.substring(0, max)}…' : text;
}

// ================================================================
// 当前选中的工作区
// ================================================================

final selectedWorkspaceProvider = StateProvider<Workspace?>((ref) => null);

// ================================================================
// 当前工作区的任务列表
// ================================================================

final taskListProvider = FutureProvider.family<List<Task>, String>((
  ref,
  workspaceKey,
) async {
  // 任务从 bootstrap 响应中获取 (result.tasks 含所有工作区任务)
  final workspacesAsync = ref.watch(workspaceListProvider);
  return workspacesAsync.maybeWhen(
    data: (_) {
      // 任务缓存在 allTasksProvider (bootstrap 只取一次, 任务随之确定)
      final allTasks = ref.watch(allTasksProvider);
      return allTasks.where((t) => t.workspaceKey == workspaceKey).toList();
    },
    orElse: () => <Task>[],
  );
});

/// 所有任务 (从 bootstrap 解析, 供 UI 筛选)
final allTasksProvider = StateProvider<List<Task>>((ref) => const <Task>[]);

// ================================================================
// 会话索引实时同步 (网页端模式: subscribeSessionsIndexV4)
// ================================================================

/// 订阅选中工作区的 sessions-index 帧, 实时更新 allTasksProvider
/// (标题/状态/活跃时间)。重连后自动重订阅。
final sessionsIndexSyncProvider = Provider<void>((ref) {
  final client = ref.watch(relayClientProvider);
  final ws = ref.watch(selectedWorkspaceProvider);
  if (client == null || ws == null) return;

  var disposed = false;
  var subscribing = false;
  StreamSubscription<bool>? readySub;
  StreamSubscription<String>? runtimeSub;
  StreamSubscription<Map<String, dynamic>>? frameSub;
  String? indexSubscriptionId;

  /// 订阅一次 (不防重入; 失败抛出, 由 [subscribe] 决定是否重试)
  Future<void> subscribeOnce() async {
    await client.waitRpcReady(const Duration(seconds: 30));
    if (disposed) return;
    // V4 命令前必须先握手 (ChatNotifier 也会做, 这里幂等兜底)
    await client.v4Handshake();
    if (disposed) return;
    await frameSub?.cancel();
    // 旧订阅显式退订, 避免服务端订阅堆积 (bridge 重开才会自然清理)
    final oldSub = indexSubscriptionId;
    if (oldSub != null) {
      indexSubscriptionId = null;
      unawaited(
        client.unsubscribeSessionsIndexV4(subscriptionId: oldSub).catchError((
          Object e,
        ) {
          appLog.d('[SessionsIndex] 旧订阅退订失败 (可忽略): $e');
        }),
      );
    }
    final (:subscriptionId, :stream) = await client.subscribeSessionsIndexV4(
      workspacePath: ws.workspacePath,
      workspaceIdentity: ws.workspaceIdentity,
    );
    if (disposed) {
      unawaited(
        client
            .unsubscribeSessionsIndexV4(subscriptionId: subscriptionId)
            .catchError((_) {}),
      );
      return;
    }
    indexSubscriptionId = subscriptionId;
    frameSub = stream.listen(
      (frame) => _applySessionsIndexFrame(ref, ws, frame),
      onError: (Object e) => appLog.w('[SessionsIndex] 帧流错误: $e'),
    );
    appLog.d('[SessionsIndex] 已订阅: ${ws.name} ($subscriptionId)');
    // 上报设备信息 (桌面端识别连接的手机); 工作区切换/重连都会走到这里
    try {
      client.sendMobileViewState(
        activeWorkspaceKey: ws.workspaceIdentity,
        deviceInfo: await DeviceInfoService.build(),
      );
    } catch (e) {
      appLog.d('[SessionsIndex] 设备信息上报失败 (可忽略): $e');
    }
  }

  /// 订阅 (同一时刻只跑一个); 瞬时失败 2s 后重试一次。
  ///
  /// 「runtime is not running」不算故障: 这个工作区还没打开过对话, agent runtime
  /// 没起来, 而 sessions-index 订阅是 existing-only 的 (与网页端一致, 不为了
  /// 订阅列表去拉起 runtime)。打开对话后 runtime 启动,
  /// [RelayClient.onConversationSubscribed] 会触发补订。
  Future<void> subscribe() async {
    if (disposed || subscribing) return;
    subscribing = true;
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          await subscribeOnce();
          return;
        } catch (e) {
          if ('$e'.contains('runtime is not running')) {
            appLog.d('[SessionsIndex] agent runtime 未运行, 打开对话后再订阅: ${ws.name}');
            return;
          }
          if (attempt >= 2) {
            appLog.w('[SessionsIndex] 订阅失败: $e');
            return;
          }
          appLog.d('[SessionsIndex] 订阅失败, 2s 后重试: $e');
          await Future<void>.delayed(const Duration(seconds: 2));
          if (disposed) return;
        }
      }
    } finally {
      subscribing = false;
    }
  }

  // bridge 重开 (RPC ready 翻转) → 重订阅
  readySub = client.onRpcReadyChange.listen((ready) {
    if (ready) subscribe();
  });
  // 这个工作区的会话订阅成功 = runtime 已运行 → 补上之前因 runtime 未运行
  // 而没订成的 sessions-index (已有订阅时不重复订)
  runtimeSub = client.onConversationSubscribed.listen((workspaceKey) {
    if (disposed || indexSubscriptionId != null || subscribing) return;
    final mine = ws.workspaceIdentity.isNotEmpty
        ? ws.workspaceIdentity
        : ws.workspacePath;
    if (workspaceKey == mine) subscribe();
  });
  unawaited(subscribe());

  ref.onDispose(() {
    disposed = true;
    readySub?.cancel();
    runtimeSub?.cancel();
    frameSub?.cancel();
    final sid = indexSubscriptionId;
    if (sid != null) {
      unawaited(
        client
            .unsubscribeSessionsIndexV4(subscriptionId: sid)
            .catchError((_) {}),
      );
    }
  });
});

/// 解析 sessions-index 帧并合入任务列表。
///
/// 注意: 帧内 session.workspaceId 是完整 identity 字符串
/// (如 remote:ssh:host:22:user:path), 不是路径; 任务列表按
/// workspaceKey(=路径) 过滤, 所以必须用当前工作区的 key 落库。
void _applySessionsIndexFrame(
  Ref ref,
  Workspace ws,
  Map<String, dynamic> wire,
) {
  try {
    final frame = wire['frame'] as Map<String, dynamic>?;
    final payload = frame?['payload'] as Map<String, dynamic>?;
    if (payload == null) {
      appLog.d('[SessionsIndex] 无 payload 帧: keys=${wire.keys.toList()}');
      return;
    }
    final kind = payload['kind'] as String?;
    if (kind == 'snapshot') {
      final snap = payload['snapshot'] as Map<String, dynamic>?;
      final sessions = (snap?['sessions'] as List?) ?? [];
      appLog.d('[SessionsIndex] 快照: ${sessions.length} 会话 (${ws.name})');
      _upsertIndexSessions(
        ref,
        ws,
        sessions.whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
      );
    } else if (kind == 'deltas') {
      for (final d in (payload['deltas'] as List? ?? []).whereType<Map>()) {
        final dm = Map<String, dynamic>.from(d);
        switch (dm['op'] as String?) {
          case 'session.upserted':
            final s = dm['session'];
            if (s is Map) {
              final m = Map<String, dynamic>.from(s);
              appLog.d(
                '[SessionsIndex] upsert: ${m['sessionId']} '
                'phase=${m['phase']} ended=${m['sessionEnded']}',
              );
              _upsertIndexSessions(ref, ws, [m]);
            }
          case 'session.removed':
            final sid = dm['sessionId'] as String?;
            if (sid != null) {
              appLog.d('[SessionsIndex] removed: $sid');
              ref.read(allTasksProvider.notifier).state = ref
                  .read(allTasksProvider)
                  .where((t) => t.id != sid)
                  .toList();
            }
        }
      }
    } else if (kind != 'deltas') {
      appLog.d('[SessionsIndex] 未知帧 kind=$kind');
    }
  } catch (e) {
    appLog.w('[SessionsIndex] 帧解析失败: $e');
  }
}

void _upsertIndexSessions(
  Ref ref,
  Workspace ws,
  Iterable<Map<String, dynamic>> sessions,
) {
  final notifier = ref.read(allTasksProvider.notifier);
  var tasks = [...notifier.state];
  var changed = false;
  for (final s in sessions) {
    var task = _taskFromIndexSession(ws, s);
    final i = tasks.indexWhere((t) => t.id == task.id);
    if (i >= 0) {
      // ★ sessions-index 行不带 hostId/projectId, 直接整条替换会把
      // readTree 带来的导航信息冲掉 (跨工作区开桥必需), 从旧条目保留。
      final old = tasks[i];
      task = task.copyWith(hostId: old.hostId, projectId: old.projectId);
      tasks[i] = task;
    } else {
      tasks.insert(0, task);
    }
    changed = true;
  }
  if (changed) notifier.state = tasks;
}

Task _taskFromIndexSession(Workspace ws, Map<String, dynamic> s) {
  final phase = s['phase'] as String? ?? '';
  final status = phase == 'running'
      ? TaskStatus.running
      : phase.startsWith('completed')
      ? TaskStatus.complete
      : phase == 'error'
      ? TaskStatus.error
      : TaskStatus.idle;
  int? ts(dynamic v) => v is int ? v : (v is num ? v.toInt() : null);
  return Task(
    id: s['sessionId'] as String? ?? '',
    workspaceKey: ws.workspaceKey,
    title: s['title'] as String? ?? 'Untitled',
    status: status,
    updatedAt: ts(s['lastActivityAt']) != null
        ? DateTime.fromMillisecondsSinceEpoch(ts(s['lastActivityAt'])!)
        : null,
    createdAt: ts(s['createdAt']) != null
        ? DateTime.fromMillisecondsSinceEpoch(ts(s['createdAt'])!)
        : null,
  );
}

// ================================================================
// 全局模型目录 (RPC 就绪后加载一次, 所有对话共享)
// ================================================================

class ModelListState {
  final List<String> models; // <providerId>/<slug> 全 ID
  final Map<String, String> providerNames; // providerId → 友好名
  const ModelListState({this.models = const [], this.providerNames = const {}});

  ModelListState copyWith({
    List<String>? models,
    Map<String, String>? providerNames,
  }) => ModelListState(
    models: models ?? this.models,
    providerNames: providerNames ?? this.providerNames,
  );
}

final modelListProvider =
    StateNotifierProvider<ModelListNotifier, AsyncValue<ModelListState>>((ref) {
      final client = ref.watch(relayClientProvider);
      return ModelListNotifier(client);
    });

class ModelListNotifier extends StateNotifier<AsyncValue<ModelListState>> {
  final RelayClient? _client;
  StreamSubscription<bool>? _readySub;

  ModelListNotifier(this._client) : super(const AsyncValue.loading()) {
    if (_client == null) {
      state = const AsyncValue.data(ModelListState());
      return;
    }
    // 启动即尝试加载 (等 RPC ready 后拉取), 同时监听重连事件
    _maybeLoad();
    _readySub = _client!.onRpcReadyChange.listen((ready) {
      if (ready) {
        // 只在首次加载或出错时重新拉取, 避免每次开 bridge 都刷新
        final cur = state.valueOrNull;
        if (cur == null || cur.models.isEmpty || state.hasError) {
          _maybeLoad();
        }
      }
    });
  }

  Future<void> _maybeLoad() async {
    if (_client == null) return;
    // 等 RPC ready (最多 10 秒, 覆盖 bridge 连接延迟)
    try {
      await _client!.waitRpcReady(const Duration(seconds: 10));
    } catch (e) {
      appLog.w('[Model] 等待 RPC ready 超时, 保留上次模型列表: $e');
      return;
    }
    if (!mounted) return;
    state = const AsyncValue.loading();
    try {
      final ids = <String>{};
      final names = <String, String>{};

      // ★ 新通道优先: model-selection.getView (host ≥ 3.14.4;
      //   旧 model-provider 通道在 3.14.4 已移除, 调用 1s 超时)
      var selectionViewOk = false;
      try {
        final resp = await _client.getModelSelectionView();
        final providers = resp['providers'];
        if (providers is List) {
          _collectFromSelectionView(providers, ids, names);
          selectionViewOk = true;
          appLog.d('[Model] model-selection.getView 加载: ${ids.length} 个模型');
        }
      } catch (e) {
        appLog.w('[Model] model-selection.getView 失败, 回退 model-provider: $e');
      }

      // 旧通道兜底 (host ≤ 3.12.x)
      if (!selectionViewOk) {
        // getAll 是主数据源 (网页端 useModelProviders 也是先 getAllCached 再 getAll)
        // getDisplayOrder 只返回 {providerIds: [...]} 排序信息, 不含模型
        try {
          final resp = await _client!.getModelProviders();
          _collectFromProviders(resp, ids, names);
        } catch (e) {
          // getAll 失败 → 试 getAllCached
          appLog.w('[Model] getModelProviders 失败, 重试: $e');
          try {
            final resp = await _client!.getModelProviders();
            _collectFromProviders(resp, ids, names);
          } catch (e) {
            appLog.e('[Model] 模型列表两次加载均失败', e);
          }
        }
      }

      // 合并已发现的 ID (保留退役模型)
      final cur = state.valueOrNull;
      if (cur != null) {
        ids.addAll(cur.models);
        names.addAll(cur.providerNames);
      }

      if (ids.isEmpty && cur == null) {
        state = const AsyncValue.data(ModelListState());
        appLog.w('[Model] 未发现任何模型 (响应格式可能变化)');
      } else {
        state = AsyncValue.data(
          ModelListState(models: ids.toList()..sort(), providerNames: names),
        );
        appLog.d('[Model] 模型列表加载完成: ${ids.length} 个模型');
      }
    } catch (e, st) {
      appLog.e('[Model] 模型列表加载失败', e, st);
      state = AsyncValue.error(e, st);
    }
  }

  /// 并入 snapshot/createSession 发现的模型 ID (保留退役模型)
  void mergeDiscoveredIds(Set<String> ids) {
    if (ids.isEmpty) return;
    final cur = state.valueOrNull;
    if (cur == null) return;
    final merged = <String>{...cur.models, ...ids};
    if (merged.length == cur.models.length) return;
    state = AsyncValue.data(cur.copyWith(models: merged.toList()..sort()));
  }

  Future<void> refresh() => _maybeLoad();

  /// 从 model-selection.getView 的 providers 数组解析 (host ≥ 3.14.4):
  /// [{providerId, providerName?, models:[{modelId, config:{visibility?}}]}]
  /// 模型 ID 组装为 "<providerId>/<modelId>" (setModel/switchModelConfig 按此拆分);
  /// visibility=hidden 的模型不展示 (对齐网页端)。
  void _collectFromSelectionView(
    List providers,
    Set<String> out,
    Map<String, String> names,
  ) {
    for (final p in providers) {
      if (p is! Map) continue;
      final pid = p['providerId'] as String? ?? '';
      if (pid.isEmpty) continue;
      final pname = p['providerName'] as String?;
      if (pname != null && pname.isNotEmpty) names[pid] = pname;
      final models = p['models'];
      if (models is! List) continue;
      for (final m in models) {
        if (m is! Map) continue;
        final mid = m['modelId'] as String? ?? '';
        if (mid.isEmpty) continue;
        final cfg = m['config'];
        if (cfg is Map && cfg['visibility'] == 'hidden') continue;
        out.add('$pid/$mid');
      }
    }
  }

  /// 从 model-provider 响应解析模型 ID + provider 名。
  /// 兼容: ① [{id, name, models:[{id}]}]  ② [{id:"p/m"}]  ③ ["p/m"]
  /// 同时过滤掉网页端隐藏的不可用模型 (Fl 函数逻辑):
  ///   - zcode-anthropic / zcode-openai-compatible 自定义模型
  ///   - origin === 'injected'
  ///   - description 以 "custom model" 开头
  void _collectFromProviders(
    Object? node,
    Set<String> out,
    Map<String, String> names,
  ) {
    Object? root = node is Map && node.containsKey('raw') ? node['raw'] : node;
    if (root is! List) {
      // getDisplayOrder 可能返回 Map (如 {models:[...], providers:[...]})
      // 尝试从常见 key 中提取 List
      if (root is Map) {
        for (final key in ['models', 'providers', 'data', 'result', 'items']) {
          final v = root[key];
          if (v is List) {
            _parseProviderList(v, out, names);
            return;
          }
        }
      }
      return;
    }
    _parseProviderList(root, out, names);
  }

  void _parseProviderList(
    List list,
    Set<String> out,
    Map<String, String> names,
  ) {
    // 网页端隐藏的 provider 前缀 (Nl/Al 逻辑)
    const hiddenProviders = {'zcode-anthropic', 'zcode-openai-compatible'};

    for (final e in list) {
      if (e is String) {
        if (e.contains('/')) {
          final pid = e.substring(0, e.indexOf('/'));
          if (!hiddenProviders.contains(pid)) out.add(e);
        }
      } else if (e is Map) {
        final id = e['id']?.toString();
        if (id == null) continue;

        // 过滤: hidden provider 前缀
        if (hiddenProviders.contains(id)) continue;

        // 网页端 xHe 逻辑: provider 必须可用才显示
        //   apiKey 非空 → 可用; 否则需要有效 endpoint (内置 provider)
        final apiKey = e['apiKey']?.toString().trim() ?? '';
        final enabled = e['enabled'] == true;
        // 只有 enabled==true 且有 apiKey (或内置 provider) 才显示
        if (!enabled && apiKey.isEmpty) continue;

        final name = e['name']?.toString();
        if (name != null && name.isNotEmpty) names[id] = name;

        final models = e['models'];
        if (models is List) {
          for (final m in models) {
            if (m is Map) {
              final mid = m['id']?.toString();
              if (mid == null || mid.isEmpty) continue;
              // Fl 过滤: origin injected 或 description 以 "custom model" 开头
              final mOrigin = m['origin']?.toString();
              if (mOrigin == 'injected') continue;
              final mDesc = m['description']?.toString().trim().toLowerCase();
              if (mDesc != null && mDesc.startsWith('custom model')) continue;
              out.add('$id/$mid');
            }
          }
        }
      }
    }
  }

  @override
  void dispose() {
    _readySub?.cancel();
    super.dispose();
  }
}

/// 用户全局偏好模型 (null=用工作区默认)。不 autoDispose — 切对话不丢失。
final preferredModelProvider = StateProvider<String?>((ref) => null);

// ================================================================
// GLM Coding Plan 余量
// ================================================================
//
// 独立链路: 不依赖 relay, 直连 bigmodel.cn / z.ai 查询 coding plan 余量。
// 实现来源 cc-switch `coding_plan.rs` 智谱段; 凭据走 SecureStorage。

final glmQuotaServiceProvider = Provider<GlmQuotaService>((ref) {
  return GlmQuotaService();
});

/// GLM 凭据 (持久化在 SecureStorage)。null = 未配置。
final glmCredentialProvider =
    StateNotifierProvider<GlmCredentialNotifier, GlmCredential?>((ref) {
      return GlmCredentialNotifier(ref.watch(secureStorageProvider));
    });

class GlmCredentialNotifier extends StateNotifier<GlmCredential?> {
  final SecureStorageService _storage;

  GlmCredentialNotifier(this._storage) : super(null) {
    _restore();
  }

  Future<void> _restore() async {
    state = await _storage.getGlmCredential();
  }

  Future<void> save({required String baseUrl, required String apiKey}) async {
    await _storage.saveGlmCredential(baseUrl: baseUrl, apiKey: apiKey);
    state = await _storage.getGlmCredential();
  }

  Future<void> clear() async {
    await _storage.clearGlmCredential();
    state = null;
  }
}

/// GLM 余量查询状态。无凭据且无会话时不自动查询 (state 保持 null, 不显示 loading)。
///
/// 来源三层规则 (手动 > 自动 > 失败回落)，见 [GlmQuotaNotifier.load]：
/// - 手动：SharedPreferences 'glm_quota_source'（'remote' / 'api'），用户切过后一直生效；
/// - 自动：无手动选择时，有有效 API key → API key 直调，否则会话 RPC（远程 API）；
/// - 回落：生效来源查不到数据/抛异常时自动改查另一方，两方都失败才置 error/null。
/// 会话变化时 relayClientProvider 重建会触发本 provider 重建重查。
final glmQuotaProvider =
    StateNotifierProvider<GlmQuotaNotifier, AsyncValue<GlmQuota?>>((ref) {
      final cred = ref.watch(glmCredentialProvider);
      final relayClient = ref.watch(relayClientProvider);
      return GlmQuotaNotifier(
        cred,
        ref.watch(glmQuotaServiceProvider),
        relayClient,
      );
    });

/// 用量来源手动偏好 (SharedPreferences 持久化)。
/// 'remote' = 会话 RPC（远程 API），'api' = API key 直调；无此 key = 自动。
const _glmQuotaSourcePrefKey = 'glm_quota_source';

class GlmQuotaNotifier extends StateNotifier<AsyncValue<GlmQuota?>> {
  final GlmCredential? _cred;
  final GlmQuotaService _service;
  final RelayClient? _relayClient;

  /// 最近一次 load() 解析出的生效来源（'remote' / 'api'），供 UI 显示。
  /// load() 未跑过时由 [effectiveSource] 按自动规则现算。
  String? _effectiveSource;

  GlmQuotaNotifier(this._cred, this._service, this._relayClient)
    : super(const AsyncValue.data(null)) {
    // 有凭据或有会话时启动即查一次, 给用户卡片立即可用的摘要
    if ((_cred != null && _cred.isValid) || _relayClient != null) {
      Future.microtask(load);
    }
  }

  /// 会话 RPC（远程 API）是否可用：relay 已连接。
  bool get relayAvailable => _relayClient != null;

  /// API key 直调是否可用：凭据有效。
  bool get apiKeyAvailable => _cred != null && _cred.isValid;

  /// 当前生效来源（'remote' / 'api'）。load() 未跑过时按自动规则现算。
  String get effectiveSource =>
      _effectiveSource ?? (apiKeyAvailable ? 'api' : 'remote');

  /// 手动设置来源并持久化，随后按新来源重查。
  /// source: 'remote'（远程 API）/ 'api'（API key 直调）/ null（恢复自动）。
  Future<void> setManualSource(String? source) async {
    // 持久化失败也不阻断本次切换：仅影响下次启动的默认来源。
    try {
      final prefs = await SharedPreferences.getInstance();
      if (source == null) {
        await prefs.remove(_glmQuotaSourcePrefKey);
      } else {
        await prefs.setString(_glmQuotaSourcePrefKey, source);
      }
    } catch (_) {}
    await load();
  }

  Future<void> load() async {
    final cred = _cred;
    final relay = _relayClient;
    final credValid = cred != null && cred.isValid;

    if (relay == null && !credValid) {
      state = const AsyncValue.data(null);
      return;
    }
    state = const AsyncValue.loading();

    // 手动偏好优先；无手动选择时自动规则：有有效 API key → 直调，否则远程 API。
    // 非法偏好值按自动处理；偏好读不到时也按自动处理。
    String? manual;
    try {
      final prefs = await SharedPreferences.getInstance();
      manual = prefs.getString(_glmQuotaSourcePrefKey);
    } catch (_) {
      manual = null;
    }
    final resolved = (manual == 'remote' || manual == 'api')
        ? manual!
        : (credValid ? 'api' : 'remote');
    _effectiveSource = resolved;

    // 尝试顺序：生效来源优先，另一方作回退；不可用的来源直接跳过。
    final attempts = <String>[
      resolved,
      resolved == 'remote' ? 'api' : 'remote',
    ];
    GlmQuota? apiFailure;
    Object? apiError;
    StackTrace? apiErrorSt;

    for (final attempt in attempts) {
      if (attempt == 'remote') {
        // 会话 RPC（不主动开桥，RPC 未就绪/失败 → null 走回退）
        if (relay == null) continue;
        try {
          final sessionQuota = await SessionUsageService(relay).fetch();
          if (sessionQuota != null) {
            // 会话路径已标记 source 'session'；缺失时补标，保证 UI 来源真实。
            state = AsyncValue.data(
              sessionQuota.source == null
                  ? sessionQuota.copyWith(source: 'session')
                  : sessionQuota,
            );
            appLog.d('[GLM] 会话 RPC 配额查询成功: ${sessionQuota.tiers.length} 个 tier');
            return;
          }
          appLog.d('[GLM] 会话 RPC 不可用, 回退另一来源');
        } catch (e, st) {
          appLog.e('[GLM] 会话 RPC 查询异常, 回退另一来源', e, st);
        }
      } else {
        // API key 直调
        if (!credValid) continue;
        try {
          final quota = await _service.fetch(cred);
          if (quota.success) {
            // 成功结果标记来源 (service 本身不感知来源, 保持直调行为不变)
            state = AsyncValue.data(quota.copyWith(source: 'api'));
            appLog.d('[GLM] 配额查询成功: ${quota.tiers.length} 个 tier');
            return;
          }
          // success=false 也算本来源失败，留给回退；两方都失败时再展示它。
          apiFailure ??= quota;
          appLog.w('[GLM] 配额查询返回失败: ${quota.error}');
        } catch (e, st) {
          apiError ??= e;
          apiErrorSt ??= st;
          appLog.e('[GLM] 配额查询异常', e, st);
        }
      }
    }

    // 两方都失败：按原有方式展示（API 失败对象优先，其次异常，最后空态）。
    if (apiFailure != null) {
      state = AsyncValue.data(apiFailure);
    } else if (apiError != null) {
      state = AsyncValue.error(apiError, apiErrorSt ?? StackTrace.empty);
    } else {
      state = const AsyncValue.data(null);
    }
  }

  /// 别名, 与 WorkspaceListNotifier 一致
  Future<void> refresh() => load();
}

// ================================================================
// Skills (技能管理)
// ================================================================

/// 技能项模型
class SkillItem {
  final String name;
  final String description;
  final bool enabled;
  final String? id;
  final String? scope;

  const SkillItem({
    required this.name,
    required this.description,
    this.enabled = true,
    this.id,
    this.scope,
  });

  factory SkillItem.fromJson(Map<String, dynamic> json) {
    return SkillItem(
      id: json['id'] as String?,
      name: json['name'] as String? ?? json['id'] as String? ?? 'Unknown',
      description:
          json['description'] as String? ?? json['desc'] as String? ?? '',
      enabled: json['enabled'] as bool? ?? json['active'] as bool? ?? true,
      scope: json['scope'] as String?,
    );
  }

  SkillItem copyWith({String? name, String? description, bool? enabled}) {
    return SkillItem(
      name: name ?? this.name,
      description: description ?? this.description,
      enabled: enabled ?? this.enabled,
      id: id,
      scope: scope,
    );
  }
}

/// 技能列表 — 从 RPC 加载
///
/// 正确调用: channel='skills', method='list', 参数={workspacePath, provider}
/// 返回: {skills: [...], capability: {...}, diagnostics: [...]}
/// 服务端 slash 命令 (readWorkspaceState.slashCommands, 如 goal/init/插件技能命令)。
/// 网页端 / 菜单 = 客户端内置 + 此列表; app 合并展示。
final serverSlashCommandsProvider = FutureProvider<List<String>>((ref) async {
  final client = ref.watch(relayClientProvider);
  final ws = ref.watch(selectedWorkspaceProvider);
  if (client == null || ws == null) return const [];
  try {
    await client.waitRpcReady(const Duration(seconds: 20));
    final state = await client.readWorkspaceState(
      workspacePath: ws.workspacePath,
      workspaceIdentity: ws.workspaceIdentity,
    );
    final raw = state['slashCommands'];
    appLog.d(
      '[SlashCommands] readWorkspaceState keys=${state.keys.toList()} '
      'slashCommands=${raw is List ? raw.length : raw}',
    );
    if (raw is List) {
      return raw
          .map((e) => e is Map ? e['name'] as String? : e as String?)
          .whereType<String>()
          .where((s) => s.trim().isNotEmpty)
          .toList();
    }
  } catch (e) {
    appLog.w('[SlashCommands] 加载失败: $e');
  }
  return const [];
});

final skillsProvider =
    StateNotifierProvider<SkillsNotifier, AsyncValue<List<SkillItem>>>((ref) {
      final client = ref.watch(relayClientProvider);
      return SkillsNotifier(client, ref);
    });

class SkillsNotifier extends StateNotifier<AsyncValue<List<SkillItem>>> {
  final RelayClient? _client;
  final Ref _ref;
  StreamSubscription<bool>? _readySub;
  int _loadAttempts = 0;

  SkillsNotifier(this._client, this._ref) : super(const AsyncValue.loading()) {
    if (_client == null) {
      state = const AsyncValue.data([]);
      return;
    }
    _maybeLoad();
    _readySub = _client!.onRpcReadyChange.listen((ready) {
      if (ready) {
        final cur = state.valueOrNull;
        if (cur == null || cur.isEmpty || state.hasError) {
          _maybeLoad();
        }
      }
    });
  }

  Future<void> _maybeLoad() async {
    if (_client == null) return;
    try {
      await _client!.waitRpcReady(const Duration(seconds: 10));
    } catch (e) {
      appLog.w('[Skills] 等待 RPC ready 超时, 放弃本次加载: $e');
      if (mounted) state = const AsyncValue.data([]);
      return;
    }
    if (!mounted) return;

    // 获取工作区路径 — 如果还没加载完, 延迟重试
    final workspaces = _ref.read(workspaceListProvider).valueOrNull;
    if (workspaces == null || workspaces.isEmpty) {
      _loadAttempts++;
      appLog.d('[Skills] 工作区未就绪, 500ms 后重试 ($_loadAttempts/10)');
      if (_loadAttempts < 10 && mounted) {
        state = const AsyncValue.loading();
        Future.delayed(const Duration(milliseconds: 500), _maybeLoad);
      } else if (mounted) {
        appLog.w('[Skills] 等待工作区超时, 返回空列表');
        state = const AsyncValue.data([]);
      }
      return;
    }

    state = const AsyncValue.loading();
    try {
      final ws = workspaces.first;
      final resp = await _client!.getSkills(
        workspacePath: ws.workspacePath,
        workspaceIdentity: ws.workspaceIdentity,
      );
      final parsed = _parseSkillsResponse(resp['skills'] ?? resp);
      if (mounted) state = AsyncValue.data(parsed);
      appLog.d('[Skills] 技能列表加载完成: ${parsed.length} 个');
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
      appLog.e('[Skills] 技能列表加载失败', e, st);
    }
  }

  Future<void> refresh() => _maybeLoad();

  @override
  void dispose() {
    _readySub?.cancel();
    super.dispose();
  }
}

/// 从 RPC 响应中解析技能列表 (兼容多种格式)
List<SkillItem> _parseSkillsResponse(dynamic body) {
  List<dynamic> skillsJson;
  if (body is List) {
    skillsJson = body;
  } else if (body is Map) {
    final map = body as Map<String, dynamic>;
    skillsJson =
        map['skills'] as List<dynamic>? ??
        map['result'] as List<dynamic>? ??
        map['data'] as List<dynamic>? ??
        map['items'] as List<dynamic>? ??
        const [];
  } else {
    return [];
  }

  return skillsJson
      .map((e) {
        if (e is Map<String, dynamic>) return SkillItem.fromJson(e);
        if (e is String) return SkillItem(name: e, description: '');
        return null;
      })
      .whereType<SkillItem>()
      .toList();
}

// ================================================================
// 任务归档
// ================================================================

/// 归档/取消归档任务
///
/// 调用 zcode-task.archive / unarchive RPC, 成功后更新 [allTasksProvider]。
/// [task] 的当前 archived 状态决定调用 archive 还是 unarchive。
Future<void> archiveTask(WidgetRef ref, Task task) async {
  final client = ref.read(relayClientProvider);
  if (client == null) {
    throw StateError('Relay client not available');
  }

  final method = task.archived ? 'unarchive' : 'archive';
  await client.rpcCall('zcode-task', method, [
    {'taskId': task.id, 'workspacePath': task.workspaceKey},
  ]);

  // RPC 成功, 更新本地状态
  final tasks = List<Task>.from(ref.read(allTasksProvider));
  final i = tasks.indexWhere((t) => t.id == task.id);
  if (i != -1) {
    tasks[i] = tasks[i].copyWith(
      archived: !task.archived,
      updatedAt: DateTime.now(),
    );
    ref.read(allTasksProvider.notifier).state = tasks;
  }
}
