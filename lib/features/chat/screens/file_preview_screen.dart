import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../providers/app_providers.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/theme/app_router.dart';
import '../../../shared/widgets/code_highlight.dart';
import '../../files/services/offline_html_preview.dart';

// ================================================================
// 路径解析纯函数 (供单测 / message_bubble / plan_card 复用)
// ================================================================

/// 文件链接解析结果 (路径 + 可选 1-based 初始行号)
class FileLinkTarget {
  final String path;

  /// 尾缀 `:42` 解析出的初始行号 (1-based), 无则 null
  final int? line;

  const FileLinkTarget({required this.path, this.line});
}

/// 行号后缀 `:42` (纯数字才算行号, 避免误伤普通冒号路径)
final RegExp _lineSuffixRe = RegExp(r':(\d+)$');

/// Windows 绝对路径: 盘符 `C:\...` / `C:/...` 或 UNC `\\host\share`
final RegExp _winAbsRe = RegExp(r'^[A-Za-z]:[\\/]|^\\\\');

/// 是否绝对路径 (POSIX `/` 开头或 Windows 盘符/UNC)。
/// 之前只认 `/`, Windows 桌面端的 `C:\...` 被当相对路径拼上
/// workspace, 且调用方与预览页各拼一次 → 路径三层嵌套打不开
/// (真机截图实证)。
bool _isAbsolutePath(String p) => p.startsWith('/') || _winAbsRe.hasMatch(p);

/// 解析 markdown 链接 / 变更文件条目 → (绝对或相对)路径 + 可选行号。
///
/// - `file://` URI → 去掉 scheme 得本地路径 (含 file:///C:/... 盘符形态)
/// - 绝对路径 (POSIX/Windows) → 原样; 尾缀 `:42` 解析为初始行号并剥离
/// - 相对路径 → 与 [workspace] 拼接 (剥离开头 `./`); 已带 workspace
///   前缀时不重复拼 (幂等, 调用方与预览页都会解析一次)
FileLinkTarget parseFileLinkTarget(String raw, {String? workspace}) {
  var p = raw.trim();

  // file:// URI → 去掉 scheme 得本地路径
  if (p.startsWith('file://')) {
    p = p.substring('file://'.length);
    // file:///C:/... → /C:/... → C:/...
    if (p.length >= 3 && p[0] == '/' && _winAbsRe.hasMatch(p.substring(1))) {
      p = p.substring(1);
    }
  }

  // 尾缀 :42 → 行号 (绝对路径才处理; 盘符冒号在开头, 不会被尾缀正则误伤)
  int? line;
  if (_isAbsolutePath(p)) {
    final m = _lineSuffixRe.firstMatch(p);
    if (m != null) {
      line = int.tryParse(m.group(1)!);
      p = p.substring(0, m.start);
    }
  }

  // 相对路径 → 与 workspace 拼接
  final ws = (workspace ?? '').trim();
  if (!_isAbsolutePath(p) && ws.isNotEmpty) {
    var rel = p;
    while (rel.startsWith('./') || rel.startsWith('.\\')) {
      rel = rel.substring(2);
    }
    // 幂等: 已经拼过 workspace 前缀 (分隔符两种写法都认) 不再拼
    final normP = p.replaceAll('\\', '/');
    final normWs = ws.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    if (normP != normWs && !normP.startsWith('$normWs/')) {
      final sep = ws.contains('\\') && !ws.contains('/') ? '\\' : '/';
      final relNorm = sep == '\\' ? rel.replaceAll('/', '\\') : rel;
      p = ws.endsWith(sep) ? '$ws$relNorm' : '$ws$sep$relNorm';
    }
  }

  return FileLinkTarget(path: p, line: line);
}

/// 构造文件预览页路由 URL (query 已 encode; [path] 传解析后的目标路径)
String filePreviewRouteUrl(String path, {String? workspace, int? line}) {
  final q = <String>[
    'path=${Uri.encodeComponent(path)}',
    if (workspace != null && workspace.isNotEmpty)
      'workspace=${Uri.encodeComponent(workspace)}',
    if (line != null) 'line=$line',
  ].join('&');
  return '${AppRoutes.filePreview}?$q';
}

// ================================================================
// 文件预览页
// ================================================================

/// 文件预览页 — 通过 relay 会话 RPC (file/readTextFile) 读远端文件内容。
///
/// go_router query 参数: `path`(原始路径, 可绝对可相对)、
/// `workspace`(可选, workspacePath)、`line`(可选, 1-based 初始行)。
class FilePreviewScreen extends ConsumerStatefulWidget {
  /// 原始路径 (可绝对可相对, 可带 `:42` 行号尾缀)
  final String path;

  /// workspacePath — 相对路径拼接用
  final String? workspace;

  /// 1-based 初始行号
  final int? line;

  const FilePreviewScreen({
    super.key,
    required this.path,
    this.workspace,
    this.line,
  });

  @override
  ConsumerState<FilePreviewScreen> createState() => _FilePreviewScreenState();
}

class _FilePreviewScreenState extends ConsumerState<FilePreviewScreen> {
  /// 超过 256KB 只显示前 256KB
  static const int _maxBytes = 256 * 1024;

  /// 超过此长度不做语法高亮 (highlight 分词 + 巨量 TextSpan 会卡帧),
  /// 回退纯等宽文本; readTextFile 首读上限即 [_maxBytes]。
  static const int _highlightMaxBytes = 96 * 1024;

  late bool _showSource;
  Future<String>? _sourceFuture;
  Future<String>? _htmlFuture;
  final ScrollController _scroll = ScrollController();

  /// 服务端截断标志 (readTextFile 响应 truncated:true = 文件超 [_maxBytes],
  /// 网页 bundle vIn 同语义; 内容端续读走 file/readFileRange, App 暂只提示)。
  bool _truncatedByServer = false;

  /// 解析后的目标路径
  FileLinkTarget get _target =>
      parseFileLinkTarget(widget.path, workspace: widget.workspace);

  bool get _isHtml => isHtmlPreviewPath(_target.path);

  int? get _initialLine => widget.line ?? _target.line;

  @override
  void initState() {
    super.initState();
    // HTML 默认看渲染页; 带行号的文件链接保留源码定位。
    _showSource = !_isHtml || _initialLine != null;
    if (_showSource) {
      _sourceFuture = _load();
    } else {
      _htmlFuture = _loadHtml();
    }
  }

  /// 经 relay RPC 读远端文件源码 (契约: channel 'file' / readTextFile, 首读
  /// 256KB 分页 — 对齐网页 wire {path, offset:0, length:256*1024})
  Future<String> _load() async {
    _truncatedByServer = false;
    final client = ref.read(relayClientProvider);
    if (client == null) {
      throw Exception('未连接桌面端，无法读取文件');
    }
    final resp = await client.rpcCall('file', 'readTextFile', [
      {'path': _target.path, 'offset': 0, 'length': _maxBytes},
    ]);
    if (!resp.isOk) {
      throw Exception(resp.errorMessage ?? '未知错误');
    }
    final body = resp.body;
    if (body is Map && body['content'] is String) {
      if (body['truncated'] == true) _truncatedByServer = true;
      _content = body['content'] as String;
      return _content!;
    }
    throw Exception('响应格式异常');
  }

  /// 读完整网页 (离线渲染, 不接受截断内容)
  Future<String> _loadHtml() async {
    final client = ref.read(relayClientProvider);
    if (client == null) {
      throw const OfflineHtmlPreviewException('未连接桌面端，无法读取文件');
    }
    bool current() =>
        mounted && identical(ref.read(relayClientProvider), client);
    Future<Object?> call(String method, Map<String, Object?> arguments) async {
      if (!current()) {
        throw const OfflineHtmlPreviewException(htmlPreviewCancelledMessage);
      }
      final resp = await client.rpcCall('file', method, [arguments]);
      if (!current()) {
        throw const OfflineHtmlPreviewException(htmlPreviewCancelledMessage);
      }
      if (!resp.isOk) {
        throw OfflineHtmlPreviewException(
          resp.errorMessage ?? '桌面端暂不能读取此文件的原始字节',
        );
      }
      return resp.body;
    }

    return loadOfflineHtmlPreview(
      remotePath: _target.path,
      call: call,
      isActive: current,
    );
  }

  void _togglePreviewSource() {
    setState(() {
      _showSource = !_showSource;
      if (_showSource) {
        _sourceFuture ??= _load();
      } else {
        _htmlFuture ??= _loadHtml();
      }
    });
  }

  void _retry() {
    setState(() {
      if (_showSource) {
        _sourceFuture = _load();
      } else {
        _htmlFuture = _loadHtml();
      }
    });
  }

  /// 按初始行号跳转: 高亮视图无固定行高, 用比例估算 (line/总行数)
  void _jumpToLine() {
    final line = _initialLine;
    if (line == null || line <= 1 || !_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final total = (_content?.split('\n').length ?? 0);
    if (total <= 0 || max <= 0) return;
    final offset = (line - 1) / total * max;
    _scroll.jumpTo(offset.clamp(0.0, max));
  }

  String? _content;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _target.path.isEmpty
        ? '(未指定路径)'
        : _target.path.split(RegExp(r'[/\\]')).last;
    final showSource = _showSource || !_isHtml;

    return Scaffold(
      appBar: AppBar(
        // 长按标题查看完整路径
        title: GestureDetector(
          onLongPress: () => _showFullPath(context),
          child: Text(name),
        ),
        actions: [
          if (_isHtml)
            IconButton(
              tooltip: _showSource ? '预览网页' : '查看源码',
              iconSize: 18,
              onPressed: _togglePreviewSource,
              icon: Icon(
                _showSource ? Icons.language_rounded : Icons.code_rounded,
              ),
            ),
        ],
      ),
      body: !showSource
          ? FutureBuilder<String>(
              future: _htmlFuture,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return _errorView(
                    theme,
                    _errorText(snap.error),
                    title: '无法预览网页',
                  );
                }
                final html = snap.data ?? '';
                if (html.isEmpty) {
                  return Center(
                    child: Text(
                      '(空文件)',
                      style: TextStyle(
                        fontSize: AppTextSizes.bodySm,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                return OfflineHtmlPreview(html: html);
              },
            )
          : FutureBuilder<String>(
              future: _sourceFuture,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return _errorView(theme, _errorText(snap.error));
                }
                final content = snap.data ?? '';
                if (content.isEmpty) {
                  return Center(
                    child: Text(
                      '(空文件)',
                      style: TextStyle(
                        fontSize: AppTextSizes.bodySm,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                return _contentView(theme, content);
              },
            ),
    );
  }

  String _errorText(Object? error) {
    if (error is OfflineHtmlPreviewException) return error.message;
    final text = '${error ?? ''}';
    return text.startsWith('Exception: ')
        ? text.substring('Exception: '.length)
        : text;
  }

  /// 正文: 语法高亮 (扩展名映射语言) + 横向滚动; 超长回退纯文本。
  Widget _contentView(ThemeData theme, String content) {
    var text = content;
    var truncated = _truncatedByServer;
    if (text.length > _maxBytes) {
      text = text.substring(0, _maxBytes);
      truncated = true;
    }
    // 内容落地后跳初始行 (每帧调度幂等, 无副作用)
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToLine());

    final isDark = theme.brightness == Brightness.dark;
    final lang = text.length <= _highlightMaxBytes
        ? codeLangOf(_target.path)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (truncated)
          Container(
            width: double.infinity,
            color: AppColors.warningContainer,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: const Text(
              '文件过大，仅显示前 256KB',
              style: TextStyle(
                fontSize: AppTextSizes.caption,
                color: AppColors.warning,
              ),
            ),
          ),
        Expanded(
          child: lang != null
              ? SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  // 内层横向: 长行不折行, 对齐聊天气泡代码块交互
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: CodeHighlightView(
                      code: text,
                      language: lang,
                      isDark: isDark,
                    ),
                  ),
                )
              : SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: SelectableText(
                    text,
                    style: AppText.mono(context, size: AppTextSizes.mono),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _errorView(
    ThemeData theme,
    String message, {
    String title = '无法读取文件',
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40, color: AppColors.danger),
            const SizedBox(height: AppSpacing.md),
            Text(
              title,
              style: TextStyle(
                fontSize: AppTextSizes.titleSm,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTextSizes.bodySm,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _target.path,
              textAlign: TextAlign.center,
              style: AppText.mono(
                context,
                size: AppTextSizes.monoXs,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  /// 长按标题 → 完整路径弹窗
  void _showFullPath(BuildContext context) {
    final path = _target.path;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('完整路径'),
        content: SelectableText(
          path.isEmpty ? '(未指定)' : path,
          style: AppText.mono(ctx, size: AppTextSizes.monoSm),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

/// 离线 HTML 预览: 禁用 JavaScript、注入 CSP, 只放行 about:blank 及页内锚点。
class OfflineHtmlPreview extends StatefulWidget {
  final String html;

  const OfflineHtmlPreview({super.key, required this.html});

  @override
  State<OfflineHtmlPreview> createState() => _OfflineHtmlPreviewState();
}

class _OfflineHtmlPreviewState extends State<OfflineHtmlPreview> {
  WebViewController? _controller;
  bool _unsupported = false;

  @override
  void initState() {
    super.initState();
    if (WebViewPlatform.instance == null) {
      _unsupported = true;
      return;
    }
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (!request.isMainFrame ||
                !isAllowedOfflineHtmlNavigation(request.url)) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      );
    _controller = controller;
    unawaited(
      controller.loadHtmlString(
        buildOfflineHtmlDocument(widget.html),
        baseUrl: 'about:blank',
      ),
    );
  }

  @override
  void didUpdateWidget(covariant OfflineHtmlPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controller = _controller;
    if (controller != null && oldWidget.html != widget.html) {
      unawaited(
        controller.loadHtmlString(
          buildOfflineHtmlDocument(widget.html),
          baseUrl: 'about:blank',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_unsupported) {
      return Center(
        child: Text(
          '当前环境不支持网页预览',
          style: TextStyle(
            fontSize: AppTextSizes.bodySm,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return WebViewWidget(controller: controller);
  }
}

/// 扩展名/文件名 → highlight 语言 id; 未知返回 null (回退纯文本,
/// CodeHighlightView 内部亦会二次校验注册表)。
String? codeLangOf(String path) {
  final name = path.split('/').last.toLowerCase();
  const byName = {
    'dockerfile': 'dockerfile',
    'makefile': 'makefile',
    '.gitignore': 'bash',
    '.zshrc': 'bash',
    '.bashrc': 'bash',
    'pubspec.yaml': 'yaml',
    'analysis_options.yaml': 'yaml',
  };
  if (byName.containsKey(name)) return byName[name];
  final ext = name.contains('.') ? name.split('.').last : '';
  const byExt = {
    'dart': 'dart',
    'py': 'python',
    'js': 'javascript',
    'mjs': 'javascript',
    'cjs': 'javascript',
    'jsx': 'javascript',
    'ts': 'typescript',
    'tsx': 'typescript',
    'java': 'java',
    'kt': 'kotlin',
    'kts': 'kotlin',
    'go': 'go',
    'rs': 'rust',
    'c': 'c',
    'h': 'c',
    'cpp': 'cpp',
    'cc': 'cpp',
    'cxx': 'cpp',
    'hpp': 'cpp',
    'cs': 'csharp',
    'swift': 'swift',
    'rb': 'ruby',
    'php': 'php',
    'json': 'json',
    'yaml': 'yaml',
    'yml': 'yaml',
    'toml': 'ini',
    'ini': 'ini',
    'cfg': 'ini',
    'conf': 'ini',
    'xml': 'xml',
    'html': 'xml',
    'htm': 'xml',
    'vue': 'xml',
    'svg': 'xml',
    'css': 'css',
    'scss': 'scss',
    'md': 'markdown',
    'sql': 'sql',
    'sh': 'bash',
    'bash': 'bash',
    'zsh': 'bash',
    'gradle': 'groovy',
    'lua': 'lua',
    'pl': 'perl',
    'proto': 'protobuf',
    'cmake': 'cmake',
    'diff': 'diff',
    'patch': 'diff',
    'log': 'plaintext',
    'txt': 'plaintext',
  };
  return byExt[ext];
}
