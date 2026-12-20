import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gpt_markdown/plusparse/plusparse.dart';
import 'package:share_plus/share_plus.dart';

import '../theme/app_design_tokens.dart';

/// Use the same Markdown AST as the chat renderer. Fenced code is not a table.
List<List<List<String>>> chatMarkdownTables(String source) {
  if (!source.contains('|')) return const [];
  final tables = <List<List<String>>>[];
  String plain(List<MdNode> nodes) => nodes
      .map(
        (node) => switch (node) {
          MdText(:final text) || MdInlineCode(:final text) => text,
          MdInlineLatex(:final tex) => tex,
          MdImage(:final alt) => alt,
          MdBold(:final children) ||
          MdItalic(:final children) ||
          MdStrike(:final children) ||
          MdUnderline(:final children) ||
          MdLink(:final children) => plain(children),
          MdLineBreak() => '\n',
          _ => '',
        },
      )
      .join();
  void visit(List<MdNode> nodes) {
    for (final node in nodes) {
      if (node case MdTable(:final header, :final rows)) {
        final width = header.cells.length;
        if (width == 0) continue;
        tables.add([
          for (final row in [header, ...rows])
            List.generate(
              width,
              (i) => i < row.cells.length ? plain(row.cells[i].content) : '',
            ),
        ]);
      } else if (node case MdBlockQuote(:final children)) {
        visit(children);
      } else if (node
          case MdOrderedList(:final items) || MdUnorderedList(:final items)) {
        for (final item in items) {
          visit(item.children);
        }
      }
    }
  }

  visit(Plusparse.parse(source).children);
  return tables;
}

/// Quote every field and neutralize spreadsheet formula prefixes in all cells.
String chatTableCsv(List<List<String>> rows) {
  final formula = RegExp(
    r'^[\x00-\x20\u00a0\u200b\u200e\u200f\u202a-\u202e\u2060-\u206f\ufeff]*[=+@\-＝＋＠－]|^[\t\r\n]',
  );
  return '\uFEFF${rows.map((row) => row.map((cell) {
    final value = formula.hasMatch(cell) ? "'$cell" : cell;
    return '"${value.replaceAll('"', '""')}"';
  }).join(',')).join('\r\n')}\r\n';
}

/// Keeps UTF-8 CSV generation and share-sheet payload independently testable.
ShareParams chatTableShareParams(List<List<String>> rows, Rect? origin) =>
    ShareParams(
      files: [
        XFile.fromData(
          Uint8List.fromList(utf8.encode(chatTableCsv(rows))),
          mimeType: 'text/csv',
        ),
      ],
      fileNameOverrides: const ['zcode-table.csv'],
      sharePositionOrigin: origin,
    );

class ChatTablePreview extends StatelessWidget {
  const ChatTablePreview({super.key, required this.rows, this.shareCsv});
  final List<List<String>> rows;
  final Future<ShareResult> Function(ShareParams)? shareCsv;

  Future<void> _share(BuildContext context) async {
    final box = context.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    try {
      await (shareCsv ?? SharePlus.instance.share)(
        chatTableShareParams(rows, origin),
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('暂时无法分享 CSV')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const columnWidth = 160.0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('表格预览'),
        actions: [
          IconButton(
            tooltip: '复制表格',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(
                  text: rows.map((row) => row.join('\t')).join('\n'),
                ),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('已复制表格')));
              }
            },
          ),
          Builder(
            builder: (buttonContext) => IconButton(
              tooltip: '分享 CSV',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => _share(buttonContext),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = (rows.first.length * columnWidth)
                .clamp(constraints.maxWidth, double.infinity)
                .toDouble();
            return SingleChildScrollView(
              primary: false,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width,
                child: ListView.builder(
                  primary: false,
                  itemCount: rows.length,
                  itemBuilder: (context, index) => ColoredBox(
                    color: index == 0
                        ? theme.colorScheme.surfaceContainerHighest
                        : index.isOdd
                        ? theme.colorScheme.surface
                        : theme.colorScheme.surfaceContainerLow,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final value in rows[index])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              child: Text(
                                value,
                                style: index == 0
                                    ? const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
