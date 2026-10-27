import 'dart:convert';
import 'dart:typed_data';

import 'package:markdown/markdown.dart' as md;

import 'workspace_path.dart';

/// 纯语法解析，不查询文件是否存在。附件沿用裸 ID，工作空间使用显式前缀。
class FileReference {
  const FileReference._(this.value, this.workspacePath);

  factory FileReference.parse(String value) {
    final path = workspacePathOf(value);
    if (path != null) {
      WorkspacePath.validate(path);
      if (path == '.') throw const FormatException('文件引用不能指向根目录');
    } else if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(value)) {
      throw const FormatException('无效文件引用');
    }
    return FileReference._(value, path);
  }

  static FileReference? tryParse(String value, {bool uriEncoded = false}) {
    try {
      return FileReference.parse(
        uriEncoded ? Uri.decodeComponent(Uri.parse(value).toString()) : value,
      );
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  static String workspace(String path) =>
      FileReference.parse('workspace:$path').value;
  static String? workspacePathOf(String value) =>
      value.startsWith('workspace:') ? value.substring(10) : null;

  final String value;
  final String? workspacePath;
  String get name => (workspacePath ?? value).split('/').last;
  String get href =>
      workspacePath == null
          ? value
          : 'workspace:${workspacePath!.split('/').map(Uri.encodeComponent).join('/')}';
}

enum ReferenceFileKind { text, image, html }

class ReferenceFile {
  const ReferenceFile({
    required this.reference,
    required this.name,
    required this.bytes,
    required this.kind,
    this.text,
  });

  final FileReference reference;
  final String name;
  final Uint8List bytes;
  final ReferenceFileKind kind;
  final String? text;

  String get excerpt {
    // 同时限制行数和字符数，单行大文件也不会撑开消息。
    final head = (text ?? '').split('\n').take(5).join('\n');
    return head.length > 400 ? '${head.substring(0, 400)}…' : head;
  }

  static bool isHtml(String name) =>
      RegExp(r'\.html?$', caseSensitive: false).hasMatch(name);

  static String decodeText(List<int> bytes) {
    final text = utf8.decode(bytes);
    if (RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]').hasMatch(text)) {
      throw const FormatException('此文件包含二进制内容，无法预览为文本');
    }
    return text;
  }
}

/// UI 和导入校验共用的双链解析；代码块、行内代码由 Markdown 解析器处理。
class FileReferenceSyntax extends md.InlineSyntax {
  FileReferenceSyntax()
    : super(r'\\(!?\[\[[^\]\r\n]+\]\])|(!?)\[\[([^\]\r\n]+)\]\]');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    if (match[1] != null) {
      parser.addNode(md.Text(match[1]!));
      return true;
    }
    final parts = match[3]!.split('|');
    final target = FileReference.tryParse(parts.first.trim());
    if (target == null) {
      // 整个无效引用作为文本消费，避免内层被识别为另一条引用。
      parser.addNode(md.Text(match[0]!));
      return true;
    }
    final preview = match[2] == '!';
    final label =
        parts.length > 1
            ? parts.skip(1).join('|').trim()
            : preview
            ? ''
            : target.name;
    final element = md.Element.text(preview ? 'file-preview' : 'a', label);
    element.attributes[preview ? 'target' : 'href'] =
        preview ? target.value : target.href;
    parser.addNode(element);
    return true;
  }
}

/// 只收集可解析的正文链接，既不读取文件，也不将引用转换为模型图片输入。
Iterable<FileReference> markdownFileReferences(String text) sync* {
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    inlineSyntaxes: [FileReferenceSyntax()],
  ).parseLines(text.split('\n'));
  Iterable<FileReference> visit(md.Node node) sync* {
    if (node is! md.Element || node.tag == 'code' || node.tag == 'pre') return;
    final raw = switch (node.tag) {
      'a' => node.attributes['href'],
      'img' => node.attributes['src'],
      'file-preview' => node.attributes['target'],
      _ => null,
    };
    if (raw != null) {
      final reference = FileReference.tryParse(
        raw,
        uriEncoded: node.tag != 'file-preview',
      );
      if (reference != null) yield reference;
    }
    for (final child in node.children ?? <md.Node>[]) {
      yield* visit(child);
    }
  }

  for (final node in nodes) {
    yield* visit(node);
  }
}
