import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/zcode_account_api.dart';
import '../../../../data/models/zcode_session.dart';
import '../../../../shared/theme/app_design_tokens.dart';
import '../../../../shared/theme/app_router.dart';
import '../../../shared/widgets/app_section_header.dart';
import '../../../providers/app_providers.dart';

/// 设备选择页 (账号登录后, design §3)
///
/// listDevices 拉取已配对桌面端 → 点选 → 组装 accountJwt 会话 →
/// 与旧登录一致地走 splash (连 relay + 加载工作区)。
///
/// 列表按「在线」「离线」分段 (对齐 web /remote/v4 设备页): 离线设备
/// 整行调暗、标「离线」且不可选 — ws2 配对要求桌面端在线。
///
/// 设备列表支持下拉刷新, 且 App 回到前台时静默重拉 (桌面端上下线后无需手动刷新)。
class DevicePickerScreen extends ConsumerStatefulWidget {
  /// 设备列表加载器 (测试注入; 缺省走 [ZcodeAccountApi.listDevices])
  final Future<List<RemoteDevice>> Function(String jwt)? loadDevices;

  const DevicePickerScreen({super.key, this.loadDevices});

  @override
  ConsumerState<DevicePickerScreen> createState() => _DevicePickerScreenState();

  // ── 纯逻辑 (静态, 供单测; 不触网) ────────────────────────

  /// 设备 → 账号链路会话映射 (design §3)
  ///
  /// mid 缺席为空串 (isValid=false, UI 侧禁点)。
  static ZcodeSession sessionFromDevice(RemoteDevice device) {
    return ZcodeSession(
      mid: device.deviceMid ?? '',
      deviceSid: device.deviceSid,
      deviceName: deviceNameOf(device),
      appVersion: appVersionOf(device),
    );
  }

  /// 会话 deviceName: meta.name 优先, 缺席回退 mobile-browser
  static String deviceNameOf(RemoteDevice device) {
    final name = device.meta?['name'];
    return name is String && name.isNotEmpty ? name : 'mobile-browser';
  }

  /// 对端桌面端版本: meta.version 优先, 缺省 3.16.2 (契约缺省值)
  static String appVersionOf(RemoteDevice device) {
    final v = device.meta?['version'];
    return v is String && v.isNotEmpty ? v : '3.16.2';
  }

  /// mid 尾号 (展示用, 无 mid → '—')
  static String midSuffix(String? mid) {
    if (mid == null || mid.isEmpty) return '—';
    return mid.length <= 6 ? mid : mid.substring(mid.length - 6);
  }

  /// 登记上报的平台名 (缺席回退「未知平台」)
  static String platformOf(RemoteDevice device) {
    final p = device.meta?['platform'];
    return p is String && p.isNotEmpty ? p : '未知平台';
  }

  /// 设备是否可选择: 桌面端在线, 且带 mid (ws2 URL 必填参数)。
  static bool isSelectable(RemoteDevice device) =>
      device.online && (device.deviceMid ?? '').isNotEmpty;

  /// 在线优先分段: 「在线」「离线」两段, 段内保持原顺序。
  static ({List<T> online, List<T> offline}) partition<T>(
    List<T> items,
    bool Function(T item) isOnline,
  ) {
    final online = <T>[];
    final offline = <T>[];
    for (final item in items) {
      (isOnline(item) ? online : offline).add(item);
    }
    return (online: online, offline: offline);
  }

  /// 设备登记按在线优先分段 (见 [partition])。
  static ({List<RemoteDevice> online, List<RemoteDevice> offline})
  groupByOnline(List<RemoteDevice> devices) =>
      partition(devices, (d) => d.online);

  /// 某条设备登记所在的电脑是否「确定离线」: 登记还在, 且它所在的电脑
  /// (同一 device_mid 的全部登记) 没有任何一条在线。登记已不存在 → false
  /// (交给连接流程处理)。启动页据此决定要不要直接去设备选择页。
  static bool isKnownOffline(List<RemoteDevice> devices, String deviceSid) {
    for (final group in groupDevices(devices)) {
      if (group.connections.any((d) => d.deviceSid == deviceSid)) {
        return !group.online;
      }
    }
    return false;
  }

  /// 按电脑合并设备登记 (对齐网页端): 同一 device_mid 的登记归为一条
  /// [DeviceGroup], 缺 mid 的登记各自成条。条目顺序 = 各电脑首条登记在
  /// 服务端列表里的顺序。
  ///
  /// 同一台电脑每装过 / 升级过一次 ZCode 就会多一条登记, 不合并的话列表里
  /// 会出现同名的多条 (其中只有当前在运行的那条在线)。
  static List<DeviceGroup> groupDevices(List<RemoteDevice> devices) {
    final byComputer = <String, List<RemoteDevice>>{};
    for (final d in devices) {
      final mid = d.deviceMid ?? '';
      final key = mid.isNotEmpty ? mid : 'sid:${d.deviceSid}';
      byComputer.putIfAbsent(key, () => []).add(d);
    }
    return [
      for (final rows in byComputer.values) DeviceGroup(connections: rows),
    ];
  }
}

/// 设备列表里的一个条目 = 同一台电脑 (同一 device_mid) 的全部登记。
///
/// 在线的登记是「连接」: 这台电脑上每个运行中的 ZCode 各占一条, 连接时
/// 要落到其中一条 (与网页端的 `onlineConnections` 一致)。
class DeviceGroup {
  /// 这台电脑的全部登记, 保持服务端顺序
  final List<RemoteDevice> connections;

  const DeviceGroup({required this.connections});

  /// 这台电脑的 mid (取首条登记的; 缺 mid 时为空串, 此时条目只有一条登记)
  String get deviceMid => connections.first.deviceMid ?? '';

  bool get online => onlineConnections.isNotEmpty;

  /// 在线的登记 — 只有它们可以连接
  List<RemoteDevice> get onlineConnections => [
    for (final d in connections)
      if (d.online) d,
  ];

  /// 显示名: 优先在线登记上报的名字, 其次任意一条带名字的登记
  String get name {
    for (final d in [...onlineConnections, ...connections]) {
      final n = d.meta?['name'];
      if (n is String && n.isNotEmpty) return n;
    }
    return connections.first.displayName;
  }

  String get platform {
    for (final d in connections) {
      final p = d.meta?['platform'];
      if (p is String && p.isNotEmpty) return p;
    }
    return '未知平台';
  }

  /// 版本等信息取自哪条登记: 在线 → 首个在线连接; 全部离线 → 最近登记的一条
  /// (登记时间缺失的排在有时间的之后)
  RemoteDevice get representative {
    if (onlineConnections.isNotEmpty) return onlineConnections.first;
    var latest = connections.first;
    for (final d in connections.skip(1)) {
      final at = d.createdAt;
      if (at != null) {
        final latestAt = latest.createdAt;
        if (latestAt == null || at.isAfter(latestAt)) latest = d;
      }
    }
    return latest;
  }
}

enum _PickerPhase { loading, ready, empty, error }

/// 小号环形进度 (刷新按钮 / 连接中的设备行共用)
const _spinner = SizedBox(
  width: 20,
  height: 20,
  child: CircularProgressIndicator(strokeWidth: 2),
);

class _DevicePickerScreenState extends ConsumerState<DevicePickerScreen>
    with WidgetsBindingObserver {
  final ZcodeAccountApi _api = ZcodeAccountApi();

  List<RemoteDevice> _devices = const [];
  _PickerPhase _phase = _PickerPhase.loading;
  String? _error;

  /// 上次连接设备的 sid (进页回填, 列表项标「上次使用」)
  String? _lastDeviceSid;

  /// JWT 过期 (401) → 引导重新登录而非重试
  bool _authExpired = false;

  /// 正在连接的设备 sid (防重复点击)
  String? _connectingSid;

  /// 进行中的列表加载 (首次加载 / 下拉 / 刷新按钮 / 回前台共用, 防重入)
  Future<void>? _inFlight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 回到前台时静默刷新: 离开期间桌面端可能已上线 / 下线
  /// (对齐 web 设备页「页面重新可见即重拉设备列表」)。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!mounted || _phase == _PickerPhase.loading || _connectingSid != null) {
      return;
    }
    _load(quiet: true);
  }

  /// 拉取设备列表 (同一时刻只跑一个; 进行中时再触发, 复用同一次加载)。
  ///
  /// [quiet] 静默刷新 (下拉 / 刷新按钮 / 回前台): 不切全屏 loading, 保留当前
  /// 画面; 失败时除账号过期外也不打断当前内容, 只提示。
  Future<void> _load({bool quiet = false}) {
    final running = _inFlight;
    if (running != null) return running;
    final future = _runLoad(quiet: quiet).whenComplete(() {
      _inFlight = null;
      if (mounted) setState(() {});
    });
    _inFlight = future;
    if (mounted) setState(() {}); // 刷新按钮切到进度态
    return future;
  }

  Future<void> _runLoad({required bool quiet}) async {
    if (!mounted) return;
    final keepContent = quiet && _phase != _PickerPhase.loading;
    if (!keepContent) {
      setState(() {
        _phase = _PickerPhase.loading;
        _error = null;
        _authExpired = false;
      });
    }

    try {
      final account = await ref.read(authRepositoryProvider).restoreAccount();
      if (account == null || account.jwt.isEmpty) {
        // 没有账号凭据 → 回登录页
        if (!mounted) return;
        context.go(AppRoutes.login);
        return;
      }
      // 上次连接设备 (本地读, 与设备列表并行无依赖, 先取再拉列表)
      final storage = ref.read(secureStorageProvider);
      final lastDevice = await storage.getLastDevice();
      final lastSid = lastDevice?['deviceSid'];
      _lastDeviceSid = lastSid is String && lastSid.isNotEmpty ? lastSid : null;

      final devices =
          await (widget.loadDevices?.call(account.jwt) ??
              _api.listDevices(jwtOverride: account.jwt));
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _phase = devices.isEmpty ? _PickerPhase.empty : _PickerPhase.ready;
        _error = null;
        _authExpired = false;
      });
      final groups = DevicePickerScreen.groupDevices(devices);
      final online = groups.where((g) => g.online).length;
      appLog.i(
        '[DevicePicker] 设备列表加载: ${devices.length} 条登记, '
        '${groups.length} 台电脑，$online 台在线',
      );
    } on AccountAuthExpiredException {
      // 账号失效必须浮出: 静默刷新时同样切到「重新登录」态
      if (!mounted) return;
      setState(() {
        _phase = _PickerPhase.error;
        _authExpired = true;
        _error = '账号登录已过期';
      });
    } catch (e) {
      if (!mounted) return;
      appLog.w('[DevicePicker] 设备列表加载失败: $e');
      if (keepContent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('刷新失败，请检查网络后重试'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      setState(() {
        _phase = _PickerPhase.error;
        _error = '设备列表加载失败: $e';
      });
    }
  }

  /// 选中设备 → 组装会话 → 走 splash 连接 (与旧登录 _login() 接线一致)
  Future<void> _onTapDevice(RemoteDevice device) async {
    // 离线设备配不上对; 缺 mid 的设备拼不出 ws2 URL — 都不可连
    if (!DevicePickerScreen.isSelectable(device)) return;
    if (_connectingSid != null) return;
    setState(() => _connectingSid = device.deviceSid);

    try {
      final session = DevicePickerScreen.sessionFromDevice(device);
      final authRepo = ref.read(authRepositoryProvider);
      await authRepo.saveSession(session);
      // 记住上次设备 (下次进设备选择页标「上次使用」)
      await ref.read(secureStorageProvider).saveLastDevice({
        'deviceSid': device.deviceSid,
        'deviceMid': device.deviceMid ?? '',
        'deviceName': session.deviceName,
        'appVersion': session.appVersion,
      });
      await ref.read(sessionProvider.notifier).loginWithSession(session);
      if (!mounted) return;
      // 走 Splash: 连 relay + 加载工作区 + 直达聊天页
      context.go(AppRoutes.splash);
    } catch (e) {
      appLog.w('[DevicePicker] 会话保存失败: $e');
      if (!mounted) return;
      setState(() => _connectingSid = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('连接失败: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// 点选设备条目: 只有一个在线连接 → 直接连; 这台电脑上运行着多个 ZCode
  /// → 先弹出连接列表, 选定其中一个再连。
  Future<void> _onTapGroup(DeviceGroup group) async {
    final online = group.onlineConnections;
    if (online.length == 1) {
      await _onTapDevice(online.first);
      return;
    }
    final chosen = await _pickConnection(group);
    if (chosen != null) await _onTapDevice(chosen);
  }

  /// 同一台电脑的多个在线连接里选一个
  Future<RemoteDevice?> _pickConnection(DeviceGroup group) {
    return showModalBottomSheet<RemoteDevice>(
      context: context,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.name, style: theme.textTheme.titleSmall),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '这台电脑上有 ${group.onlineConnections.length} 个 ZCode 在线，'
                      '选择要连接的那个',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              for (final d in group.onlineConnections)
                ListTile(
                  leading: d.deviceSid == _lastDeviceSid
                      ? _lastUsedBadge(theme)
                      : null,
                  title: Text(
                    'ZCode v${DevicePickerScreen.appVersionOf(d)}',
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    '${DevicePickerScreen.platformOf(d)} · ID ${_sidSuffix(d.deviceSid)}',
                    style: AppText.mono(
                      sheetContext,
                      size: AppTextSizes.monoXs,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(d),
                ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        );
      },
    );
  }

  static String _sidSuffix(String sid) =>
      sid.length <= 6 ? sid : sid.substring(sid.length - 6);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('选择设备'),
        actions: [
          IconButton(
            // 静默刷新进行中: 图标换成进度环 (全屏 loading 期间保持原图标)
            icon: _inFlight != null && _phase != _PickerPhase.loading
                ? _spinner
                : const Icon(Icons.refresh_rounded),
            tooltip: '刷新',
            onPressed:
                _inFlight != null ||
                    _phase == _PickerPhase.loading ||
                    _connectingSid != null
                ? null
                : () => _load(quiet: true),
          ),
        ],
      ),
      body: SafeArea(
        child: switch (_phase) {
          _PickerPhase.loading => const Center(
            child: CircularProgressIndicator(),
          ),
          // 列表 / 空态 / 错误态都可下拉重拉设备
          _PickerPhase.empty => _refreshable(
            _statusView(
              icon: Icons.desktop_access_disabled_rounded,
              title: '暂无可用设备',
              subtitle: '桌面端未上报设备，请先在桌面端开启远程控制',
              action: FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重试'),
              ),
            ),
          ),
          _PickerPhase.error => _refreshable(
            _statusView(
              icon: Icons.key_off_rounded,
              title: _authExpired ? '账号登录已过期' : '加载失败',
              subtitle: _error ?? '未知错误',
              action: _authExpired
                  ? FilledButton.icon(
                      onPressed: () => context.go(AppRoutes.login),
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('重新登录'),
                    )
                  : FilledButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('重试'),
                    ),
            ),
          ),
          _PickerPhase.ready => _refreshable(_deviceList(theme)),
        },
      ),
    );
  }

  /// 下拉刷新包裹: 内容不足一屏时也能下拉 (AlwaysScrollable)。
  /// 连接设备进行中不响应下拉, 避免重拉列表打断连接流程。
  Widget _refreshable(Widget child) {
    return RefreshIndicator(
      onRefresh: () async {
        if (_connectingSid != null) return;
        await _load(quiet: true);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: child,
      ),
    );
  }

  /// 设备列表: 按电脑合并后, 分「在线」「离线」两段 (标题带数量 = 电脑台数),
  /// 在线在前; 空段不渲染。全部离线时列表底部给出行动提示。
  Widget _deviceList(ThemeData theme) {
    final groups = DevicePickerScreen.partition(
      DevicePickerScreen.groupDevices(_devices),
      (g) => g.online,
    );
    final children = <Widget>[];

    void addSection(String title, List<DeviceGroup> computers) {
      if (computers.isEmpty) return;
      children.add(AppSectionHeader(title: '$title · ${computers.length}'));
      children.add(
        Column(
          spacing: AppSpacing.md,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final g in computers) _deviceCard(theme, g)],
        ),
      );
    }

    addSection('在线', groups.online);
    addSection('离线', groups.offline);
    if (groups.online.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.lg),
          child: Text(
            '没有在线的设备。请在电脑端打开 ZCode 并登录同一账号，然后刷新。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// 一台电脑一个条目 (无边框圆角块, 只留半透明底)。
  ///
  /// 电脑名后跟状态标 (● 在线 / ○ 离线); 离线条目整体调暗且不可点。
  /// 只有在线的电脑可点 (与 web 设备页一致)。
  Widget _deviceCard(ThemeData theme, DeviceGroup group) {
    final online = group.online;
    final selectable = online && group.deviceMid.isNotEmpty;
    final connecting = group.connections.any(
      (d) => d.deviceSid == _connectingSid,
    );
    final isLastUsed = group.connections.any(
      (d) => d.deviceSid == _lastDeviceSid,
    );
    // 这台电脑上多个 ZCode 在线时版本各行不一, 版本行改显示连接数
    // (具体连哪个在连接列表里选)
    final count = group.onlineConnections.length;
    final detail = count > 1
        ? '$count 个连接'
        : 'v${DevicePickerScreen.appVersionOf(group.representative)}';

    // 无边框的圆角块: 只留半透明底, 不画描边 (卡片主题默认带一圈细描边)
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Opacity(
        opacity: online ? 1 : AppOpacity.disabled,
        child: ListTile(
          enabled: selectable,
          onTap: selectable && !connecting ? () => _onTapGroup(group) : null,
          title: Row(
            children: [
              Flexible(
                child: Text(
                  group.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (isLastUsed) ...[
                const SizedBox(width: AppSpacing.sm),
                _lastUsedBadge(theme),
              ],
              const SizedBox(width: AppSpacing.sm),
              _statusMark(theme, online),
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              '${group.platform} · $detail · '
              'MID 尾号 ${DevicePickerScreen.midSuffix(group.deviceMid)}',
              style: AppText.mono(
                context,
                size: AppTextSizes.monoXs,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          // 尾部只放状态性图标: 连接中 = 进度环; 在线但缺 mid = 禁用图标
          trailing: connecting
              ? _spinner
              : online && group.deviceMid.isEmpty
              ? Tooltip(
                  message: '设备缺少 mid，无法连接',
                  child: Icon(
                    Icons.block_rounded,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : null,
        ),
      ),
    );
  }

  /// 「上次使用」小标签 (primary 电光蓝低透明底 + primary 文字, 非绿/紫/琥珀)
  Widget _lastUsedBadge(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(
        '上次使用',
        style: TextStyle(
          fontSize: AppTextSizes.caption,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  /// 行内状态标: 状态点 + 「在线」/「离线」, 紧跟设备名 (整行自解释, 不依赖分区)。
  ///
  /// 在线 = 主题色 (电光蓝) 实心点; 离线 = 主文字色空心环 — 离线行整体
  /// 调暗后仍读得清。按任务卡禁用绿色系指示色。
  Widget _statusMark(ThemeData theme, bool online) {
    final color = online
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: online ? color : Colors.transparent,
            border: Border.all(color: color, width: 2),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          online ? '在线' : '离线',
          style: TextStyle(
            fontSize: AppTextSizes.caption,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _statusView({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 44, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: AppSpacing.lg),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: AppSpacing.xl),
              action,
            ],
          ],
        ),
      ),
    );
  }
}
