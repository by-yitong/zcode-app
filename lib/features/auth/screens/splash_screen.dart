import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/zcode_account_api.dart';
import '../../../../data/models/zcode_session.dart';
import '../../../../shared/entry_workspace.dart';
import '../../../../shared/theme/app_design_tokens.dart';
import '../../../../shared/theme/app_router.dart';
import '../../../providers/app_providers.dart';
import 'device_picker_screen.dart';

/// 启动页 — 黑底 + Z logo,与原生 launch_background.xml 无缝衔接。
/// 检查 session → 连接 relay → 加载工作区 → 进入主页。
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeAnimation;
  String _status = '正在连接...';

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    _fadeAnimation = CurvedAnimation(parent: _controller, curve: Curves.easeIn);
    _controller.forward();
    _checkSession();
  }

  Future<void> _checkSession() async {
    await Future.delayed(const Duration(milliseconds: 600));

    if (!mounted) return;

    final session = ref.read(sessionProvider);
    session.when(
      data: (s) {
        if (s != null && s.isValid) {
          _connectRelayWithDevicePrecheck(s.deviceSid);
        } else {
          _routeWithoutSession();
        }
      },
      loading: () {
        Future.delayed(const Duration(milliseconds: 300), _checkSession);
      },
      error: (_, __) {
        _routeWithoutSession();
      },
    );
  }

  /// 有已保存会话时的路由: 先确认那台电脑还在线。
  ///
  /// 设备列表接口秒级返回。电脑已离线 → 直接去设备选择页 (别的电脑可以直接选),
  /// 不用等连接超时才看到错误页; 查询失败 / 超时 / 登记已不存在 → 照旧连接,
  /// 由连接流程给出结果。
  Future<void> _routeWithSession(ZcodeSession session) async {
    if (!mounted) return;
    setState(() => _status = '正在连接服务器...');
    if (await _deviceKnownOffline(session) && mounted) {
      appLog.i('[Splash] 上次连接的电脑已离线, 进入设备选择页');
      context.go(AppRoutes.devicePicker);
      return;
    }
    if (!mounted) return;
    _connectRelay();
  }

  Future<bool> _deviceKnownOffline(ZcodeSession session) async {
    try {
      final account = await ref.read(secureStorageProvider).getAccount();
      if (account == null || account.jwt.isEmpty) return false;
      final devices = await ZcodeAccountApi()
          .listDevices(jwtOverride: account.jwt)
          .timeout(const Duration(seconds: 4));
      return DevicePickerScreen.isKnownOffline(devices, session.deviceSid);
    } catch (e) {
      appLog.d('[Splash] 设备在线状态没查到, 照常连接: $e');
      return false;
    }
  }

  /// 无有效会话时的路由:
  /// - 有账号凭据 (jwt 非空) → 设备选择页 (免重新授权直接选设备)
  /// - 无账号 → 登录引导页
  Future<void> _routeWithoutSession() async {
    try {
      final account = await ref.read(authRepositoryProvider).restoreAccount();
      if (!mounted) return;
      if (account != null && account.jwt.isNotEmpty) {
        context.go(AppRoutes.devicePicker);
        return;
      }
    } catch (e) {
      // 账号读取失败不阻塞, 落回登录页
      appLog.w('[Splash] 账号凭据读取失败, 走登录页: $e');
    }
    if (!mounted) return;
    context.go(AppRoutes.login);
  }

  /// 账号会话的设备在线预判 (启动时):
  /// - 只有恢复到账号凭据 (jwt 非空) 才检查; 无账号的直连会话跳过, 走现有流程。
  /// - listDevices 短超时 (5 秒) 按当前 session.deviceSid 匹配:
  ///   - 匹配到且 online == false → 不再尝试连接, 直接回设备列表页
  ///     (列表自带在线绿点, 用户选在线设备), 避免"连接中"挂到超时。
  ///   - 匹配到且 online == true → 走现有 _connectRelay。
  ///   - 超时 / 接口异常 / 没匹配到 → 全部 fail-open, 走现有 _connectRelay
  ///     (预判本身绝不能卡住启动)。
  Future<void> _connectRelayWithDevicePrecheck(String deviceSid) async {
    if (!mounted) return;
    try {
      final account = await ref.read(authRepositoryProvider).restoreAccount();
      if (!mounted) return;
      if (account != null && account.jwt.isNotEmpty) {
        setState(() => _status = '正在连接服务器...');
        final devices = await ZcodeAccountApi()
            .listDevices(jwtOverride: account.jwt)
            .timeout(const Duration(seconds: 5));
        if (!mounted) return;
        RemoteDevice? target;
        for (final device in devices) {
          if (device.deviceSid == deviceSid) {
            target = device;
            break;
          }
        }
        if (target != null && !target.online) {
          appLog.w('[Splash] 设备离线 (deviceSid=$deviceSid), 回设备列表页');
          context.go(AppRoutes.devicePicker);
          return;
        }
      }
    } catch (e) {
      // 预判失败不阻塞: 超时 / 接口异常 / 账号读取失败都 fail-open
      appLog.w('[Splash] 设备在线预判失败, 按现有流程继续: $e');
    }
    if (!mounted) return;
    _connectRelay();
  }

  /// 连接 relay + 开 bridge + 加载数据, 完成后直达聊天页
  Future<void> _connectRelay() async {
    if (!mounted) return;
    setState(() => _status = '正在连接服务器...');

    try {
      // 1) 连接 relay + 加载工作区
      await ref.read(workspaceListProvider.notifier).load();

      if (!mounted) return;
      setState(() => _status = '正在建立通道...');

      // 2) 选定入口工作区 (上次打开 / 默认) 并开它的 bridge → RPC ready
      //    模型/技能都依赖 _rpcCall, 必须先开 bridge
      final repo = ref.read(workspaceRepositoryProvider);
      var entry = await pickEntryWorkspace(
        ref.read(workspaceListProvider).valueOrNull ?? const [],
      );
      // 桌面端只开着草稿对话时, bootstrap 里没有项目工作区: 先借草稿工作区把桥
      // 打开 — 全局项目树 (含历史项目) 是 RPC, 读到了才能定入口
      final host = entry ?? ref.read(workspaceListProvider.notifier).bridgeHost;
      if (host != null && repo != null) {
        try {
          // 远程工作区 bridge-open 必须传 identity (3.7.7 实测), 本地工作区两者相同
          await repo.openWorkspace(host.workspaceIdentity);
        } catch (e) {
          // bridge 失败不阻塞进入
          appLog.w('[Splash] 入口工作区 bridge 打开失败 (不阻塞): $e');
        }
      }
      if (entry == null && host != null) {
        await ref.read(workspaceListProvider.notifier).loadTree();
        if (!mounted) return;
        entry = await pickEntryWorkspace(
          ref.read(workspaceListProvider).valueOrNull ?? const [],
        );
        // 一个项目都没有 (桌面端只开着草稿对话): 进那个草稿对话
        entry ??= host;
      }
      if (entry != null) {
        // 更新选中工作区 (聊天页标题/identity 用)
        ref.read(selectedWorkspaceProvider.notifier).state = entry;
      }

      if (!mounted) return;
      setState(() => _status = '正在加载数据...');

      // 3) RPC ready 后, 模型/技能会通过 onRpcReadyChange 自动加载
      //    这里等一下让它们有机会完成
      try {
        await ref
            .read(modelListProvider.notifier)
            .refresh()
            .timeout(const Duration(seconds: 5));
      } catch (e) {
        appLog.w('[Splash] 模型列表预加载失败/超时 (不阻塞): $e');
      }

      if (!mounted) return;
      // 直达聊天页 (对齐网页手机端); 无工作区时回退主页
      if (entry != null) {
        context.go(
          '${AppRoutes.chat}?workspace=${Uri.encodeComponent(entry.workspaceKey)}',
        );
      } else {
        context.go(AppRoutes.home);
      }
    } catch (e) {
      // 连接失败也进入主页 (主页有重试)
      appLog.w('[Splash] 启动连接失败, 直接进入主页 (主页可重试): $e');
      if (!mounted) return;
      context.go(AppRoutes.home);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: Center(
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Z logo
              Image.asset(
                'assets/images/app_icon.png',
                width: 112,
                height: 112,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 56),
              // 条状加载条 (圆角, 深色背景上克制的白色)
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                child: const SizedBox(
                  width: 128,
                  height: 4,
                  child: LinearProgressIndicator(
                    minHeight: 4,
                    backgroundColor: Color.fromRGBO(255, 255, 255, 0.10),
                    valueColor: AlwaysStoppedAnimation(
                      Color.fromRGBO(255, 255, 255, 0.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _status,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.4),
                  fontSize: AppTextSizes.bodySm,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
