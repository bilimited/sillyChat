import 'package:material_ui/material_ui.dart';
import 'package:rfw/formats.dart';
import 'package:rfw/rfw.dart';

import 'ui_library.dart';

/// 模型在正文里用 ` ```ui ` 围栏写的一段界面描述。
///
/// 只做三件事：编译、渲染、把事件原样抛给宿主。它不认识任何业务语义，
/// 也不做持久化。解析失败时退回展示原文，让这条消息仍然可读。
class GeneratedUiBlock extends StatefulWidget {
  const GeneratedUiBlock({super.key, required this.code, this.onEvent});

  /// 围栏里的 rfw 文本库，已去掉围栏行本身。
  final String code;

  /// 界面里触发的事件；`name` 是事件名，参数是模型给的映射。
  final void Function(String name, Map<String, Object?> arguments)? onEvent;

  @override
  State<GeneratedUiBlock> createState() => _GeneratedUiBlockState();
}

/// 动态界面抛给宿主的一次操作，`kind` 由模型在 `event` 里给出。
class GeneratedUiAction {
  const GeneratedUiAction({required this.kind, required this.data});

  final String kind;
  final Map<String, Object?> data;
}

final WidgetLibrary _coreWidgets = createCoreWidgets();

/// core 里有几个组件在消息里必炸：滚动容器拿到无界高度、`Expanded` 拿到无界
/// 宽度，异常会让整棵渲染树停在 NEEDS-LAYOUT，接着选中区的微任务取不到
/// `size`，一条消息的错会滚成全屏报错。这些不在组件目录里，模型只可能手滑，
/// 编译前拦掉，退回原文。
final RegExp _unsupported = RegExp(
  r'\b(Scaffold|ListView|GridView|Expanded|Spacer|Stack|Positioned|'
  r'IntrinsicHeight|IntrinsicWidth|Table)\s*\(',
);

const String _banned = 'banned';

class _GeneratedUiBlockState extends State<GeneratedUiBlock> {
  static const LibraryName _main = LibraryName(<String>['message']);
  static const LibraryName _core = LibraryName(<String>['core']);

  final Runtime _runtime = Runtime();
  final DynamicContent _data = DynamicContent();

  String? _compiled;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _runtime.update(_core, _coreWidgets);
    _runtime.update(uiLibraryName, uiWidgetLibrary);
    _compile();
  }

  @override
  void didUpdateWidget(covariant GeneratedUiBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code) _compile();
  }

  @override
  void dispose() {
    _runtime.dispose();
    super.dispose();
  }

  void _compile() {
    if (_compiled == widget.code) return;
    _compiled = widget.code;
    if (_unsupported.hasMatch(widget.code)) {
      _error = _banned;
      return;
    }
    try {
      _runtime.update(_main, parseLibraryFile(widget.code));
      _error = null;
    } catch (error) {
      // 语法错误是同步抛出的，这里兜住就退化成原文。
      _error = error;
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return _UnparsedBlock(
        code: widget.code,
        hint: error == _banned ? '这个界面用了消息里不支持的组件，按原文显示' : '界面描述无法解析，按原文显示',
      );
    }
    return RepaintBoundary(
      child: RemoteWidget(
        runtime: _runtime,
        data: _data,
        widget: const FullyQualifiedWidgetName(_main, 'root'),
        onEvent: widget.onEvent,
      ),
    );
  }
}

class _UnparsedBlock extends StatelessWidget {
  const _UnparsedBlock({required this.code, required this.hint});

  final String code;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(hint, style: muted),
          const SizedBox(height: 6),
          Text(
            code,
            maxLines: 12,
            overflow: TextOverflow.ellipsis,
            style: muted?.copyWith(fontFamily: 'monospace'),
          ),
        ],
      ),
    );
  }
}
