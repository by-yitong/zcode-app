import 'dart:convert';
import 'dart:typed_data';

/// 离线 HTML 报告预览 — 读取完整原文件并构造无网络、无脚本的预览文档。
///
/// 与 iOS 社区版保持同一交互语义:
/// - 走 file/stat + file/readFileRange 分块读取原始字节, 32 MB 上限;
/// - 老桌面端不支持原始字节接口时, 仅在 readTextFile 明确未截断时兜底;
/// - 拿不到完整文件就报错, 绝不把半截文件当网页打开;
/// - 注入 CSP 并禁止 JavaScript / 外部导航, 只允许页内目录锚点跳转。

const int previewMaxBinaryBytes = 32 * 1024 * 1024;
const int previewChunkBytes = 256 * 1024;

const String htmlPreviewOversizeMessage = '文件超过 32 MB，暂不支持远程预览';
const String htmlPreviewIncompleteMessage = '桌面端未返回完整网页，无法渲染';
const String htmlPreviewEmptyMessage = '文件为空';
const String htmlPreviewChangedMessage = '文件在读取时发生变化，请重试';
const String htmlPreviewIncompleteDataMessage = '桌面端未返回完整的文件数据';
const String htmlPreviewMissingSizeMessage = '桌面端未返回文件大小';
const String htmlPreviewCancelledMessage = '预览已取消';

class OfflineHtmlPreviewException implements Exception {
  final String message;

  const OfflineHtmlPreviewException(this.message);

  @override
  String toString() => message;
}

typedef FilePreviewRpc =
    Future<Object?> Function(String method, Map<String, Object?> arguments);

/// 路径是否指向需要网页预览的 HTML 报告 (.html / .htm, 忽略大小写)。
bool isHtmlPreviewPath(String path) {
  final name = path.split(RegExp(r'[/\\]')).last.toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return false;
  final ext = name.substring(dot + 1);
  return ext == 'html' || ext == 'htm';
}

/// 注入离线预览 CSP 的 meta 标签。
///
/// 允许内联样式和 data: 图片/字体/媒体, 禁止脚本、网络请求、表单提交、
/// 插件、框架与 `<base>` 改写; 配合 JavaScriptMode.disabled 双重约束。
const String offlineHtmlCspMeta =
    '<meta http-equiv="Content-Security-Policy" content="'
    "default-src 'none'; "
    'img-src data:; '
    'media-src data:; '
    'font-src data:; '
    "style-src 'unsafe-inline'; "
    "script-src 'none'; "
    "object-src 'none'; "
    "frame-src 'none'; "
    "connect-src 'none'; "
    "form-action 'none'; "
    "base-uri 'none'"
    '">';

/// 把 CSP meta 插到文档最前面 (优先紧跟 `<head>` 开标签)。
String buildOfflineHtmlDocument(String html) {
  final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (head != null) {
    return '${html.substring(0, head.end)}$offlineHtmlCspMeta'
        '${html.substring(head.end)}';
  }
  final htmlTag = RegExp(
    r'<html\b[^>]*>',
    caseSensitive: false,
  ).firstMatch(html);
  if (htmlTag != null) {
    return '${html.substring(0, htmlTag.end)}'
        '<head>$offlineHtmlCspMeta</head>'
        '${html.substring(htmlTag.end)}';
  }
  return '$offlineHtmlCspMeta$html';
}

/// 离线网页只允许初始 about:blank 与同文档锚点跳转。
bool isAllowedOfflineHtmlNavigation(String url) =>
    url == 'about:blank' || url.startsWith('about:blank#');

/// 通过桌面端 file RPC 读取完整 HTML 内容。
///
/// 优先 stat + readFileRange 读取完整字节; 失败时回退旧 readTextFile,
/// 但只有明确未截断且不超过首读上限的内容才可使用。
Future<String> loadOfflineHtmlPreview({
  required String remotePath,
  required FilePreviewRpc call,
  required bool Function() isActive,
}) async {
  void ensureActive() {
    if (!isActive()) {
      throw const OfflineHtmlPreviewException(htmlPreviewCancelledMessage);
    }
  }

  Future<int> readSize() async {
    ensureActive();
    final stat = await call('stat', {'path': remotePath});
    ensureActive();
    if (stat is! Map || stat['size'] is! int || (stat['size'] as int) < 0) {
      throw const OfflineHtmlPreviewException(htmlPreviewMissingSizeMessage);
    }
    return stat['size'] as int;
  }

  Future<String> downloadComplete() async {
    final size = await readSize();
    if (size <= 0) {
      throw const OfflineHtmlPreviewException(htmlPreviewEmptyMessage);
    }
    if (size > previewMaxBinaryBytes) {
      throw const OfflineHtmlPreviewException(htmlPreviewOversizeMessage);
    }
    final bytes = Uint8List(size);
    for (var offset = 0; offset < size;) {
      ensureActive();
      final wanted = (size - offset).clamp(0, previewChunkBytes);
      final chunk = await call('readFileRange', {
        'path': remotePath,
        'offset': offset,
        'length': wanted,
      });
      ensureActive();
      if (chunk is! Uint8List || chunk.isEmpty || chunk.length > wanted) {
        throw const OfflineHtmlPreviewException(
          htmlPreviewIncompleteDataMessage,
        );
      }
      bytes.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    if (await readSize() != size) {
      throw const OfflineHtmlPreviewException(htmlPreviewChangedMessage);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  try {
    return await downloadComplete();
  } on OfflineHtmlPreviewException catch (e) {
    // 明确的文件状态错误不降级: 空文件 / 超限 / 读取中变化都应如实提示。
    if (e.message == htmlPreviewCancelledMessage ||
        e.message == htmlPreviewOversizeMessage ||
        e.message == htmlPreviewEmptyMessage ||
        e.message == htmlPreviewChangedMessage) {
      rethrow;
    }
  } catch (_) {
    // 老桌面端可能不支持 stat/readFileRange, 走下方 readTextFile 兜底。
  }

  // 旧桌面端兜底: readTextFile 首读 256KB, 只有明确完整才可用于渲染。
  try {
    ensureActive();
    final body = await call('readTextFile', {
      'path': remotePath,
      'offset': 0,
      'length': previewChunkBytes,
    });
    ensureActive();
    if (body is Map && body['content'] is String) {
      final content = body['content'] as String;
      if (body['truncated'] == true || content.length > previewChunkBytes) {
        throw const OfflineHtmlPreviewException(htmlPreviewIncompleteMessage);
      }
      if (content.isEmpty) {
        throw const OfflineHtmlPreviewException(htmlPreviewEmptyMessage);
      }
      return content;
    }
    throw const OfflineHtmlPreviewException(htmlPreviewIncompleteMessage);
  } on OfflineHtmlPreviewException catch (e) {
    if (e.message == htmlPreviewCancelledMessage) rethrow;
    if (e.message == htmlPreviewEmptyMessage) rethrow;
    throw const OfflineHtmlPreviewException(htmlPreviewIncompleteMessage);
  } catch (_) {
    throw const OfflineHtmlPreviewException(htmlPreviewIncompleteMessage);
  }
}
