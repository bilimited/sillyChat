/// 工具层的失败类型，统一转换为不含路径和内部细节的错误结果。
class ToolDenied implements Exception {
  const ToolDenied([this.message = '此助手无权使用该工具']);
  final String message;
}

class ToolCancelled implements Exception {
  const ToolCancelled();
}

class ToolNotFound implements Exception {
  const ToolNotFound(this.message);
  final String message;
}

/// 业务性拒绝，例如目标仍被引用；code 直接作为错误码返回给模型。
class ToolFailure implements Exception {
  const ToolFailure(this.code, this.message);
  final String code;
  final String message;
}

Map<String, dynamic> toolError(
  String code,
  String message, [
  Map<String, dynamic> extra = const {},
]) => {
  'ok': false,
  'error': {'code': code, 'message': message},
  ...extra,
};
