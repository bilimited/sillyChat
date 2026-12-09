import 'package:material_ui/material_ui.dart';
import 'package:flutter_example/chat-app/models/api_model.dart';
import 'package:flutter_example/chat-app/pages/other/api_edit.dart';
import 'package:flutter_example/chat-app/pages/other/api_selector.dart';
import 'package:flutter_example/chat-app/providers/vault_setting_controller.dart';
import 'package:flutter_example/chat-app/utils/PackageValue.dart';
import 'package:flutter_example/chat-app/utils/customNav.dart';
import 'package:flutter_example/chat-app/widgets/other/compressed_message.dart';
import 'package:get/get.dart';
import '../../utils/entitys/RequestOptions.dart';

class RequestOptionsEditor extends StatefulWidget {
  final LLMRequestOptions options;
  final ValueChanged<LLMRequestOptions> onChanged;

  const RequestOptionsEditor({
    Key? key,
    required this.options,
    required this.onChanged,
  }) : super(key: key);

  @override
  State<RequestOptionsEditor> createState() => _RequestOptionsEditorState();
}

class _RequestOptionsEditorState extends State<RequestOptionsEditor> {
  late final TextEditingController _maxTokensController;
  late final TextEditingController _maxHistoryLengthController;
  late final TextEditingController _seedController;
  final VaultSettingController vaultSettingController = Get.find();

  @override
  void initState() {
    super.initState();
    _maxTokensController =
        TextEditingController(text: widget.options.maxTokens.toString());
    _maxHistoryLengthController =
        TextEditingController(text: widget.options.maxHistoryLength.toString());
    _seedController =
        TextEditingController(text: widget.options.seed.toString());
  }

  @override
  void dispose() {
    _maxTokensController.dispose();
    _maxHistoryLengthController.dispose();
    _seedController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildApiSelector(),
        _buildDropdown(
          label: '推理深度 (Reasoning Effort)',
          value: widget.options.thinkEffort,
          items: ThinkEffort.values,
          itemLabel: (e) {
            switch (e) {
              case ThinkEffort.disabled:
                return '关闭';
              case ThinkEffort.low:
                return '低 (Low)';
              case ThinkEffort.medium:
                return '中 (Medium)';
              case ThinkEffort.high:
                return '高 (High)';
              case ThinkEffort.xhigh:
                return '极高 (X-High)';
            }
          },
          onChanged: (value) {
            widget.onChanged(widget.options.copyWith(thinkEffort: value));
          },
        ),
        Divider(
          height: 16,
        ),
        _buildSlider(
          label: '温度 (Temperature)',
          value: widget.options.temperature,
          max: 2.0,
          onChanged: (value) =>
              widget.onChanged(widget.options.copyWith(temperature: value)),
        ),
        _buildSlider(
          label: '核采样 (Top P)',
          value: widget.options.topP,
          onChanged: (value) =>
              widget.onChanged(widget.options.copyWith(topP: value)),
        ),
        _buildSlider(
          label: '话题新鲜度惩罚 (Presence Penalty)',
          value: widget.options.presencePenalty,
          min: -1.0,
          max: 2.0,
          onChanged: (value) =>
              widget.onChanged(widget.options.copyWith(presencePenalty: value)),
        ),
        _buildSlider(
          label: '词频惩罚 (Frequency Penalty)',
          value: widget.options.frequencyPenalty,
          min: -1.0,
          max: 2.0,
          onChanged: (value) => widget
              .onChanged(widget.options.copyWith(frequencyPenalty: value)),
        ),
        _buildNumberInput(
          label: 'Token上限',
          controller: _maxTokensController,
          onChanged: (value) {
            final intValue = int.tryParse(value);
            if (intValue != null) {
              widget.onChanged(widget.options.copyWith(maxTokens: intValue));
            }
          },
        ),
        _buildNumberInput(
          label: '历史消息长度上限',
          controller: _maxHistoryLengthController,
          onChanged: (value) {
            final intValue = int.tryParse(value);
            if (intValue != null) {
              widget.onChanged(
                  widget.options.copyWith(maxHistoryLength: intValue));
            }
          },
        ),
        _buildCheckbox(
          label: '启用流式响应',
          value: widget.options.isStreaming,
          onChanged: (value) {
            widget.onChanged(widget.options.copyWith(isStreaming: value));
          },
        ),
        _buildCheckbox(
          label: '是否删除思考消息',
          value: widget.options.isDeleteThinking,
          onChanged: (value) {
            widget.onChanged(widget.options.copyWith(isDeleteThinking: value));
          },
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 保留原始复选框功能
            _buildCheckbox(
              label: '是否合并消息列表',
              value: widget.options.isMergeMessageList,
              onChanged: (value) {
                widget.onChanged(
                    widget.options.copyWith(isMergeMessageList: value));
              },
            ),
            // 新增信息图标按钮
            IconButton(
                onPressed: () {
                  customNavigate(
                      ChatCompressionSettingsPage(
                        settings_: widget.options.chatCompressionSettings,
                        onChanged: (settings) {
                          widget.onChanged(widget.options
                              .copyWith(chatCompressionSettings: settings));
                        },
                      ),
                      context: context);
                },
                icon: Icon(Icons.edit)),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildSlider({
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
    double min = 0.0,
    double max = 1.0,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          Row(
            children: [
              Expanded(
                child: Slider(
                  value: value,
                  min: min,
                  max: max,
                  divisions: ((max - min) / 0.05).round(),
                  onChanged: onChanged,
                ),
              ),
              SizedBox(width: 50, child: Text(value.toStringAsFixed(2))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNumberInput({
    required String label,
    required TextEditingController controller,
    required ValueChanged<String> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            onChanged: onChanged,
            decoration: InputDecoration(
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildApiSelector() {
    return ListTile(
      leading: Icon(Icons.smart_toy_outlined),
      title: Text("选择模型"),
      subtitle: Text(widget.options.modelName ?? "留空使用全局默认模型"),
      trailing: IconButton(onPressed: (){
        widget.onChanged(widget.options
              .copyWith(apiId: -1,modelName: PackageValue(null)));
      }, icon: Icon(Icons.cancel))  ,
      onTap: () async {
        ModelSelectionResult? result = await customNavigate(
            ApiModelSelectionPage(
              apiList: VaultSettingController.of().apis.value,
            ),
            context: context);
        if (result != null) {
          // VaultSettingController.of().defaultApiId.value = result.api.id;
          // VaultSettingController.of().defaultModelName.value = result.modelName;
          widget.onChanged(widget.options
              .copyWith(apiId: result.api.id, modelName: PackageValue(result.modelName)));
        }
      },
    );
  }

  Widget _buildCheckbox({
    required String label,
    required bool value,
    required ValueChanged<bool?> onChanged,
  }) {
    return Row(
      children: [
        Checkbox(
          value: value,
          onChanged: onChanged,
        ),
        Text(label),
      ],
    );
  }

  Widget _buildDropdown<T>({
    required String label,
    required T value,
    required List<T> items,
    required String Function(T) itemLabel,
    required ValueChanged<T?> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          DropdownButton<T>(
            value: value,
            isExpanded: true,
            items: items.map((e) {
              return DropdownMenuItem<T>(
                value: e,
                child: Text(itemLabel(e)),
              );
            }).toList(),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
