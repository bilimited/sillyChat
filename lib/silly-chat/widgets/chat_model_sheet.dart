import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api.dart' show AccountBalance;
import '../api/model_descriptor.dart';
import '../models/app_settings.dart';
import '../models/provider_profile.dart';
import '../notifiers/provider_notifier.dart';
import '../notifiers/settings_notifier.dart';
import 'provider_balance.dart';
import 'provider_logo.dart';

const _effortLabels = <String, String>{
  'none': '关闭',
  'low': '低',
  'medium': '中',
  'high': '高',
  'xhigh': '极高',
  'max': '最大',
};

/// 服务商可能返回未知档位，未知值原样展示。
String reasoningEffortLabel(String value) => _effortLabels[value] ?? value;

Future<void> openChatModelSheet(
  BuildContext context, {
  required ModelSelection? selection,
  required Future<void> Function(ModelSelection?) onSelect,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  builder: (_) => ChatModelSheet(current: selection, onSelect: onSelect),
);

/// 滑块几何：轨道左右各内缩一个拇指半径，档位点、拇指和标签共用这套坐标。
const _trackInset = 12.0;
const _trackHeight = 6.0;
const _thumbRadius = 11.0;

const _rowRadius = 16.0;
const _cardRadius = 20.0;
const _sheetRadius = 28.0;

/// 只列出已配置 Key 且带模型的服务商；选择与档位调整立即落盘。
class ChatModelSheet extends ConsumerStatefulWidget {
  const ChatModelSheet({
    super.key,
    required this.current,
    required this.onSelect,
  });

  /// 会话显式绑定的选择；为空表示跟随默认模型。
  final ModelSelection? current;
  final Future<void> Function(ModelSelection?) onSelect;

  @override
  ConsumerState<ChatModelSheet> createState() => _ChatModelSheetState();
}

class _ChatModelSheetState extends ConsumerState<ChatModelSheet> {
  late ModelSelection? _draft = widget.current;
  late ModelSelection? _saved = widget.current;
  bool _saving = false;
  String? _error;

  List<String> _effortsOf(ModelDescriptor model) =>
      model.supportsReasoning == false
          ? const []
          : model.reasoningEfforts ?? const [];

  ModelDescriptor? _descriptor(
    Iterable<ProviderEntry> entries,
    ModelRef target,
  ) =>
      entries
          .where((entry) => entry.id == target.providerId)
          .expand((entry) => entry.models)
          .where((model) => model.id == target.modelId)
          .firstOrNull;

  Future<void> _save(ModelSelection? next) async {
    if (_saving) return;
    final previous = _saved;
    setState(() {
      _saving = true;
      _error = null;
      _draft = next;
    });
    try {
      await widget.onSelect(next);
      _saved = next;
    } catch (_) {
      if (mounted) {
        setState(() {
          _draft = previous;
          _error = '保存失败，请重试';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleFavorite(
    ProviderEntry entry,
    ModelDescriptor model,
  ) async {
    try {
      await ref
          .read(settingsProvider.notifier)
          .toggleFavorite(ModelRef(providerId: entry.id, modelId: model.id));
      if (mounted && _error != null) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = '收藏保存失败，请重试');
    }
  }

  void _selectModel(ProviderEntry entry, ModelDescriptor model) {
    final options = _effortsOf(model);
    var effort = _draft?.reasoningEffort;
    if (effort != null && !options.contains(effort)) effort = null;
    // 新绑定的模型给一个明确的档位，避免滑块位置与服务商默认不一致。
    if (effort == null && options.isNotEmpty) {
      const preferred = ['medium', 'low', 'high', 'xhigh', 'max', 'none'];
      effort = preferred.firstWhere(
        options.contains,
        orElse: () => options.first,
      );
    }
    _save(
      ModelSelection(
        model: ModelRef(providerId: entry.id, modelId: model.id),
        reasoningEffort: effort,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final providers = ref.watch(providersProvider);
    final settings = ref.watch(settingsProvider).asData?.value;
    final all = providers.asData?.value.items ?? const <ProviderEntry>[];
    final available = all
        .where((entry) => entry.hasKey && entry.models.isNotEmpty)
        .toList(growable: false);
    final draft = _draft;
    // 收藏可能指向已删除的服务商或模型，解析不到的条目直接跳过，不改写设置。
    final favorites = settings?.favoriteModels ?? const <ModelRef>[];
    final favoriteRows = <({ProviderEntry entry, ModelDescriptor model})>[];
    for (final favorite in favorites) {
      final entry =
          available.where((item) => item.id == favorite.providerId).firstOrNull;
      if (entry == null) continue;
      final model =
          entry.models.where((item) => item.id == favorite.modelId).firstOrNull;
      if (model != null) favoriteRows.add((entry: entry, model: model));
    }
    bool isFavorite(ProviderEntry entry, ModelDescriptor model) =>
        favorites.contains(ModelRef(providerId: entry.id, modelId: model.id));
    // 档位栏始终展示“当前生效模型”的档位：显式绑定优先，否则用默认模型。
    final effective = draft?.model ?? settings?.defaultModel;
    final descriptor = effective == null ? null : _descriptor(all, effective);
    final efforts =
        descriptor == null ? const <String>[] : _effortsOf(descriptor);
    final defaultModel = settings?.defaultModel;

    final hint =
        descriptor == null
            ? '未选择模型'
            : efforts.isEmpty
            ? (draft == null ? '默认模型不支持调整' : '该模型不支持调整')
            : efforts.length == 1
            ? '该模型只有单一档位'
            : null;

    void changeEffort(String value) {
      final model = draft?.model ?? defaultModel;
      if (model == null) return;
      setState(
        () => _draft = ModelSelection(model: model, reasoningEffort: value),
      );
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.66,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder:
          (context, controller) => ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(_sheetRadius),
            ),
            child: Material(
              color: colors.surfaceContainerLow,
              child: Column(
                children: [
                  Container(
                    width: 32,
                    height: 4,
                    margin: const EdgeInsets.only(top: 12, bottom: 4),
                    decoration: BoxDecoration(
                      color: colors.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  _Header(
                    saving: _saving,
                    error: _error,
                    onClose: () => Navigator.of(context).pop(),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _ReasoningCard(
                      hint: hint,
                      adjustable: efforts.length > 1,
                      enabled: !_saving,
                      efforts: efforts,
                      selected: draft?.reasoningEffort,
                      onChanged: changeEffort,
                      onCommitted: () => _save(_draft),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      controller: controller,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                      children: [
                        if (favoriteRows.isNotEmpty) ...[
                          _SectionTitle(
                            label: '收藏',
                            text: text,
                            count: '${favoriteRows.length} 个模型',
                          ),
                          _GroupCard(
                            children: [
                              for (final row in favoriteRows)
                                _ModelRow(
                                  model: row.model,
                                  provider: row.entry,
                                  favorited: true,
                                  selected:
                                      draft?.model ==
                                      ModelRef(
                                        providerId: row.entry.id,
                                        modelId: row.model.id,
                                      ),
                                  onTap:
                                      _saving
                                          ? null
                                          : () => _selectModel(
                                            row.entry,
                                            row.model,
                                          ),
                                  onToggleFavorite:
                                      () =>
                                          _toggleFavorite(row.entry, row.model),
                                ),
                            ],
                          ),
                        ],
                        _SectionTitle(label: '当前会话', text: text),
                        _DefaultRow(
                          selected: draft == null,
                          onTap: _saving ? null : () => _save(null),
                        ),
                        if (providers.isLoading)
                          const Padding(
                            padding: EdgeInsets.all(32),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (providers.hasError)
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: TextButton(
                              onPressed:
                                  () => ref.invalidate(providersProvider),
                              child: const Text('服务商读取失败，重试'),
                            ),
                          )
                        else if (available.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 32,
                              horizontal: 16,
                            ),
                            child: Text(
                              '还没有可用的服务商，请先在设置中配置 API Key。',
                              textAlign: TextAlign.center,
                              style: text.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          for (final entry in available) ...[
                            _SectionTitle(
                              label: entry.name,
                              text: text,
                              count: '${entry.models.length} 个模型',
                              providerId: entry.id,
                              balance: entry.balance,
                              balanceAt: entry.balanceAt,
                            ),
                            _GroupCard(
                              children: [
                                for (final model in entry.models)
                                  _ModelRow(
                                    model: model,
                                    favorited: isFavorite(entry, model),
                                    selected:
                                        draft?.model ==
                                        ModelRef(
                                          providerId: entry.id,
                                          modelId: model.id,
                                        ),
                                    onTap:
                                        _saving
                                            ? null
                                            : () => _selectModel(entry, model),
                                    onToggleFavorite:
                                        () => _toggleFavorite(entry, model),
                                  ),
                              ],
                            ),
                          ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.saving,
    required this.error,
    required this.onClose,
  });

  final bool saving;
  final String? error;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 2, 8, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '选择模型',
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      error!,
                      style: text.bodySmall?.copyWith(color: colors.error),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 48,
            height: 48,
            child:
                saving
                    ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                    : IconButton(
                      onPressed: onClose,
                      icon: const Icon(Icons.close),
                      tooltip: '完成',
                    ),
          ),
        ],
      ),
    );
  }
}

/// 思考强度：固定栏，不随模型列表滚动；档位数完全由服务商提供的档位列表决定。
class _ReasoningCard extends StatelessWidget {
  const _ReasoningCard({
    required this.hint,
    required this.adjustable,
    required this.enabled,
    required this.efforts,
    required this.selected,
    required this.onChanged,
    required this.onCommitted,
  });

  final String? hint;
  final bool adjustable;
  final bool enabled;
  final List<String> efforts;
  final String? selected;
  final ValueChanged<String> onChanged;
  final VoidCallback onCommitted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final index =
        selected == null || !efforts.contains(selected)
            ? efforts.length ~/ 2
            : efforts.indexOf(selected!);
    final label = efforts.isEmpty ? '' : reasoningEffortLabel(efforts[index]);

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '思考强度',
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (hint != null)
                Flexible(
                  child: Text(
                    hint!,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              else ...[
                Text(
                  label,
                  style: text.bodySmall?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (selected == null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text(
                      '默认',
                      style: text.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child:
                adjustable
                    ? _EffortSlider(
                      efforts: efforts,
                      index: index,
                      enabled: enabled,
                      onChanged: (i) => onChanged(efforts[i]),
                      onCommitted: onCommitted,
                    )
                    : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _EffortSlider extends StatelessWidget {
  const _EffortSlider({
    required this.efforts,
    required this.index,
    required this.enabled,
    required this.onChanged,
    required this.onCommitted,
  });

  final List<String> efforts;
  final int index;
  final bool enabled;
  final ValueChanged<int> onChanged;
  final VoidCallback onCommitted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final divisions = efforts.length - 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SliderTheme(
          data: SliderThemeData(
            trackHeight: _trackHeight,
            activeTrackColor: colors.primary,
            inactiveTrackColor: colors.surfaceContainerHighest,
            disabledActiveTrackColor: colors.onSurface.withValues(alpha: 0.38),
            disabledInactiveTrackColor: colors.onSurface.withValues(
              alpha: 0.12,
            ),
            activeTickMarkColor: colors.onPrimary,
            inactiveTickMarkColor: colors.outline,
            thumbColor: colors.primary,
            disabledThumbColor: colors.onSurface.withValues(alpha: 0.38),
            overlayColor: colors.primary.withValues(alpha: 0.12),
            // 轨道与档位点由同一个形状绘制，坐标不会彼此漂移。
            trackShape: _EffortTrackShape(divisions: divisions),
            tickMarkShape: const _EmptyTickMarkShape(),
            thumbShape: const RoundSliderThumbShape(
              enabledThumbRadius: _thumbRadius,
              disabledThumbRadius: _thumbRadius,
              elevation: 0,
              pressedElevation: 0,
            ),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            value: index.toDouble(),
            max: divisions.toDouble(),
            divisions: divisions,
            onChanged: enabled ? (value) => onChanged(value.round()) : null,
            onChangeEnd: enabled ? (_) => onCommitted() : null,
            semanticFormatterCallback:
                (value) => reasoningEffortLabel(
                  efforts[value.round().clamp(0, divisions)],
                ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final span = constraints.maxWidth - _trackInset * 2;
            return SizedBox(
              height: 16,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (var i = 0; i < efforts.length; i++)
                    Positioned(
                      left: _trackInset + span * (i / divisions),
                      top: 0,
                      child: FractionalTranslation(
                        translation: const Offset(-0.5, 0),
                        child: Text(
                          reasoningEffortLabel(efforts[i]),
                          style:
                              i == index
                                  ? text.labelSmall?.copyWith(
                                    color: colors.onSurface,
                                    fontWeight: FontWeight.w600,
                                  )
                                  : text.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// 圆头双色轨道 + 档位点。不用弹性布局，拇指中心恒为 `left + value * width`，
/// 因此标签按同一公式定位就能与档位点精确重合。
class _EffortTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const _EffortTrackShape({required this.divisions});

  final int divisions;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final height = sliderTheme.trackHeight ?? _trackHeight;
    return Rect.fromLTWH(
      offset.dx + _trackInset,
      offset.dy + (parentBox.size.height - height) / 2,
      parentBox.size.width - _trackInset * 2,
      height,
    );
  }

  @override
  bool get isRounded => false;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final radius = Radius.circular(rect.height / 2);
    final inactive =
        ColorTween(
          begin: sliderTheme.disabledInactiveTrackColor,
          end: sliderTheme.inactiveTrackColor,
        ).evaluate(enableAnimation) ??
        sliderTheme.inactiveTrackColor;
    final active =
        ColorTween(
          begin: sliderTheme.disabledActiveTrackColor,
          end: sliderTheme.activeTrackColor,
        ).evaluate(enableAnimation) ??
        sliderTheme.activeTrackColor;
    final canvas = context.canvas;

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, radius),
      Paint()..color = inactive ?? Colors.transparent,
    );
    final filled = (thumbCenter.dx - rect.left).clamp(0.0, rect.width);
    if (filled > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rect.left, rect.top, filled, rect.height),
          radius,
        ),
        Paint()..color = active ?? Colors.transparent,
      );
    }

    // 档位点：已过的点为轨道前景色，未到的点为描边色。
    if (divisions > 0 && isDiscrete) {
      final tickActive =
          ColorTween(
            begin: sliderTheme.disabledActiveTickMarkColor,
            end: sliderTheme.activeTickMarkColor,
          ).evaluate(enableAnimation) ??
          sliderTheme.activeTickMarkColor;
      final tickInactive =
          ColorTween(
            begin: sliderTheme.disabledInactiveTickMarkColor,
            end: sliderTheme.inactiveTickMarkColor,
          ).evaluate(enableAnimation) ??
          sliderTheme.inactiveTickMarkColor;
      for (var i = 0; i <= divisions; i++) {
        final dx = rect.left + rect.width * (i / divisions);
        canvas.drawCircle(
          Offset(dx, rect.center.dy),
          2,
          Paint()
            ..color =
                dx <= thumbCenter.dx
                    ? tickActive ?? Colors.transparent
                    : tickInactive ?? Colors.transparent,
        );
      }
    }
  }
}

/// 档位点已由轨道形状绘制，禁用 Slider 自带的刻度，避免两套坐标叠加。
class _EmptyTickMarkShape extends SliderTickMarkShape {
  const _EmptyTickMarkShape();

  @override
  Size getPreferredSize({
    required SliderThemeData sliderTheme,
    required bool isEnabled,
  }) => Size.zero;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    required bool isEnabled,
  }) {}
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.label,
    required this.text,
    this.count,
    this.providerId,
    this.balance,
    this.balanceAt,
  });

  final String label;
  final TextTheme text;
  final String? count;
  final String? providerId;
  final AccountBalance? balance;
  final DateTime? balanceAt;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
      child: Row(
        children: [
          if (providerId != null) ...[
            ProviderLogo(providerId: providerId, size: 18),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: text.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (balance != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: ProviderBalanceChip(
                balance: balance!,
                updatedAt: balanceAt,
              ),
            ),
          if (count != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                count!,
                style: text.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_cardRadius),
      child: Material(
        color: colors.surfaceContainerLowest,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Divider(
                    height: 1,
                    thickness: 1,
                    color: colors.outlineVariant,
                  ),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _DefaultRow extends StatelessWidget {
  const _DefaultRow({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_cardRadius),
      child: Material(
        color: colors.surfaceContainerLowest,
        child: _ModelSurface(
          selected: selected,
          radius: _cardRadius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    // 选中行本身已是 secondaryContainer，图标底改为轻覆盖层，
                    // 否则两块同色会糊在一起看不出图标容器。
                    color:
                        selected
                            ? colors.onSecondaryContainer.withValues(
                              alpha: 0.10,
                            )
                            : colors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.tune,
                    size: 20,
                    color:
                        selected
                            ? colors.onSecondaryContainer
                            : colors.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '跟随默认模型',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color:
                          selected
                              ? colors.onSecondaryContainer
                              : colors.onSurface,
                    ),
                  ),
                ),
                _CheckMark(selected: selected),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.model,
    required this.selected,
    required this.onTap,
    this.provider,
    this.favorited = false,
    this.onToggleFavorite,
  });

  final ModelDescriptor model;
  final bool selected;
  final VoidCallback? onTap;

  /// 收藏行跨服务商，需要显示来源；普通分组里为空，行内容保持原样。
  final ProviderEntry? provider;
  final bool favorited;
  final VoidCallback? onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final compact = onToggleFavorite != null;
    final rowColor = selected ? colors.onSecondaryContainer : colors.onSurface;
    final metaColor =
        selected
            ? colors.onSecondaryContainer.withValues(alpha: 0.7)
            : colors.onSurfaceVariant;

    return _ModelSurface(
      selected: selected,
      radius: _rowRadius,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            compact ? 6 : 10,
            compact ? 10 : 16,
            compact ? 6 : 10,
          ),
          child: Row(
            children: [
              if (provider != null) ...[
                ProviderLogo(providerId: provider!.id, size: 18),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: model.name ?? model.id,
                    children: [
                      if (provider != null)
                        TextSpan(
                          text: '  ${provider!.name}',
                          style: text.labelSmall?.copyWith(color: metaColor),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: rowColor,
                  ),
                ),
              ),
              _CapabilityIcons(model: model, selected: selected),
              if (onToggleFavorite != null)
                IconButton(
                  key: ValueKey('favorite-${provider?.id}-${model.id}'),
                  onPressed: onToggleFavorite,
                  tooltip: favorited ? '取消收藏' : '收藏',
                  iconSize: 20,
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  icon: Icon(
                    favorited ? Icons.star : Icons.star_border,
                    color: favorited ? colors.primary : metaColor,
                  ),
                ),
              _CheckMark(selected: selected),
            ],
          ),
        ),
      ),
    );
  }
}

/// 选中底色统一在这里做过渡，避免每行各写一套动画。
class _ModelSurface extends StatelessWidget {
  const _ModelSurface({
    required this.selected,
    required this.radius,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final double radius;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(radius);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected ? colors.secondaryContainer : Colors.transparent,
        borderRadius: borderRadius,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(borderRadius: borderRadius, onTap: onTap, child: child),
      ),
    );
  }
}

class _CheckMark extends StatelessWidget {
  const _CheckMark({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 22,
      height: 22,
      child: AnimatedScale(
        scale: selected ? 1 : 0.6,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutBack,
        child: AnimatedOpacity(
          opacity: selected ? 1 : 0,
          duration: const Duration(milliseconds: 160),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primary,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check, size: 14, color: colors.onPrimary),
          ),
        ),
      ),
    );
  }
}

class _CapabilityIcons extends StatelessWidget {
  const _CapabilityIcons({required this.model, required this.selected});

  final ModelDescriptor model;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color =
        selected
            ? colors.onSecondaryContainer.withValues(alpha: 0.75)
            : colors.onSurfaceVariant;
    final flags = <IconData>[
      if (model.supportsImages == true) Icons.image_outlined,
      if (model.supportsTools == true) Icons.build_outlined,
      if (model.supportsReasoning == true) Icons.auto_awesome_outlined,
    ];
    if (flags.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final icon in flags)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Icon(icon, size: 16, color: color),
          ),
      ],
    );
  }
}
