import 'dart:convert';

import '../../models/comfy_workflow.dart';

/// 字典解释只在这里进行，不猜测节点标题。模型工具和手动调用共用同一规则。
abstract final class WorkflowBinding {
  static const scalarTypes = {
    'prompt': String,
    'negativePrompt': String,
    'seed': int,
    'steps': int,
    'width': int,
    'height': int,
  };

  /// 此模式的尺寸在上传前作用于首图，不作为工作流节点标量。
  static bool sizesFirstImage(ComfyWorkflow preset) =>
      preset.bindings['imageSize'] is Map;
  static int sizeMultiple(ComfyWorkflow preset) =>
      (preset.bindings['imageSize'] as Map?)?['multiple'] as int? ?? 8;
  static Iterable<String> parameters(ComfyWorkflow preset) => {
    ...preset.bindings.keys.where(scalarTypes.containsKey),
    if (sizesFirstImage(preset)) ...['width', 'height'],
  };

  static num? _number(ComfyWorkflow preset, String key, Set<String> visited) {
    final raw = preset.bindings[key];
    if (raw is! Map) return null;
    dynamic value = _inputs(preset.workflow, raw)[raw['input']];
    while (value is List && value.length == 2 && value[0] is String) {
      final id = value[0] as String;
      if (!visited.add(id)) return null;
      final node = _node(preset.workflow, id);
      if (node['class_type'] != 'PrimitiveInt' || value[1] != 0) return null;
      value = (node['inputs'] as Map)['value'];
    }
    return value is num ? value : null;
  }

  static int? defaultDimension(ComfyWorkflow preset, String key) =>
      _number(preset, key, {})?.toInt();

  static Map<String, dynamic> _object(dynamic value, String label) {
    if (value is! Map<String, dynamic>) throw FormatException('$label 必须是对象');
    return value;
  }

  static Map<String, dynamic> _node(Map<String, dynamic> graph, dynamic id) {
    if (id is! String || graph[id] is! Map<String, dynamic>) {
      throw FormatException('绑定节点不存在：$id');
    }
    return graph[id] as Map<String, dynamic>;
  }

  static Map<String, dynamic> _inputs(Map<String, dynamic> graph, dynamic raw) {
    final binding = _object(raw, '输入绑定');
    final node = _node(graph, binding['nodeId']);
    if (binding['expectedClass'] != null &&
        binding['expectedClass'] != node['class_type']) {
      throw FormatException('节点 ${binding['nodeId']} 类型已改变');
    }
    final input = binding['input'];
    final inputs = node['inputs'] as Map<String, dynamic>;
    if (input is! String || !inputs.containsKey(input)) {
      throw FormatException('绑定输入不存在：${binding['nodeId']}.$input');
    }
    return inputs;
  }

  static int imageCount(ComfyWorkflow preset) {
    final images = preset.bindings['images'];
    if (images is List) return images.length;
    if (images is Map && images['maxCount'] is int)
      return images['maxCount'] as int;
    return 0;
  }

  static void validate(ComfyWorkflow preset) {
    final b = preset.bindings;
    if (b.keys.any(
      (k) =>
          !{...scalarTypes.keys, 'images', 'result', 'imageSize'}.contains(k),
    )) {
      throw const FormatException('绑定包含未知参数');
    }
    if (!b.containsKey('prompt') || !b.containsKey('result')) {
      throw const FormatException('请配置 prompt 和 result 绑定');
    }
    if (b.containsKey('imageSize')) {
      final size = _object(b['imageSize'], '图片尺寸配置');
      if (preset.type != ComfyWorkflowType.imageToImage ||
          size['multiple'] is! int ||
          size['multiple'] < 1 ||
          size['multiple'] > 256 ||
          b.containsKey('width') ||
          b.containsKey('height')) {
        throw const FormatException(
          'imageSize 仅用于首图决定画布的图生图预设；multiple 必须为 1～256，不能再绑定 width/height',
        );
      }
    }
    for (final key in scalarTypes.keys.where(b.containsKey)) {
      _inputs(preset.workflow, b[key]);
    }
    final addresses = [
      for (final key in scalarTypes.keys.where(b.containsKey))
        '${b[key]['nodeId']}.${b[key]['input']}',
    ];
    if (addresses.toSet().length != addresses.length)
      throw const FormatException('不同参数不能绑定到同一输入');
    final result = _object(b['result'], '结果绑定');
    _node(preset.workflow, result['nodeId']);
    if (result['field'] != 'images') {
      throw const FormatException('结果 field 必须是 images（保存/预览节点的图片文件列表）');
    }
    if (preset.type == ComfyWorkflowType.textToImage) {
      if (b.containsKey('images')) throw const FormatException('文生图不能配置图片输入');
    } else {
      final images = b['images'];
      if (images is List && images.isNotEmpty && images.length <= 16) {
        for (final binding in images) {
          _inputs(preset.workflow, binding);
          if (_node(preset.workflow, binding['nodeId'])['class_type'] !=
                  'LoadImage' ||
              binding['input'] != 'image') {
            throw const FormatException('固定图片入口必须绑定 LoadImage.image');
          }
        }
        final addresses =
            images.map((v) => '${v['nodeId']}.${v['input']}').toSet();
        if (addresses.length != images.length)
          throw const FormatException('图片入口不能重复');
      } else if (images is Map<String, dynamic>) {
        _node(preset.workflow, images['nodeId']);
        final loader = _node(preset.workflow, images['loaderNodeId']);
        if (loader['class_type'] != 'LoadImage' ||
            !(loader['inputs'] as Map).containsKey('image') ||
            images['inputPrefix'] is! String ||
            (images['inputPrefix'] as String).isEmpty ||
            images['maxCount'] is! int ||
            images['maxCount'] < 1 ||
            images['maxCount'] > 16) {
          throw const FormatException(
            '动态图片组需配置 LoadImage 模板、inputPrefix 和 1～16 的 maxCount',
          );
        }
        // 对 Qwen 的约定是完整字段名 images.image_1，点号不是对象路径。
        final targetInputs =
            _node(preset.workflow, images['nodeId'])['inputs'] as Map;
        if (!targetInputs.keys.any(
          (k) => k.toString().startsWith(images['inputPrefix'] as String),
        )) {
          throw const FormatException('动态图片前缀未匹配任何现有输入');
        }
      } else {
        throw const FormatException('图生图必须配置 images 列表或动态图片组');
      }
    }
    // 使用占位值构图，检查依赖、环和输入是否确实到达结果。
    prepare(
      preset,
      prompt: 'validate',
      images: List.filled(imageCount(preset), 'validate.png'),
      check: false,
    );
  }

  static Map<String, dynamic> prepare(
    ComfyWorkflow preset, {
    required String prompt,
    List<String> images = const [],
    Map<String, dynamic> parameters = const {},
    bool check = true,
  }) {
    if (check) validate(preset);
    if (prompt.trim().isEmpty) throw const FormatException('提示词不能为空');
    final graph =
        jsonDecode(jsonEncode(preset.workflow)) as Map<String, dynamic>;
    final b = preset.bindings;
    final values = {'prompt': prompt, ...parameters};
    for (final entry in values.entries) {
      final expected = scalarTypes[entry.key];
      if (entry.key == 'prompt' && parameters.containsKey('prompt') ||
          expected == null ||
          !(b.containsKey(entry.key) ||
              sizesFirstImage(preset) &&
                  {'width', 'height'}.contains(entry.key))) {
        throw FormatException('预设未绑定参数：${entry.key}');
      }
      if ((expected == String && entry.value is! String) ||
          (expected == int && entry.value is! int))
        throw FormatException('${entry.key} 参数类型错误');
      if (entry.value is int &&
          (entry.value < (entry.key == 'seed' ? 0 : 1) ||
              entry.value > 0x7fffffffffffffff)) {
        throw FormatException('${entry.key} 超出范围');
      }
      if (b.containsKey(entry.key)) {
        _inputs(graph, b[entry.key])[b[entry.key]['input'] as String] =
            entry.value;
      }
    }
    final requiredNodes = <String>[
      for (final key in scalarTypes.keys.where(b.containsKey))
        b[key]['nodeId'] as String,
    ];
    if (preset.type == ComfyWorkflowType.textToImage && images.isNotEmpty)
      throw const FormatException('文生图不接受图片');
    if (preset.type == ComfyWorkflowType.imageToImage) {
      final bindings = b['images'];
      if (images.isEmpty ||
          images.length > imageCount(preset) ||
          bindings is List && images.length != bindings.length) {
        throw const FormatException('图片数量与预设入口不匹配');
      }
      if (bindings is List) {
        for (var i = 0; i < images.length; i++) {
          _inputs(graph, bindings[i])[bindings[i]['input'] as String] =
              images[i];
          requiredNodes.add(bindings[i]['nodeId'] as String);
        }
      } else {
        final group = bindings as Map<String, dynamic>;
        final inputs =
            _node(graph, group['nodeId'])['inputs'] as Map<String, dynamic>;
        final prefix = group['inputPrefix'] as String;
        inputs.removeWhere((key, _) => key.startsWith(prefix));
        final template = jsonEncode(_node(graph, group['loaderNodeId']));
        for (var i = 0; i < images.length; i++) {
          var id =
              i == 0
                  ? group['loaderNodeId'] as String
                  : '${group['loaderNodeId']}_input_$i';
          if (i > 0) {
            while (graph.containsKey(id)) {
              id = '${id}_';
            }
          }
          final loader = jsonDecode(template) as Map<String, dynamic>;
          (loader['inputs'] as Map)['image'] = images[i];
          graph[id] = loader;
          inputs['$prefix${i + 1}'] = [id, 0];
          requiredNodes.add(id);
        }
      }
    }
    final resultId = b['result']['nodeId'] as String;
    final visited = <String>{};
    final visiting = <String>{};
    void visit(String id) {
      if (visiting.contains(id)) throw const FormatException('工作流存在循环引用');
      if (visited.contains(id)) return;
      visiting.add(id);
      for (final value in (_node(graph, id)['inputs'] as Map).values) {
        if (value is List &&
            value.length == 2 &&
            value[0] is String &&
            value[1] is int) {
          if (value[1] < 0) throw const FormatException('输出端口序号不能为负数');
          visit(value[0] as String);
        }
      }
      visiting.remove(id);
      visited.add(id);
    }

    visit(resultId);
    if (requiredNodes.any((id) => !visited.contains(id)))
      throw const FormatException('提示词或图片输入没有连接到所选结果节点');
    graph.removeWhere((id, _) => !visited.contains(id));
    return graph;
  }
}
