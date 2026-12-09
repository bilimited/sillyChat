import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/file_reference.dart';
import 'file_reference/file_reference_view.dart';
import 'file_reference/open_file_reference.dart';
import 'generated_ui/generated_ui_block.dart';
import 'markdown/markdown.dart';
import 'markdown/markdown_code_part.dart';
import 'markdown/markdown_style.dart';

/// 正文 Markdown 的唯一渲染入口，消息正文与工作空间预览共用。
///
/// 渲染器本体只管纯 Markdown（[Markdown]），文件引用属于应用语义，在这一层
/// 处理：
/// - `[[目标]]`、`[[目标|名称]]` 在渲染前转成普通链接，点击回到工作空间的
///   打开入口；行内代码和转义 `\[[` 保持原文。
/// - 独占一行的 `![[目标]]`、`![名称](目标)` 拆成自己的预览块，和正文交替
///   排布，加载、失败和缩放都在 [FileReferencePreview] 里。
/// - 闭合的 ` ```ui ` 围栏整块交给 [GeneratedUiBlock]，未闭合时仍按代码块显示。
class MarkdownDocument extends StatefulWidget {
  const MarkdownDocument({
    super.key,
    required this.content,
    this.style,
    this.markdownStyle,
    this.padding,
    this.onTapLink,
    this.isStreaming = false,
    this.codeCopyTooltip = '复制代码',
    this.onUiAction,
  });

  final String content;

  /// 正文基准样式，会并到主题的 `bodyLarge` 上。
  final TextStyle? style;

  /// 逐元素覆盖，字段为 null 时用主题默认。
  final MarkdownStyle? markdownStyle;

  final EdgeInsetsGeometry? padding;

  /// 非文件引用的链接点击；为 null 时这些链接不响应。
  final ValueChanged<String>? onTapLink;

  /// 末尾内容仍在增长时打开流式揭示。
  final bool isStreaming;

  final String codeCopyTooltip;

  /// 动态界面块里点按钮产生的事件。
  ///
  /// `copy`、`open` 已在这一层处理（剪贴板、链接/文件引用），只有业务动作
  /// （比如「作为回复发出」）才会走到这里。
  final ValueChanged<GeneratedUiAction>? onUiAction;

  @override
  State<MarkdownDocument> createState() => _MarkdownDocumentState();
}

class _MarkdownDocumentState extends State<MarkdownDocument> {
  MarkdownCodePart? _copied;
  Timer? _copiedReset;

  @override
  void dispose() {
    _copiedReset?.cancel();
    super.dispose();
  }

  void _copyCode(MarkdownCodePart part) {
    Clipboard.setData(ClipboardData(text: part.code));
    _copiedReset?.cancel();
    setState(() => _copied = part);
    _copiedReset = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = null);
    });
  }

  void _openLink(String href) {
    final target = FileReference.tryParse(href, uriEncoded: true);
    if (target != null) {
      openFileReference(context, target.value);
      return;
    }
    widget.onTapLink?.call(href);
  }

  /// `copy` 和 `open` 是正文自己就能完成的动作，其余交给上层。
  void _onUiEvent(String name, Map<String, Object?> arguments) {
    final kind = arguments['kind'];
    if (kind == 'copy') {
      final value = arguments['text'];
      if (value is String && value.isNotEmpty) {
        Clipboard.setData(ClipboardData(text: value));
      }
      return;
    }
    if (kind == 'open') {
      final value = arguments['url'] ?? arguments['text'];
      if (value is String && value.isNotEmpty) _openLink(value);
      return;
    }
    widget.onUiAction?.call(
      GeneratedUiAction(kind: kind is String ? kind : '', data: arguments),
    );
  }

  @override
  Widget build(BuildContext context) {
    final segments = _split(widget.content);
    final single = segments.length == 1 && segments.first.embedded == null;

    Widget body;
    if (single) {
      body = _markdown(
        linkFileReferences(segments.first.text!),
        streaming: widget.isStreaming,
      );
    } else {
      // 只有末段正文还在增长，其余段按静态渲染，避免整篇重放揭示动画。
      var lastText = -1;
      for (var i = 0; i < segments.length; i++) {
        if (segments[i].embedded == null) lastText = i;
      }
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < segments.length; i++)
            if (segments[i].embedded == null)
              _markdown(
                linkFileReferences(segments[i].text!),
                streaming: widget.isStreaming && i == lastText,
              )
            else
              Padding(
                key: ValueKey('embedded-${segments[i].start}'),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: segments[i].embedded,
              ),
        ],
      );
    }

    final padding = widget.padding;
    return padding == null ? body : Padding(padding: padding, child: body);
  }

  Widget _markdown(String text, {required bool streaming}) => Markdown(
    text: text,
    isStreaming: streaming,
    style: widget.style,
    markdownStyle: widget.markdownStyle,
    // 引用链接必须始终可点，非引用链接在没有回调时自然不响应。
    onLinkTap: _openLink,
    onCodeCopy: _copyCode,
    copiedCodePart: _copied,
    codeCopyTooltip: widget.codeCopyTooltip,
  );

  List<_Segment> _split(String source) {
    final segments = <_Segment>[];
    final text = StringBuffer();
    int? textStart;
    var offset = 0;

    // 围栏状态。` ```ui ` 的整块内容交给动态界面，其余围栏原样留给 Markdown。
    var fence = '';
    var fenceIsUi = false;
    var fenceStart = 0;
    final fenceRaw = StringBuffer();
    final fenceBody = StringBuffer();

    void flush() {
      final start = textStart;
      if (start == null) return;
      segments.add(_Segment.text(start, text.toString()));
      text.clear();
      textStart = null;
    }

    void write(String line) {
      textStart ??= offset;
      if (text.isNotEmpty) text.write('\n');
      text.write(line);
    }

    void leaveFence({required bool closed}) {
      if (fenceIsUi) {
        flush();
        final code = fenceBody.toString();
        // 空的或没闭合的都按原文渲染，流式中途看起来就是一个代码块。
        segments.add(
          closed && code.trim().isNotEmpty
              ? _Segment.embedded(
                fenceStart,
                GeneratedUiBlock(code: code, onEvent: _onUiEvent),
              )
              : _Segment.text(fenceStart, fenceRaw.toString()),
        );
      }
      fence = '';
      fenceIsUi = false;
      fenceRaw.clear();
      fenceBody.clear();
    }

    for (final line in source.split('\n')) {
      final trimmed = line.trim();

      if (fence.isNotEmpty) {
        final closed = trimmed.startsWith(fence);
        if (fenceIsUi) {
          fenceRaw.write('\n$line');
          if (closed) {
            leaveFence(closed: true);
          } else {
            if (fenceBody.isNotEmpty) fenceBody.write('\n');
            fenceBody.write(line);
          }
        } else {
          if (closed) leaveFence(closed: true);
          write(line);
        }
        offset += line.length + 1;
        continue;
      }

      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        fence = trimmed.substring(0, 3);
        fenceStart = offset;
        fenceRaw
          ..clear()
          ..write(line);
        fenceBody.clear();
        final info = trimmed.substring(3).trim();
        fenceIsUi = info.isNotEmpty && info.split(RegExp(r'\s+')).first == 'ui';
        if (!fenceIsUi) write(line);
        offset += line.length + 1;
        continue;
      }

      final preview = _previewOf(trimmed);
      if (preview != null) {
        flush();
        segments.add(_Segment.embedded(offset, preview));
        offset += line.length + 1;
        continue;
      }

      write(line);
      offset += line.length + 1;
    }

    // 正文还在增长时 ui 围栏可能没闭合，先按原文显示，闭合后自然换成界面。
    if (fence.isNotEmpty && fenceIsUi) leaveFence(closed: false);
    flush();
    return segments;
  }

  Widget? _previewOf(String line) {
    final wiki = _wikiPreview.firstMatch(line);
    if (wiki != null) {
      final parts = wiki[1]!.split('|');
      final target = FileReference.tryParse(parts.first.trim());
      if (target == null) return null;
      final label = parts.length > 1 ? parts.skip(1).join('|').trim() : null;
      return FileReferencePreview(
        reference: target.value,
        label: label?.isEmpty == true ? null : label,
      );
    }
    final image = _imagePreview.firstMatch(line);
    if (image != null) {
      final uri = Uri.tryParse(image[2]!.trim());
      if (uri == null) return null;
      final alt = image[1]!.trim();
      return buildMarkdownFileImage(uri, null, alt.isEmpty ? null : alt);
    }
    return null;
  }
}

final RegExp _wikiPreview = RegExp(r'^!\[\[([^\]\r\n]+)\]\]$');
final RegExp _imagePreview = RegExp(r'^!\[([^\]\r\n]*)\]\(([^)\r\n]+)\)$');

/// 把 `[[目标]]` 转成 `[名称](目标)`，跳过行内代码与转义。
String linkFileReferences(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    final char = source[i];
    if (char == '\\' && i + 1 < source.length) {
      out.write(source.substring(i, i + 2));
      i += 2;
      continue;
    }
    if (char == '`') {
      var run = 1;
      while (i + run < source.length && source[i + run] == '`') {
        run++;
      }
      final fence = '`' * run;
      final end = source.indexOf(fence, i + run);
      if (end < 0) {
        out.write(source.substring(i));
        break;
      }
      out.write(source.substring(i, end + run));
      i = end + run;
      continue;
    }
    if (char == '[' && i + 1 < source.length && source[i + 1] == '[') {
      final close = source.indexOf(']]', i + 2);
      final inner = close < 0 ? null : source.substring(i + 2, close);
      if (inner != null && !inner.contains('\n')) {
        final link = _linkOf(inner);
        if (link != null) {
          out.write(link);
          i = close + 2;
          continue;
        }
      }
    }
    out.write(char);
    i++;
  }
  return out.toString();
}

String? _linkOf(String inner) {
  final parts = inner.split('|');
  final target = FileReference.tryParse(parts.first.trim());
  if (target == null) return null;
  final raw = parts.length > 1 ? parts.skip(1).join('|').trim() : target.name;
  final label = _escapeLabel(raw.isEmpty ? target.name : raw);
  // 括号在链接目标里会截断解析，先编码，点击时统一解码。
  final href = target.href.replaceAll('(', '%28').replaceAll(')', '%29');
  return '[$label]($href)';
}

String _escapeLabel(String label) =>
    label.replaceAll(r'\', r'\\').replaceAll('[', r'\[').replaceAll(']', r'\]');

class _Segment {
  _Segment.text(this.start, String value) : text = value, embedded = null;

  _Segment.embedded(this.start, this.embedded) : text = null;

  /// 在原文中的起始偏移，用作 Column 的 key，流式增长时保持身份。
  final int start;
  final String? text;

  /// 夹在正文里的独立块：文件预览或动态界面。
  final Widget? embedded;
}
