import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:gpt_markdown/gpt_markdown.dart';

import '../../../providers/chat_provider.dart';
import '../../../shared/theme/app_design_tokens.dart';
import '../../../shared/widgets/ai_markdown.dart';
import '../../../shared/widgets/image_viewer.dart';
import '../screens/file_preview_screen.dart';
import 'chat_helpers.dart';
import 'execution_trace.dart';
import 'frozen_markdown.dart';
import 'plan_card.dart';
import 'thought_block.dart' show DataImage;
import 'work_history.dart';

/// 消息气泡 (用户/AI/错误)
class MessageBubble extends StatefulWidget {
  final DisplayMessage message;
  final ThemeData theme;

  /// 是否为最后一条用户消息 (用于撤销功能)
  final bool isLastUserMessage;

  /// AI 是否正在响应中 (用于撤销功能的可用性判断)
  final bool isResponding;

  /// 编辑消息回调 (用户消息)
  final void Function(String)? onEdit;

  /// 撤销最后一轮回调
  final VoidCallback? onRewind;

  /// ★ ExitPlanMode 权限 (传给 PlanCard 内嵌按钮, null=无待确认权限)
  final PendingPermission? planPermission;

  /// ★ 权限响应回调
  final void Function(
    String permissionId,
    String optionId,
    String decision,
    List<PermissionOption>? options,
    String? traceId,
  )?
  onRespondPermission;

  /// ★ 子代理子会话懒加载器 (AgentCard 展开时拉嵌套内容, null=无下钻)
  final Future<List<MessagePart>> Function(String childSessionId)?
  subagentLoader;

  /// ★ 子代理详情弹窗实时刷新器 (chat_screen 注入)
  final Future<({List<MessagePart> parts, String? status})> Function(
    String childSessionId,
  )?
  subagentLiveRefresh;

  /// ★ 附件图片读回器 (V4 ref → bytes; null = 不读回只显示占位)
  final Future<Uint8List?> Function(String attachmentRef)? attachmentLoader;

  /// ★ 工作区路径 (markdown 文件链接 / 变更文件条目 → 预览页拼相对路径)
  final String workspacePath;

  /// ★ 文件变更详情加载器 (turnHeader target → conversationFileChangesV4
  /// 结果; null = 只能靠工具活动刮取, bash 改的文件看不到)
  final Future<Map<String, dynamic>> Function(int rowId, String entityId)?
  fileChangesLoader;

  final bool autoExpandExecution;

  const MessageBubble({
    required this.message,
    required this.theme,
    this.isLastUserMessage = false,
    this.isResponding = false,
    this.autoExpandExecution = false,
    this.onEdit,
    this.onRewind,
    this.planPermission,
    this.onRespondPermission,
    this.subagentLoader,
    this.subagentLiveRefresh,
    this.attachmentLoader,
    required this.workspacePath,
    this.fileChangesLoader,
  });

  @override
  State<MessageBubble> createState() => MessageBubbleState();
}

class MessageBubbleState extends State<MessageBubble> {
  /// 从 markdown content 中提取 data URI 图片, 返回 (图片列表, 去除图片后的文本)
  // 匹配 ![alt](data:image/...;base64,...) — 旧消息内嵌图片路径
  static final RegExp _imgRegex = RegExp(r'!\[[^\]]*\]\((data:image/[^)]+)\)');

  (List<String> images, String text) _extractImages(String content) {
    // 快路径: 流式文本几乎不含 data URI, 免掉两遍全文正则扫描。
    if (!content.contains('data:image')) return (const <String>[], content);
    final images = <String>[];
    String text = content;
    for (final match in _imgRegex.allMatches(content)) {
      images.add(match.group(1)!);
    }
    text = text.replaceAll(_imgRegex, '').trim();
    return (images, text);
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final theme = widget.theme;
    final isUser = message.role == 'user';
    final isError = message.role == 'error';

    if (isError) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.danger.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            const Icon(Icons.error_outline, size: 16, color: AppColors.danger),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message.content,
                style: TextStyle(
                  color: AppColors.danger,
                  fontSize: AppTextSizes.bodySm,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (isUser) {
      // 用户气泡: 强调色填充, 右对齐 + 编辑按钮
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.82,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm + 2,
              ),
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(AppRadius.lg),
                  topRight: Radius.circular(AppRadius.lg),
                  bottomLeft: Radius.circular(AppRadius.lg),
                  bottomRight: Radius.circular(AppRadius.xs),
                ),
              ),
              child: Builder(
                builder: (context) {
                  final (images, text) = _extractImages(message.content);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // V4 附件缩略图网格 (≤3 张一行; 点图进全屏预览)
                      if (message.attachments.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                          child: Wrap(
                            spacing: AppSpacing.xs,
                            runSpacing: AppSpacing.xs,
                            children: [
                              for (final a in message.attachments)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.sm,
                                  ),
                                  child: SizedBox(
                                    width: 88,
                                    height: 88,
                                    child: _AttachmentThumb(
                                      attachment: a,
                                      loader: widget.attachmentLoader,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      // 旧路径: markdown data-URI 图片 (历史消息兼容, 保持不动)
                      // 点图进全屏预览
                      for (final dataUri in images)
                        GestureDetector(
                          onTap: () {
                            final bytes = DataImage.tryDecode(dataUri);
                            if (bytes != null) {
                              showImageViewer(context, MemoryImage(bytes));
                            }
                          },
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth:
                                    MediaQuery.sizeOf(context).width * 0.6,
                                maxHeight: 200,
                              ),
                              child: DataImage(dataUri: dataUri),
                            ),
                          ),
                        ),
                      // 文本 (有图片或有文字时才显示)
                      if (text.isNotEmpty)
                        AiMarkdown(
                          data: text,
                          ink: Colors.white,
                          codeBg: Colors.black26,
                          minimal: true,
                          // 蓝底白字: 链接改白色下划线 (默认品牌蓝在蓝底上不可见),
                          // 并接通点按 (与助手气泡同一处理)。
                          linkStyle: const LinkStyle(
                            color: Colors.white,
                            decoration: TextDecoration.underline,
                            fontWeight: FontWeight.w500,
                          ),
                          onLinkTap: _onMarkdownLink,
                          imageBuilder: _markdownImageBuilder,
                          bodyStyle: const TextStyle(
                            color: Colors.white,
                            fontSize: AppTextSizes.bodyMd,
                            height: 1.5,
                          ),
                          inlineCode: const InlineCodeStyle(
                            fontFamily: kMonoFont,
                            color: Colors.white,
                            backgroundColor: Colors.black26,
                            borderColor: Colors.transparent,
                            fontSizeFactor:
                                AppTextSizes.bodySm / AppTextSizes.bodyMd,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          // 编辑按钮
          if (widget.onEdit != null)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: AppSpacing.xs),
              child: GestureDetector(
                onTap: () => _showEditSheet(context),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.edit_outlined,
                        size: 14,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '编辑',
                        style: TextStyle(
                          fontSize: AppTextSizes.label,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    }

    // AI 消息: 无气泡, 直接铺在页面上 (对齐网页端; 用户消息保留气泡)
    final isDark = theme.brightness == Brightness.dark;
    final aiInk = theme.colorScheme.onSurface;
    final aiCodeBg = isDark
        ? theme.colorScheme.surfaceContainerLowest
        : theme.colorScheme.surfaceContainerHighest;

    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: () => _showMessageMenu(context, message),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.96,
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _buildAssistantContent(message, theme, aiInk, aiCodeBg),
          ),
        ),
      ),
    );
  }

  /// markdown 链接点击 (gpt_markdown 签名: url + title):
  /// http(s) → 外部浏览器; 其他已知 scheme (mailto:/tel:) → 系统;
  /// 其余 (file://、绝对/相对路径) → App 内文件预览页
  Future<void> _onMarkdownLink(String url, String title) async {
    final trimmed = url.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      try {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      } catch (_) {
        // 无可处理的应用时静默忽略
      }
      return;
    }
    if (trimmed.isEmpty) return;
    final scheme = Uri.tryParse(trimmed)?.scheme ?? '';
    if (scheme.isNotEmpty && scheme.toLowerCase() != 'file') {
      try {
        await launchUrl(
          Uri.parse(trimmed),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        // 无可处理的应用时静默忽略
      }
      return;
    }
    if (!mounted) return;
    // 文件类链接: 复用预览页纯函数解析 (file:// 剥离 / :line 剥离 / 相对拼 workspace)
    final target = parseFileLinkTarget(
      trimmed,
      workspace: widget.workspacePath,
    );
    if (target.path.isEmpty) return;
    await context.push(
      filePreviewRouteUrl(
        target.path,
        workspace: widget.workspacePath,
        line: target.line,
      ),
    );
  }

  /// Markdown 图片渲染 (聊天页): http 直显且点图预览; Host 本地/相对路径
  /// 暂无二进制取图通道, 显示文件 tile (点开走文件预览; 文本文件可看,
  /// 二进制图片预览页目前只读文本)。
  Widget _markdownImageBuilder(
    BuildContext context,
    String url,
    double? width,
    double? height,
  ) {
    final trimmed = url.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return GestureDetector(
        onTap: () => showImageViewer(context, NetworkImage(trimmed)),
        child: Image(
          image: NetworkImage(trimmed),
          fit: BoxFit.cover,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return const SizedBox(
              width: 120,
              height: 90,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            );
          },
          errorBuilder: (context, error, stackTrace) => Container(
            width: 120,
            height: 90,
            alignment: Alignment.center,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const Icon(Icons.broken_image_outlined),
          ),
        ),
      );
    }
    if (lower.startsWith('data:image/')) {
      final bytes = DataImage.tryDecode(trimmed);
      if (bytes == null) return const SizedBox.shrink();
      return GestureDetector(
        onTap: () => showImageViewer(context, MemoryImage(bytes)),
        child: Image.memory(bytes, fit: BoxFit.cover),
      );
    }
    // Host 本地/相对路径: 文件 tile (点开走文件预览)
    final name = trimmed.split('/').last.split('?').first.split('#').first;
    return GestureDetector(
      onTap: () => _onMarkdownLink(trimmed, ''),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.image_outlined, size: 18),
            const SizedBox(width: AppSpacing.xs),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                name.isEmpty ? trimmed : name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppTextSizes.bodySm,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Text(
              '点击打开文件预览',
              style: TextStyle(
                fontSize: AppTextSizes.caption,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// AI 气泡的 Markdown 正文块 (统一样式见 AiMarkdown)。
  /// 提取并独立渲染 data URI 图片 (gpt_markdown 对 data: URI 的支持未验证,
  /// 保持既有提取流程)。整段文本一次渲染, 表格横向滚动由包内建视口承担。
  Widget _buildMarkdown(
    String data,
    ThemeData theme,
    Color aiInk,
    Color aiCodeBg,
  ) {
    final (images, cleanText) = _extractImages(data);

    final allChildren = <Widget>[];
    // 前置图片 (点图进全屏预览)
    for (final dataUri in images) {
      allChildren.add(
        GestureDetector(
          onTap: () {
            final bytes = DataImage.tryDecode(dataUri);
            if (bytes != null) {
              showImageViewer(context, MemoryImage(bytes));
            }
          },
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: DataImage(dataUri: dataUri),
              ),
            ),
          ),
        ),
      );
    }
    if (cleanText.trim().isNotEmpty) {
      allChildren.add(
        // 流式期间冻结已稳定段落 (widget 实例复用), 每 tick 只重建尾段 —
        // 否则单 tick 成本随全文长度线性涨, 长回复流式时列表掉帧。
        FrozenTailMarkdown(
          data: cleanText,
          isLive: widget.message.isStreaming,
          ink: aiInk,
          codeBg: aiCodeBg,
          onLinkTap: _onMarkdownLink,
          imageBuilder: _markdownImageBuilder,
        ),
      );
    }

    if (allChildren.length == 1) return allChildren.first;
    if (allChildren.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: allChildren,
    );
  }

  /// 正文与审批始终可见；既有执行记录集中到一个可展开的入口。
  List<Widget> _buildAssistantContent(
    DisplayMessage message,
    ThemeData theme,
    Color aiInk,
    Color aiCodeBg,
  ) {
    final children = <Widget>[];
    final diagnostics = <MessagePart>[];
    final autoExpand = widget.autoExpandExecution && message.isStreaming;

    Widget plan(ToolActivity activity) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: PlanCard(
        activity: activity,
        theme: theme,
        inkColor: aiInk,
        permission: widget.planPermission,
        onRespondPermission: widget.onRespondPermission,
      ),
    );

    if (message.parts.isNotEmpty) {
      final text = StringBuffer();
      void flushText() {
        if (text.isEmpty) return;
        children.add(_buildMarkdown(text.toString(), theme, aiInk, aiCodeBg));
        text.clear();
      }

      for (final part in message.parts) {
        switch (part) {
          case TextPart(text: final chunk):
            text.write(chunk);
          case StepPart():
            flushText();
          case ToolPart(:final activity) when isPlanTool(activity):
            flushText();
            children.add(plan(activity));
          case ToolPart(:final activity) when isTodoTool(activity):
            flushText();
          case ThoughtPart() || ToolPart() || SubagentPart():
            flushText();
            diagnostics.add(part);
        }
      }
      flushText();
    } else {
      // 旧版主机及缓存轮次复用同一个折叠入口。
      if (message.content.isNotEmpty) {
        children.add(_buildMarkdown(message.content, theme, aiInk, aiCodeBg));
      }
      final thought = message.thought;
      if (thought != null && thought.isNotEmpty) {
        diagnostics.add(ThoughtPart(thought));
      }
      for (final activity in message.activities) {
        if (isPlanTool(activity)) {
          children.add(plan(activity));
        } else if (!isTodoTool(activity)) {
          diagnostics.add(ToolPart(activity));
        }
      }
    }

    if (diagnostics.isNotEmpty ||
        message.isStreaming ||
        message.workedMs != null ||
        message.turnStartedAt != null) {
      children.add(
        WorkHistory(
          key: ValueKey('execution-${message.id}'),
          message: message,
          theme: theme,
          defaultOpen: autoExpand,
          contentBuilder: diagnostics.isEmpty
              ? null
              : (_) => ExecutionNodeList(
                  nodes: buildExecutionNodes(diagnostics),
                  expandThinking: autoExpand,
                  theme: theme,
                  inkColor: aiInk,
                  onLoadChildren: widget.subagentLoader,
                  onLiveRefresh: widget.subagentLiveRefresh,
                ),
        ),
      );
    }

    // 文件改动摘要独立于执行详情。
    final hasFileData =
        message.fileChanges != null && message.fileChanges!.files > 0;
    if ((hasFileData || message.activities.any(isFileActivity)) &&
        !message.isStreaming) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: ChangedFilesSummary(
            activities: message.activities,
            theme: theme,
            inkColor: aiInk,
            fileChanges: message.fileChanges,
            workspacePath: widget.workspacePath,
            target: message.fileChangesTarget,
            loader: widget.fileChangesLoader,
          ),
        ),
      );
    }

    return children;
  }

  /// 编辑消息 — 底部弹出编辑框 (实色背景)
  void _showEditSheet(BuildContext context) {
    final theme = Theme.of(context);
    final controller = TextEditingController(text: widget.message.content);
    showModalBottomSheet(
      context: context,
      constraints: BoxConstraints(
        maxWidth: 640,
        minHeight: MediaQuery.of(context).size.height * AppSheet.minHeightFactor,
      ),
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 标题栏
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  Text(
                    '编辑消息',
                    style: TextStyle(
                      fontSize: AppTextSizes.titleSm,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
            // 编辑框
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: TextField(
                controller: controller,
                maxLines: 5,
                minLines: 1,
                autofocus: true,
                style: TextStyle(
                  fontSize: AppTextSizes.bodyMd,
                  color: theme.colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: theme.colorScheme.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(color: AppColors.accent, width: 1.5),
                  ),
                  contentPadding: const EdgeInsets.all(AppSpacing.md),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            // 发送按钮
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    final text = controller.text.trim();
                    Navigator.pop(ctx);
                    if (text.isNotEmpty) {
                      widget.onEdit?.call(text);
                    }
                  },
                  icon: const Icon(Icons.send, size: 18),
                  label: const Text('发送'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.sm + 2,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// AI 消息长按菜单 (复制/分享/撤销)
  void _showMessageMenu(BuildContext context, DisplayMessage message) {
    final theme = Theme.of(context);
    showModalBottomSheet(
      context: context,
      constraints: BoxConstraints(
        maxWidth: 640,
        minHeight: MediaQuery.of(context).size.height * AppSheet.minHeightFactor,
      ),
      showDragHandle: true,
      backgroundColor: Color.alphaBlend(
        theme.colorScheme.surfaceContainerHigh,
        theme.colorScheme.surfaceContainerLowest,
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 预览 (截断的消息内容)
            if (message.content.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.5,
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  message.content.length > 120
                      ? '${message.content.substring(0, 120)}...'
                      : message.content,
                  style: TextStyle(
                    fontSize: AppTextSizes.label,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 3,
                ),
              ),
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('复制全文'),
              onTap: () async {
                Navigator.pop(ctx);
                await Clipboard.setData(ClipboardData(text: message.content));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('已复制'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('分享'),
              onTap: () {
                Navigator.pop(ctx);
                Share.share(message.content);
              },
            ),
            // 撤销最后一轮 (仅最后一条用户消息 + 非响应中)
            if (widget.isLastUserMessage &&
                !widget.isResponding &&
                widget.onRewind != null)
              ListTile(
                leading: const Icon(Icons.undo, color: AppColors.warning),
                title: const Text('撤销最后一轮'),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.onRewind!.call();
                },
              ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }
}

/// 附件缩略图 (用户消息): localBytes 优先 (发送中乐观回显, 零开销),
/// 否则按 ref 经 attachmentLoader 读回 (读回结果缓存在 provider 侧,
/// 32MB 上限; 加载中显示占位)。
class _AttachmentThumb extends StatefulWidget {
  final UserAttachment attachment;
  final Future<Uint8List?> Function(String attachmentRef)? loader;

  const _AttachmentThumb({required this.attachment, this.loader});

  @override
  State<_AttachmentThumb> createState() => _AttachmentThumbState();
}

class _AttachmentThumbState extends State<_AttachmentThumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = widget.attachment.localBytes;
    if (_bytes == null) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _AttachmentThumb old) {
    super.didUpdateWidget(old);
    // 乐观消息 → row 落地: localBytes 在则继续用, 避免 ref 读回前的空窗
    if (widget.attachment.localBytes != null &&
        widget.attachment.localBytes != _bytes) {
      _bytes = widget.attachment.localBytes;
    }
  }

  Future<void> _load() async {
    final ref = widget.attachment.ref;
    if (ref.isEmpty || widget.loader == null) return;
    final bytes = await widget.loader!(ref);
    if (mounted && bytes != null) setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return GestureDetector(
        onTap: () => showImageViewer(context, MemoryImage(bytes)),
        child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
      );
    }
    // 加载中/读回失败占位 (纯图片消息时撑起 88px 方块)
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      alignment: Alignment.center,
      child: const Icon(Icons.image_outlined, size: 20, color: Colors.white70),
    );
  }
}
