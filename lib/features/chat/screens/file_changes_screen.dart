import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/relay/relay_events.dart';
import '../../../shared/theme/app_design_tokens.dart';
import 'file_preview_screen.dart';

/// 文件变更子页面: 点聊天里的「N 个文件已更改」卡片进来,
/// 整页看本轮变更清单 + diff (不再在消息里展开挤占正文)。
class FileChangesScreen extends StatefulWidget {
  /// 工具活动刮取的文件路径 (权威清单拉不到时的兜底)
  final List<String> scrapedFiles;

  /// turnHeader.fileChanges 权威统计 (additions/deletions/files)
  final V4TurnFileChanges? fileChanges;

  /// 工作区路径 (打开文件预览时拼相对路径)
  final String workspacePath;

  /// 本轮 turnHeader 定位 (conversationFileChangesV4 的 target)
  final ({int rowId, String entityId})? target;

  /// 文件变更详情加载器 (拉清单+diff; null 回退刮取清单)
  final Future<Map<String, dynamic>> Function(int rowId, String entityId)?
  loader;

  const FileChangesScreen({
    super.key,
    required this.scrapedFiles,
    this.fileChanges,
    required this.workspacePath,
    this.target,
    this.loader,
  });

  @override
  State<FileChangesScreen> createState() => _FileChangesScreenState();
}

class _FileChangesScreenState extends State<FileChangesScreen> {
  bool _loading = false;
  String? _error;

  /// conversationFileChangesV4 拉到的权威清单 (null = 还没拉/拉不到)
  List<V4FileChangeItem>? _items;

  /// 已收起 diff 的文件路径 (子页面默认全展开, 点文件头收起)
  final Set<String> _collapsed = {};

  bool get _canFetch => widget.target != null && widget.loader != null;

  @override
  void initState() {
    super.initState();
    if (_canFetch) _fetch();
  }

  Future<void> _fetch() async {
    if (!_canFetch || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.loader!(
        widget.target!.rowId,
        widget.target!.entityId,
      );
      if (!mounted) return;
      setState(() {
        _items = V4FileChangeItem.listFromResult(result);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fc = widget.fileChanges;
    final items = _items;
    final fileCount = items != null && items.isNotEmpty
        ? items.length
        : (fc != null && fc.files > 0 ? fc.files : widget.scrapedFiles.length);
    final totalAdded = items != null && items.isNotEmpty
        ? items.fold(0, (n, i) => n + i.additions)
        : (fc?.additions ?? 0);
    final totalRemoved = items != null && items.isNotEmpty
        ? items.fold(0, (n, i) => n + i.deletions)
        : (fc?.deletions ?? 0);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('文件变更'),
            const SizedBox(width: 10),
            Text(
              '$fileCount 个文件',
              style: TextStyle(
                fontSize: AppTextSizes.label,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (totalAdded > 0) ...[
              const SizedBox(width: 8),
              Text(
                '+$totalAdded',
                style: const TextStyle(
                  fontSize: AppTextSizes.label,
                  color: AppColors.success,
                ),
              ),
            ],
            if (totalRemoved > 0) ...[
              const SizedBox(width: 4),
              Text(
                '-$totalRemoved',
                style: const TextStyle(
                  fontSize: AppTextSizes.label,
                  color: AppColors.danger,
                ),
              ),
            ],
          ],
        ),
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(height: 12),
            Text('正在获取文件变更…', style: TextStyle(fontSize: AppTextSizes.label)),
          ],
        ),
      );
    }
    final items = _items;
    if (items != null && items.isNotEmpty) {
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.xl,
        ),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
        itemBuilder: (context, i) => _buildItemCard(context, items[i]),
      );
    }
    if (widget.scrapedFiles.isNotEmpty) {
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.xl,
        ),
        itemCount: widget.scrapedFiles.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, i) =>
            _buildScrapedRow(context, widget.scrapedFiles[i]),
      );
    }
    // 拉不到也没有可刮的: 明说 + 可重试, 不空白
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.difference_outlined,
            size: 36,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            _error != null ? '获取文件变更失败' : '没有可展示的文件变更详情',
            style: TextStyle(
              fontSize: AppTextSizes.bodyMd,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (_canFetch) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: _fetch, child: const Text('重试')),
          ],
        ],
      ),
    );
  }

  /// 单个文件卡片: 文件头 (点收起/展开 diff) + diff 全展开
  Widget _buildItemCard(BuildContext context, V4FileChangeItem item) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final collapsed = _collapsed.contains(item.path);
    final cardBg = isDark
        ? theme.colorScheme.surfaceContainerHighest
        : theme.colorScheme.surfaceContainerHigh;
    final slash = item.path.lastIndexOf('/');
    final name = slash >= 0 ? item.path.substring(slash + 1) : item.path;
    final dir = slash > 0 ? item.path.substring(0, slash) : '';

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(
              () => collapsed
                  ? _collapsed.remove(item.path)
                  : _collapsed.add(item.path),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm + 2,
                AppSpacing.xs,
                AppSpacing.sm + 2,
              ),
              child: Row(
                children: [
                  Icon(
                    _fileIcon(item.path),
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: AppTextSizes.bodyMd,
                            fontFamily: kMonoFont,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (dir.isNotEmpty)
                          Text(
                            dir,
                            style: TextStyle(
                              fontSize: AppTextSizes.caption,
                              fontFamily: kMonoFont,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  if (item.additions > 0)
                    Text(
                      '+${item.additions}',
                      style: const TextStyle(
                        fontSize: AppTextSizes.label,
                        color: AppColors.success,
                      ),
                    ),
                  if (item.deletions > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '-${item.deletions}',
                      style: const TextStyle(
                        fontSize: AppTextSizes.label,
                        color: AppColors.danger,
                      ),
                    ),
                  ],
                  AnimatedRotation(
                    turns: collapsed ? 0 : 0.25,
                    duration: const Duration(milliseconds: 150),
                    child: Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.open_in_new, size: 16),
                    tooltip: '打开文件',
                    onPressed: () => _openFile(context, item.path),
                    style: IconButton.styleFrom(
                      foregroundColor: theme.colorScheme.onSurfaceVariant,
                      minimumSize: const Size(32, 32),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!collapsed) _buildDiff(context, item),
        ],
      ),
    );
  }

  /// diff 视图: hunk 头 + 逐行 +/- 着色, 横向滚动看长行
  Widget _buildDiff(BuildContext context, V4FileChangeItem item) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    if (item.patches.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: Text(
          item.path,
          style: TextStyle(
            fontSize: AppTextSizes.caption,
            fontFamily: kMonoFont,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    const maxLines = 1000;
    var shown = 0;
    final rows = <Widget>[];
    for (final hunk in item.patches) {
      rows.add(
        _diffLine(
          '@@ -${hunk.oldStart},${hunk.oldLines} '
          '+${hunk.newStart},${hunk.newLines} @@',
          theme.colorScheme.onSurfaceVariant,
          theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        ),
      );
      for (final line in hunk.lines) {
        if (shown >= maxLines) break;
        shown++;
        final (color, bg) = switch (line.isEmpty ? ' ' : line[0]) {
          '+' => (
            AppColors.success,
            AppColors.success.withValues(alpha: isDark ? 0.16 : 0.10),
          ),
          '-' => (
            AppColors.danger,
            AppColors.danger.withValues(alpha: isDark ? 0.16 : 0.10),
          ),
          _ => (theme.colorScheme.onSurface, Colors.transparent),
        };
        rows.add(_diffLine(line.isEmpty ? ' ' : line, color, bg));
      }
      if (shown >= maxLines) break;
    }
    final totalLines = item.patches.fold(0, (n, h) => n + h.lines.length);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        0,
        AppSpacing.sm,
        AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerLowest
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: IntrinsicWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              ),
            ),
          ),
          if (totalLines > shown)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Text(
                '… 还有 ${totalLines - shown} 行未展示, 打开文件看全文',
                style: TextStyle(
                  fontSize: AppTextSizes.caption,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _diffLine(String text, Color color, Color bg) {
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
      child: Text(
        text,
        style: TextStyle(
          fontSize: AppTextSizes.label,
          fontFamily: kMonoFont,
          color: color,
        ),
        softWrap: false,
      ),
    );
  }

  /// 刮取兜底行 (无权威清单时): 点行打开文件预览
  Widget _buildScrapedRow(BuildContext context, String path) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark
        ? theme.colorScheme.surfaceContainerHighest
        : theme.colorScheme.surfaceContainerHigh;
    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openFile(context, path),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 2,
          ),
          child: Row(
            children: [
              Icon(
                _fileIcon(path),
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      path.split('/').last,
                      style: const TextStyle(
                        fontSize: AppTextSizes.bodyMd,
                        fontFamily: kMonoFont,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      path,
                      style: TextStyle(
                        fontSize: AppTextSizes.caption,
                        fontFamily: kMonoFont,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.open_in_new,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 文件条目点击 → App 内文件预览页 (相对路径按 workspace 拼接)
  void _openFile(BuildContext context, String path) {
    final target = parseFileLinkTarget(path, workspace: widget.workspacePath);
    if (target.path.isEmpty) return;
    context.push(
      filePreviewRouteUrl(
        target.path,
        workspace: widget.workspacePath,
        line: target.line,
      ),
    );
  }

  IconData _fileIcon(String path) {
    final ext = path.split('.').last.toLowerCase();
    return switch (ext) {
      'dart' => Icons.flutter_dash,
      'py' => Icons.code,
      'js' || 'ts' || 'jsx' || 'tsx' => Icons.javascript,
      'json' || 'yaml' || 'yml' || 'toml' || 'xml' => Icons.settings,
      'md' => Icons.description,
      'png' ||
      'jpg' ||
      'jpeg' ||
      'gif' ||
      'svg' ||
      'webp' => Icons.image_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }
}
