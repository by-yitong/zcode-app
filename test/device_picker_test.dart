// 设备选择 (design §3, 账号链路):
// 纯逻辑 (不触网):
// - RemoteDevice → ZcodeSession 映射与回退值
// - isValid: 有 mid 才可连 (ws2 URL 参数)
// - 会话持久化 roundtrip (deviceName/appVersion 不丢)
// - mid 尾号展示
// - 可选判定 (在线 + 有 mid) 与在线优先分组
// Widget:
// - 列表按「在线」「离线」分段; 离线设备调暗且不可选
// - 刷新: 下拉 / 回到前台 / 刷新按钮 (静默刷新保留当前画面, 失败不打断)
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/network/zcode_account_api.dart';
import 'package:zcode_app/core/storage/secure_storage.dart';
import 'package:zcode_app/data/models/zcode_account.dart';
import 'package:zcode_app/data/models/zcode_session.dart';
import 'package:zcode_app/data/repositories/repositories.dart';
import 'package:zcode_app/features/auth/screens/device_picker_screen.dart';
import 'package:zcode_app/providers/app_providers.dart';
import 'package:zcode_app/shared/theme/app_design_tokens.dart';
import 'package:zcode_app/shared/theme/app_theme.dart';

RemoteDevice _device({
  String? mid,
  Map<String, dynamic>? meta,
  bool online = true,
  String sid = 'd_sid_test',
  DateTime? createdAt,
}) {
  return RemoteDevice(
    deviceSid: sid,
    deviceMid: mid,
    online: online,
    createdAt: createdAt,
    meta: meta,
  );
}

/// 账号仓库打桩: 只实现设备页读到的成员
class _FakeAuthRepository implements AuthRepository {
  int saveSessionCalls = 0;

  @override
  Future<ZcodeAccount?> restoreAccount() async =>
      const ZcodeAccount(jwt: 'jwt_test');

  @override
  Future<void> saveSession(ZcodeSession session) async {
    saveSessionCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName} 未在测试中使用');
}

/// 安全存储打桩: 只实现设备页读写的成员
class _FakeStorage implements SecureStorageService {
  Map<String, dynamic>? lastDevice;
  Map<String, dynamic>? savedLastDevice;
  int saveLastDeviceCalls = 0;

  @override
  Future<Map<String, dynamic>?> getLastDevice() async => lastDevice;

  @override
  Future<void> saveLastDevice(Map<String, dynamic> device) async {
    saveLastDeviceCalls++;
    savedLastDevice = device;
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName} 未在测试中使用');
}

/// 拉起设备页 (设备列表走注入的 [respond], 不触网; 每次加载调用一次)。
///
/// [settle] 为 false 时只渲染一帧不等待, 供「首次加载挂起」的场景使用。
Future<({_FakeAuthRepository auth, _FakeStorage storage})> _pumpPicker(
  WidgetTester tester,
  Future<List<RemoteDevice>> Function() respond, {
  Map<String, dynamic>? lastDevice,
  bool settle = true,
}) async {
  final auth = _FakeAuthRepository();
  final storage = _FakeStorage()..lastDevice = lastDevice;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        secureStorageProvider.overrideWithValue(storage),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: DevicePickerScreen(loadDevices: (jwt) => respond()),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return (auth: auth, storage: storage);
}

/// 固定设备列表的便捷封装
Future<({_FakeAuthRepository auth, _FakeStorage storage})> _pumpDevices(
  WidgetTester tester,
  List<RemoteDevice> devices, {
  Map<String, dynamic>? lastDevice,
}) => _pumpPicker(tester, () async => devices, lastDevice: lastDevice);

/// 下拉触发刷新
Future<void> _pullToRefresh(WidgetTester tester) async {
  await tester.drag(find.byType(RefreshIndicator), const Offset(0, 300));
  await tester.pump();
  // 指示器先收拢到刷新位 (snap 动画) 才触发 onRefresh, 需推进时间
  await tester.pump(const Duration(seconds: 1));
}

/// 模拟 App 切到后台再回到前台
void _resumeApp(WidgetTester tester) {
  // binding 的这个入口是 protected, 测试里只能直接调
  // ignore: invalid_use_of_protected_member
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  // ignore: invalid_use_of_protected_member
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

/// 右上角刷新按钮
IconButton _refreshButton(WidgetTester tester) =>
    tester.widget<IconButton>(find.byType(IconButton));

/// 设备名所在行 (每行的 ListTile)
ListTile _tileOf(WidgetTester tester, String name) => tester.widget<ListTile>(
  find.ancestor(of: find.text(name), matching: find.byType(ListTile)),
);

/// 设备行的整体透明度 (卡片内包一层 Opacity, 离线行 < 1)
double _rowOpacity(WidgetTester tester, String name) => tester
    .widget<Opacity>(
      find.ancestor(of: find.text(name), matching: find.byType(Opacity)),
    )
    .opacity;

/// 文本在屏幕上的纵向位置 (断言列表顺序用)
double _dy(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

// 三台设备: 服务端顺序故意把离线的放最前, 验证列表重排
final _offlineLaptop = _device(
  sid: 'd_off',
  mid: 'mid_off',
  online: false,
  meta: {'platform': 'win32', 'name': 'Old Laptop'},
);
final _onlineMac = _device(
  sid: 'd_mac',
  mid: 'mid_mac',
  meta: {'platform': 'darwin', 'name': 'MacBook Pro'},
);

/// 同一台笔记本转为在线 (刷新测试用)
final _onlineLaptop = _device(
  sid: 'd_off',
  mid: 'mid_off',
  meta: {'platform': 'win32', 'name': 'Old Laptop'},
);
final _onlineMini = _device(
  sid: 'd_mini',
  mid: 'mid_mini',
  meta: {'platform': 'linux', 'name': 'Mini Studio'},
);

void main() {
  group('sessionFromDevice (design §3 映射)', () {
    test('完整 meta → sid/mid/name/version 全映射', () {
      final session = DevicePickerScreen.sessionFromDevice(
        _device(
          mid: 'mid_abcdef123',
          meta: {
            'platform': 'darwin',
            'version': '3.17.0',
            'name': '我的 MacBook',
          },
        ),
      );
      expect(session.deviceSid, 'd_sid_test');
      expect(session.mid, 'mid_abcdef123');
      expect(session.deviceName, '我的 MacBook');
      expect(session.appVersion, '3.17.0');
      expect(session.isValid, isTrue);
    });

    test('meta 缺席 → deviceName=mobile-browser, appVersion=3.16.2', () {
      final session = DevicePickerScreen.sessionFromDevice(
        _device(mid: 'm1', meta: null),
      );
      expect(session.deviceName, 'mobile-browser');
      expect(session.appVersion, '3.16.2');
    });

    test('meta 缺 name/version → 同样回退', () {
      final session = DevicePickerScreen.sessionFromDevice(
        _device(mid: 'm1', meta: {'platform': 'win32'}),
      );
      expect(session.deviceName, 'mobile-browser');
      expect(session.appVersion, '3.16.2');
    });

    test('mid 缺席 → mid 空串且 isValid=false (UI 应禁点)', () {
      final session = DevicePickerScreen.sessionFromDevice(
        _device(mid: null, meta: {'name': 'X', 'version': '3.16.2'}),
      );
      expect(session.mid, '');
      expect(session.isValid, isFalse);
    });
  });

  group('会话持久化 roundtrip (账号链路字段不丢)', () {
    test('toJson → fromJson 保留 appVersion + 全部字段', () {
      final session = DevicePickerScreen.sessionFromDevice(
        _device(mid: 'mid_x', meta: {'name': 'Dev Box', 'version': '3.16.3'}),
      );
      final restored = ZcodeSession.fromJson(session.toJson());
      expect(restored.appVersion, '3.16.3');
      expect(restored.deviceSid, 'd_sid_test');
      expect(restored.mid, 'mid_x');
      expect(restored.deviceName, 'Dev Box');
      expect(restored.isValid, isTrue);
    });
  });

  group('midSuffix (尾号展示)', () {
    test('长 mid → 后 6 位', () {
      expect(DevicePickerScreen.midSuffix('m-abcdef123456'), '123456');
    });

    test('短 mid → 原样', () {
      expect(DevicePickerScreen.midSuffix('abc123'), 'abc123');
      expect(DevicePickerScreen.midSuffix('ab'), 'ab');
    });

    test('无 mid → 占位符', () {
      expect(DevicePickerScreen.midSuffix(null), '—');
      expect(DevicePickerScreen.midSuffix(''), '—');
    });
  });

  group('isSelectable (在线 + 有 mid 才可连)', () {
    test('在线且有 mid → 可选', () {
      expect(DevicePickerScreen.isSelectable(_device(mid: 'm1')), isTrue);
    });

    test('离线 → 不可选 (即使有 mid)', () {
      expect(
        DevicePickerScreen.isSelectable(_device(mid: 'm1', online: false)),
        isFalse,
      );
    });

    test('在线但缺 mid → 不可选 (ws2 URL 必填 mid)', () {
      expect(DevicePickerScreen.isSelectable(_device(mid: null)), isFalse);
      expect(DevicePickerScreen.isSelectable(_device(mid: '')), isFalse);
    });
  });

  group('groupByOnline (在线优先分组)', () {
    test('在线在前、离线在后; 段内保持服务端顺序', () {
      final a = _device(mid: 'a', online: false);
      final b = _device(mid: 'b');
      final c = _device(mid: 'c', online: false);
      final d = _device(mid: 'd');

      final groups = DevicePickerScreen.groupByOnline([a, b, c, d]);

      expect(groups.online, [b, d]);
      expect(groups.offline, [a, c]);
    });

    test('空列表 → 两组皆空', () {
      final groups = DevicePickerScreen.groupByOnline(const []);
      expect(groups.online, isEmpty);
      expect(groups.offline, isEmpty);
    });
  });

  group('groupDevices (同一台电脑的登记合并为一条)', () {
    final oldRegistration = _device(
      sid: 'd_old',
      mid: 'mid_fedora',
      online: false,
      createdAt: DateTime.utc(2026, 6),
      meta: {'name': 'fedora', 'platform': 'linux', 'version': '3.17.2'},
    );
    final currentRegistration = _device(
      sid: 'd_cur',
      mid: 'mid_fedora',
      createdAt: DateTime.utc(2026, 11),
      meta: {'name': 'fedora', 'platform': 'linux', 'version': '4.1.2'},
    );

    test('同一 device_mid 的在线 / 离线登记合并为一条, 整条按在线算', () {
      final groups = DevicePickerScreen.groupDevices([
        oldRegistration,
        currentRegistration,
      ]);

      expect(groups, hasLength(1));
      final group = groups.single;
      expect(group.online, isTrue);
      expect(group.deviceMid, 'mid_fedora');
      expect(group.connections.map((d) => d.deviceSid), ['d_old', 'd_cur']);
      expect(group.onlineConnections.map((d) => d.deviceSid), ['d_cur']);
      // 版本等信息取在线的那条
      expect(group.representative.deviceSid, 'd_cur');
      expect(group.name, 'fedora');
      expect(group.platform, 'linux');
    });

    test('条目顺序 = 各电脑首条登记在服务端列表里的顺序; 缺 mid 的登记各自成条', () {
      final a = _device(sid: 'a1', mid: 'mid_a');
      final b = _device(sid: 'b1', mid: 'mid_b');
      final a2 = _device(sid: 'a2', mid: 'mid_a');
      final noMid1 = _device(sid: 'n1', mid: null);
      final noMid2 = _device(sid: 'n2', mid: '');

      final groups = DevicePickerScreen.groupDevices([
        a,
        b,
        a2,
        noMid1,
        noMid2,
      ]);

      expect(groups.map((g) => g.deviceMid), ['mid_a', 'mid_b', '', '']);
      expect(groups[0].connections.map((d) => d.deviceSid), ['a1', 'a2']);
      expect(groups[0].onlineConnections, hasLength(2));
      expect(groups[2].connections.single.deviceSid, 'n1');
      expect(groups[3].connections.single.deviceSid, 'n2');
    });

    test('全部离线: 条目离线, 代表取最近登记的一条, 名字取任一带名字的登记', () {
      final groups = DevicePickerScreen.groupDevices([
        oldRegistration,
        _device(
          sid: 'd_older',
          mid: 'mid_fedora',
          online: false,
          createdAt: DateTime.utc(2026, 1),
          meta: {'platform': 'linux', 'version': '3.14.0'},
        ),
      ]);

      final group = groups.single;
      expect(group.online, isFalse);
      expect(group.onlineConnections, isEmpty);
      expect(group.representative.deviceSid, 'd_old');
      expect(group.name, 'fedora');
    });

    test('登记都没上报名字 → 回退首条登记的显示名', () {
      final groups = DevicePickerScreen.groupDevices([
        _device(sid: 'd_x', mid: 'mid_x', meta: {'name': ''}),
      ]);
      expect(groups.single.name, 'd_x');
    });
  });

  group('isKnownOffline (启动页用: 上次连接的电脑是否确定离线)', () {
    test('登记在, 且所在电脑没有任何在线登记 → 离线', () {
      expect(
        DevicePickerScreen.isKnownOffline([_offlineLaptop], 'd_off'),
        isTrue,
      );
    });

    test('同一台电脑的另一条登记在线 → 不算离线', () {
      expect(
        DevicePickerScreen.isKnownOffline([
          _offlineLaptop,
          _onlineLaptop,
        ], 'd_off'),
        isFalse,
      );
      expect(DevicePickerScreen.isKnownOffline([_onlineMac], 'd_mac'), isFalse);
    });

    test('登记已不存在 (设备列表里查不到) → 不算离线, 交给连接流程', () {
      expect(
        DevicePickerScreen.isKnownOffline([_onlineMac], 'd_gone'),
        isFalse,
      );
      expect(DevicePickerScreen.isKnownOffline(const [], 'd_off'), isFalse);
    });
  });

  group('DevicePickerScreen 列表 (在线 / 离线分段)', () {
    testWidgets('在线段排在前、离线段在后, 分区标题带数量', (tester) async {
      await _pumpDevices(tester, [_offlineLaptop, _onlineMac, _onlineMini]);

      expect(find.text('在线 · 2'), findsOneWidget);
      expect(find.text('离线 · 1'), findsOneWidget);

      // 纵向顺序: 在线标题 → 在线卡 ×2 → 离线标题 → 离线卡
      expect(_dy(tester, '在线 · 2'), lessThan(_dy(tester, 'MacBook Pro')));
      expect(_dy(tester, 'MacBook Pro'), lessThan(_dy(tester, 'Mini Studio')));
      expect(_dy(tester, 'Mini Studio'), lessThan(_dy(tester, '离线 · 1')));
      expect(_dy(tester, '离线 · 1'), lessThan(_dy(tester, 'Old Laptop')));
    });

    testWidgets('每行行尾标明「在线」/「离线」', (tester) async {
      await _pumpDevices(tester, [_offlineLaptop, _onlineMac]);

      expect(find.text('在线'), findsOneWidget);
      expect(find.text('离线'), findsOneWidget);
    });

    testWidgets('离线设备不可选: 置灰禁用, 点击不产生任何连接动作', (tester) async {
      final h = await _pumpDevices(tester, [
        _offlineLaptop,
        _onlineMac,
        _onlineMini,
      ]);

      final tile = _tileOf(tester, 'Old Laptop');
      expect(tile.enabled, isFalse);
      expect(tile.onTap, isNull);
      // 整行调暗 (不是 Material 38% 禁用色: 名称与「离线」仍要读得清)
      expect(_rowOpacity(tester, 'Old Laptop'), AppOpacity.disabled);

      await tester.tap(find.text('Old Laptop'));
      await tester.pumpAndSettle();

      expect(h.auth.saveSessionCalls, 0);
      expect(h.storage.saveLastDeviceCalls, 0);
      // 仍停留在设备选择页
      expect(find.text('选择设备'), findsOneWidget);
    });

    testWidgets('在线设备可选', (tester) async {
      await _pumpDevices(tester, [_offlineLaptop, _onlineMac]);

      final tile = _tileOf(tester, 'MacBook Pro');
      expect(tile.enabled, isTrue);
      expect(tile.onTap, isNotNull);
      // 在线行不调暗
      expect(_rowOpacity(tester, 'MacBook Pro'), 1);
    });

    testWidgets('在线但缺 mid 的设备仍不可选 (原有约束保留)', (tester) async {
      await _pumpDevices(tester, [
        _device(sid: 'd_nomid', mid: null, meta: {'name': 'No Mid'}),
      ]);

      final tile = _tileOf(tester, 'No Mid');
      expect(tile.enabled, isFalse);
      expect(tile.onTap, isNull);
      expect(find.text('在线'), findsOneWidget);
    });

    testWidgets('全部离线: 不渲染「在线」段, 列表底部给出行动提示', (tester) async {
      await _pumpDevices(tester, [
        _offlineLaptop,
        _device(
          sid: 'd_off2',
          mid: 'mid_2',
          online: false,
          meta: {'name': 'Asleep PC'},
        ),
      ]);

      expect(find.text('离线 · 2'), findsOneWidget);
      expect(find.textContaining('在线 ·'), findsNothing);
      expect(find.text('在线'), findsNothing);
      expect(find.textContaining('没有在线的设备'), findsOneWidget);
      for (final name in const ['Old Laptop', 'Asleep PC']) {
        expect(_tileOf(tester, name).onTap, isNull);
      }
    });

    testWidgets('全部在线: 不渲染「离线」段与行动提示', (tester) async {
      await _pumpDevices(tester, [_onlineMac, _onlineMini]);

      expect(find.text('在线 · 2'), findsOneWidget);
      expect(find.textContaining('离线'), findsNothing);
      expect(find.textContaining('没有在线的设备'), findsNothing);
    });

    testWidgets('上次使用的设备保留「上次使用」标记 (离线时同样显示)', (tester) async {
      await _pumpDevices(
        tester,
        [_offlineLaptop, _onlineMac],
        lastDevice: {'deviceSid': 'd_off', 'deviceMid': 'mid_off'},
      );

      expect(find.text('上次使用'), findsOneWidget);
      expect(_tileOf(tester, 'Old Laptop').enabled, isFalse);
    });
  });

  group('DevicePickerScreen 同一台电脑合并显示', () {
    final fedoraOld = _device(
      sid: 'd_fed_old',
      mid: 'mid_6046bf',
      online: false,
      meta: {'name': 'fedora', 'platform': 'linux', 'version': '3.17.2'},
    );
    final fedoraCurrent = _device(
      sid: 'd_fed_cur',
      mid: 'mid_6046bf',
      meta: {'name': 'fedora', 'platform': 'linux', 'version': '4.1.2'},
    );

    testWidgets('在线与离线的登记只显示一条: 算在线、可点、版本取在线的那条', (tester) async {
      await _pumpDevices(tester, [
        fedoraOld,
        fedoraCurrent,
        _device(
          sid: 'd_admin',
          mid: 'mid_535208',
          online: false,
          meta: {'name': 'admin', 'platform': 'win32', 'version': '4.0.0'},
        ),
      ]);

      expect(find.text('在线 · 1'), findsOneWidget);
      expect(find.text('离线 · 1'), findsOneWidget);
      // 合并后 fedora 只出现一次, 且整条不调暗
      expect(find.text('fedora'), findsOneWidget);
      expect(_rowOpacity(tester, 'fedora'), 1);
      expect(_tileOf(tester, 'fedora').onTap, isNotNull);
      expect(find.textContaining('v4.1.2'), findsOneWidget);
      expect(find.textContaining('v3.17.2'), findsNothing);
      expect(_tileOf(tester, 'admin').onTap, isNull);
    });

    testWidgets('同一台电脑上多个 ZCode 在线: 先弹出连接列表, 选定后再连接', (tester) async {
      final h = await _pumpDevices(tester, [
        fedoraCurrent,
        _device(
          sid: 'd_fed_cur2',
          mid: 'mid_6046bf',
          meta: {'name': 'fedora', 'platform': 'linux', 'version': '4.0.9'},
        ),
      ]);

      expect(find.text('在线 · 1'), findsOneWidget);
      expect(find.textContaining('2 个连接'), findsOneWidget);
      expect(find.text('ZCode v4.1.2'), findsNothing);

      await tester.tap(find.text('fedora'));
      await tester.pumpAndSettle();

      expect(find.text('ZCode v4.1.2'), findsOneWidget);
      expect(find.text('ZCode v4.0.9'), findsOneWidget);

      await tester.tap(find.text('ZCode v4.0.9'));
      await tester.pumpAndSettle();

      // 连接落到选定的那条登记上
      expect(h.auth.saveSessionCalls, 1);
      expect(h.storage.savedLastDevice?['deviceSid'], 'd_fed_cur2');
    });
  });

  group('DevicePickerScreen 刷新 (下拉 / 回前台 / 刷新按钮)', () {
    testWidgets('下拉刷新: 重拉设备列表, 刷新期间保留原列表', (tester) async {
      final pending = Completer<List<RemoteDevice>>();
      var calls = 0;
      await _pumpPicker(
        tester,
        () async => ++calls == 1 ? [_offlineLaptop] : pending.future,
      );
      expect(find.text('离线 · 1'), findsOneWidget);

      await _pullToRefresh(tester);

      // 刷新进行中: 仍在设备页, 原列表未被全屏 loading 顶掉
      expect(calls, 2);
      expect(find.text('Old Laptop'), findsOneWidget);
      expect(find.byType(RefreshIndicator), findsOneWidget);

      // 桌面端已上线: 同一台设备从离线段挪到在线段
      pending.complete([_onlineMac, _onlineLaptop]);
      await tester.pumpAndSettle();

      expect(find.text('在线 · 2'), findsOneWidget);
      expect(find.textContaining('离线'), findsNothing);
      expect(find.text('在线'), findsNWidgets(2));
      expect(_tileOf(tester, 'Old Laptop').onTap, isNotNull);
    });

    testWidgets('回到前台: 静默重拉设备列表', (tester) async {
      final pending = Completer<List<RemoteDevice>>();
      var calls = 0;
      await _pumpPicker(
        tester,
        () async => ++calls == 1 ? [_offlineLaptop] : pending.future,
      );

      _resumeApp(tester);
      await tester.pump();

      expect(calls, 2);
      expect(find.text('Old Laptop'), findsOneWidget);
      expect(find.text('离线 · 1'), findsOneWidget);

      pending.complete([_onlineMac]);
      await tester.pumpAndSettle();

      expect(find.text('在线 · 1'), findsOneWidget);
      expect(find.textContaining('离线'), findsNothing);
    });

    testWidgets('首次加载尚未完成时回到前台: 不重复发起加载', (tester) async {
      final pending = Completer<List<RemoteDevice>>();
      var calls = 0;
      await _pumpPicker(tester, () async {
        calls++;
        return pending.future;
      }, settle: false);
      expect(calls, 1);

      _resumeApp(tester);
      await tester.pump();
      expect(calls, 1);

      pending.complete([_onlineMac]);
      await tester.pumpAndSettle();
      expect(find.text('MacBook Pro'), findsOneWidget);
    });

    testWidgets('刷新进行中再次触发 (回前台 + 下拉): 复用同一次加载', (tester) async {
      final pending = Completer<List<RemoteDevice>>();
      var calls = 0;
      await _pumpPicker(
        tester,
        () async => ++calls == 1 ? [_onlineMac] : pending.future,
      );

      _resumeApp(tester);
      _resumeApp(tester);
      await _pullToRefresh(tester);
      expect(calls, 2);

      pending.complete([_onlineMac]);
      await tester.pumpAndSettle();
      expect(calls, 2);
    });

    testWidgets('刷新按钮: 静默刷新, 进行中显示进度并禁用, 完成后恢复', (tester) async {
      final pending = Completer<List<RemoteDevice>>();
      var calls = 0;
      await _pumpPicker(
        tester,
        () async => ++calls == 1 ? [_offlineLaptop] : pending.future,
      );

      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pump();

      expect(calls, 2);
      expect(find.text('Old Laptop'), findsOneWidget);
      expect(_refreshButton(tester).onPressed, isNull);
      expect(
        find.descendant(
          of: find.byType(IconButton),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      pending.complete([_onlineMac]);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
      expect(_refreshButton(tester).onPressed, isNotNull);
      expect(find.text('在线 · 1'), findsOneWidget);
    });

    testWidgets('静默刷新失败: 保留已显示的列表, 仅提示', (tester) async {
      var calls = 0;
      await _pumpPicker(
        tester,
        () async =>
            ++calls == 1 ? [_onlineMac] : throw Exception('network down'),
      );

      await _pullToRefresh(tester);
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(find.text('MacBook Pro'), findsOneWidget);
      expect(find.text('加载失败'), findsNothing);
      expect(find.text('刷新失败，请检查网络后重试'), findsOneWidget);
    });

    testWidgets('静默刷新遇到账号过期: 切到「重新登录」态', (tester) async {
      var calls = 0;
      await _pumpPicker(
        tester,
        () async =>
            ++calls == 1 ? [_onlineMac] : throw AccountAuthExpiredException(),
      );

      await _pullToRefresh(tester);
      await tester.pumpAndSettle();

      // 错误态的标题与副标题都是这句
      expect(find.text('账号登录已过期'), findsNWidgets(2));
      expect(find.text('重新登录'), findsOneWidget);
      expect(find.text('MacBook Pro'), findsNothing);
    });

    testWidgets('空态: 下拉可重拉 (等桌面端上报设备)', (tester) async {
      var calls = 0;
      await _pumpPicker(
        tester,
        () async => ++calls == 1 ? const [] : [_onlineMac],
      );
      expect(find.text('暂无可用设备'), findsOneWidget);

      await _pullToRefresh(tester);
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(find.text('MacBook Pro'), findsOneWidget);
    });

    testWidgets('错误态: 回到前台自动重试', (tester) async {
      var calls = 0;
      await _pumpPicker(
        tester,
        () async => ++calls == 1 ? throw Exception('offline') : [_onlineMac],
      );
      expect(find.text('加载失败'), findsOneWidget);

      _resumeApp(tester);
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(find.text('MacBook Pro'), findsOneWidget);
    });
  });
}
