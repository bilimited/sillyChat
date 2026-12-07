/// 工具参数统一在这里校验：未知字段直接拒绝，缺省值由各工具决定。
class ToolArgs {
  const ToolArgs(this.values);
  final Map<String, dynamic> values;

  void allow(Set<String> keys) {
    for (final key in values.keys) {
      if (!keys.contains(key)) throw FormatException('包含未知参数: $key');
    }
  }

  String? string(String key) {
    final value = values[key];
    if (value == null) return null;
    if (value is! String) throw FormatException('$key 必须是字符串');
    return value;
  }

  String required(String key) {
    final value = string(key);
    if (value == null || value.trim().isEmpty) {
      throw FormatException('缺少 $key');
    }
    return value;
  }

  int integer(String key, int fallback, int minimum, int maximum) {
    if (!values.containsKey(key)) return fallback;
    final value = values[key];
    if (value is! int || value < minimum || value > maximum) {
      throw FormatException('$key 超出允许范围');
    }
    return value;
  }

  bool? boolean(String key) {
    final value = values[key];
    if (value == null) return null;
    if (value is! bool) throw FormatException('$key 必须是布尔值');
    return value;
  }

  List<String>? strings(String key) {
    final value = values[key];
    if (value == null) return null;
    if (value is! List) throw FormatException('$key 必须是字符串数组');
    final result = <String>[];
    for (final item in value) {
      if (item is! String || item.trim().isEmpty) {
        throw FormatException('$key 必须是字符串数组');
      }
      result.add(item);
    }
    if (result.toSet().length != result.length) {
      throw FormatException('$key 不能包含重复值');
    }
    return result;
  }

  Map<String, dynamic>? object(String key) {
    final value = values[key];
    if (value == null) return null;
    if (value is! Map<String, dynamic>) throw FormatException('$key 必须是对象');
    return value;
  }

  List<Map<String, dynamic>>? objects(String key) {
    final value = values[key];
    if (value == null) return null;
    if (value is! List) throw FormatException('$key 必须是对象数组');
    return [
      for (final item in value)
        if (item is Map<String, dynamic>)
          item
        else
          throw FormatException('$key 的元素必须是对象'),
    ];
  }

  String? revision(String key, {bool required = false}) {
    final value = string(key);
    if (value == null) {
      if (required) throw FormatException('缺少 $key；请先读取最新内容');
      return null;
    }
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(value)) {
      throw FormatException('$key 无效');
    }
    return value;
  }
}
