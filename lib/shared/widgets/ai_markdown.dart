/// AI Markdown 统一渲染入口 (gpt_markdown)。
///
/// 取代 vendored 旧 markdown 包 (chatMarkdownStyleSheet + 手动表格拆段):
/// gpt_markdown 的默认表格自带横向滚动容器, 整段文本一次渲染即可。
/// 样式约定 (2026-12-11 按 Muse App 观感重排, 用户反馈旧版丑):
/// - 正文 15px/1.55 (旧 14/1.6 又小又散);
/// - 标题降阶 17/16/15, 半粗, 上留白大于下留白;
/// - 引用块中性灰竖线 + 极淡底色 (旧电光蓝竖线太跳);
/// - 链接品牌蓝 w500 无下划线;
/// - 行内代码 codeBg 底 + kMonoFont, 内边距收紧;
/// - 列表缩进 20 (旧 24 太深), 圆点小而淡;
/// - 表格去网格边框: 表头填充底 + 隔行极淡条纹 (用户不喜边框)。
///
/// [AiMarkdown.minimal] 模式 (用户气泡/计划卡/审批卡): 只接管正文/标题基准/
/// 行内代码, 其余块级样式交给包默认 — 不复制第二套样式表。
library;

import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../features/chat/widgets/code_block.dart';
import '../theme/app_design_tokens.dart';

class AiMarkdown extends StatefulWidget {
  const AiMarkdown({
    super.key,
    required this.data,
    required this.ink,
    required this.codeBg,
    this.bodyStyle,
    this.headingBase,
    this.inlineCode,
    this.minimal = false,
    this.isStreaming = false,
    this.onLinkTap,
    this.linkStyle,
    this.imageBuilder,
  });

  /// Markdown 源文本 (整段, 含表格 — 不再拆段)。
  final String data;

  /// 正文墨色 (标题/引用/表头/行内代码前景的基准)。
  final Color ink;

  /// 行内代码底色。
  final Color codeBg;

  /// 覆盖正文字体 (用户气泡白字 / 计划卡 bodySmall); null = ink bodyMd。
  final TextStyle? bodyStyle;

  /// 标题基准样式: 整体覆盖 h1-h6 降阶阶梯 (计划卡/审批卡用 titleSmall 等)。
  final TextStyle? headingBase;

  /// 覆盖行内代码样式 (用户气泡白字黑底)。
  final InlineCodeStyle? inlineCode;

  /// true = 简化模式: 只配置正文/标题/行内代码, 其余交给包默认。
  final bool minimal;

  /// 是否仍在流式输出 (实时响应中 true; 静态内容必须传 false)。
  final bool isStreaming;

  /// 链接点击回调; null = 链接不可点 (与旧计划卡/审批卡行为一致)。
  final void Function(String url, String title)? onLinkTap;

  /// 覆盖链接样式 (用户气泡白字下划线); null = 默认品牌蓝。
  final LinkStyle? linkStyle;

  /// 覆盖图片渲染 (聊天页: http 直显 + Host 本地路径显示文件 tile);
  /// null = 包默认 (NetworkImage, 失败只剩破图占位)。
  final ImageBuilder? imageBuilder;

  @override
  State<AiMarkdown> createState() => _AiMarkdownState();
}

class _AiMarkdownState extends State<AiMarkdown> {
  // ── 样式记忆化 ──
  // GptMarkdownThemeData 工厂内部要建 ThemeData.light/dark (开销大), 且它
  // 无 == 重载 (ThemeExtension 默认恒等比较), 每次 build 新建实例会让
  // GptMarkdownTheme.updateShouldNotify 恒真。同一输入组合下复用同一实例,
  // 流式逐 token 重建时不重复建主题。
  Brightness? _brightness;
  Color? _ink;
  Color? _codeBg;
  TextStyle? _body;
  TextStyle? _heading;
  InlineCodeStyle? _inline;
  bool? _minimal;

  GptMarkdownThemeData? _gptTheme;
  GptMarkdownStyleSheet? _sheet;
  TextStyle? _resolvedBody;

  void _ensureStyles(ThemeData theme) {
    if (_gptTheme != null &&
        theme.brightness == _brightness &&
        widget.ink == _ink &&
        widget.codeBg == _codeBg &&
        widget.bodyStyle == _body &&
        widget.headingBase == _heading &&
        widget.inlineCode == _inline &&
        widget.minimal == _minimal) {
      return;
    }
    final ink = widget.ink;
    final codeBg = widget.codeBg;
    final minimal = widget.minimal;
    final heading = widget.headingBase;
    final body =
        widget.bodyStyle ??
        TextStyle(
          color: ink,
          fontSize: AppTextSizes.body,
          height: minimal ? 1.5 : 1.55,
        );
    final borderColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.4);

    _brightness = theme.brightness;
    _ink = ink;
    _codeBg = codeBg;
    _body = widget.bodyStyle;
    _heading = heading;
    _inline = widget.inlineCode;
    _minimal = minimal;
    _resolvedBody = body;

    _gptTheme = GptMarkdownThemeData(
      brightness: theme.brightness,
      linkColor: AppColors.accent,
      linkHoverColor: AppColors.accentHover,
      // 旧观感没有 h1 底部分隔线, 关掉包默认的 h1 rule
      autoAddDividerLineAfterH1: false,
      // 标题降阶阶梯: 17/16/15 半粗, 四级以下与正文同号靠字重
      h1: heading ?? _h(ink, 17, FontWeight.w700, 1.35),
      h2: heading ?? _h(ink, AppTextSizes.titleSm, FontWeight.w700, 1.4),
      h3: heading ?? _h(ink, AppTextSizes.body, FontWeight.w600, 1.45),
      h4: heading ?? _h(ink, AppTextSizes.body, FontWeight.w600, 1.45),
      h5:
          heading ??
          _h(
            ink.withValues(alpha: 0.85),
            AppTextSizes.bodyMd,
            FontWeight.w600,
            1.5,
          ),
      h6:
          heading ??
          _h(
            ink.withValues(alpha: 0.7),
            AppTextSizes.bodySm,
            FontWeight.w600,
            1.5,
          ),
    );

    _sheet = minimal
        ? GptMarkdownStyleSheet(
            link: widget.linkStyle,
            inlineCode:
                widget.inlineCode ??
                InlineCodeStyle(
                  fontFamily: kMonoFont,
                  backgroundColor: codeBg,
                  borderColor: Colors.transparent,
                ),
          )
        : GptMarkdownStyleSheet(
            // 引用块: 中性灰竖线 + 极淡底色, 墨色降一档
            blockQuote: BlockQuoteStyle(
              barWidth: 2.5,
              barColor: ink.withValues(alpha: 0.25),
              barRadius: const Radius.circular(2),
              backgroundColor: ink.withValues(alpha: 0.04),
              padding: const EdgeInsets.only(
                left: AppSpacing.md,
                right: AppSpacing.sm,
                top: 6,
                bottom: 6,
              ),
              margin: const EdgeInsets.symmetric(vertical: 6),
              textStyle: TextStyle(
                color: ink.withValues(alpha: 0.85),
                fontSize: AppTextSizes.body,
                height: 1.55,
              ),
            ),
            // 标题留白: 上多下少, 把标题黏在它带的内容上
            heading: const HeadingStyle(
              padding: EdgeInsets.only(top: 14, bottom: 6),
            ),
            // 链接: 品牌电光蓝 (替代包默认硬编码 blue/red);
            // 调用方传入 linkStyle 时优先 (如用户气泡白字下划线)。
            link: widget.linkStyle ??
                const LinkStyle(
                  color: AppColors.accent,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
            inlineCode:
                widget.inlineCode ??
                InlineCodeStyle(
                  fontFamily: kMonoFont,
                  color: ink,
                  backgroundColor: codeBg,
                  borderColor: Colors.transparent,
                  borderRadius: const Radius.circular(6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  fontSizeFactor: 0.87,
                ),
            list: ListStyle(
              indent: 20,
              gapAfterMarker: 8,
              bulletSize: 5,
              bulletColor: ink.withValues(alpha: 0.5),
              markerTextStyle: TextStyle(color: ink.withValues(alpha: 0.65)),
            ),
            checkbox: const CheckboxStyle(checkedColor: AppColors.accent),
            // 表格: 去网格边框, 表头填充底 + 隔行极淡条纹区分行
            table: TableStyle(
              borderColor: Colors.transparent,
              borderWidth: 0,
              borderRadius: const Radius.circular(AppRadius.sm),
              cellPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              headerBackground: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.7),
              rowStripeColor: ink.withValues(alpha: 0.03),
              headerTextStyle: TextStyle(
                fontWeight: FontWeight.w600,
                color: ink.withValues(alpha: 0.85),
                fontSize: AppTextSizes.bodySm,
              ),
            ),
            // 分隔线: 1px 发丝线, 上下留白
            hr: HrStyle(
              thickness: 1,
              color: borderColor,
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
          );
  }

  static TextStyle _h(
    Color color,
    double size,
    FontWeight weight,
    double height,
  ) {
    return TextStyle(
      color: color,
      fontSize: size,
      fontWeight: weight,
      height: height,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    _ensureStyles(theme);
    return GptMarkdownTheme(
      gptThemeData: _gptTheme!,
      child: GptMarkdown(
        widget.data,
        style: _resolvedBody,
        styleSheet: _sheet,
        isStreaming: widget.isStreaming,
        onLinkTap: widget.onLinkTap,
        imageBuilder: widget.imageBuilder,
        codeBuilder: (ctx, name, code, closed) => CodeBlock(
          code: code,
          language: name.isEmpty ? null : name,
          theme: Theme.of(ctx),
        ),
      ),
    );
  }
}
