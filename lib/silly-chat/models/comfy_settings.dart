import 'comfy_workflow.dart';

class ComfySettings {
  ComfySettings({
    String baseUrl = '',
    this.maxImagePixels = defaultMaxImagePixels,
    this.textToImageWorkflowId = ComfyWorkflow.defaultTextToImageId,
    this.imageToImageWorkflowId = ComfyWorkflow.defaultImageToImageId,
  }) : baseUrl = normalizeBaseUrl(baseUrl) {
    if (maxImagePixels < minImagePixels || maxImagePixels > maxPixelsLimit) {
      throw const FormatException('图片像素上限必须在 512²～4096² 之间');
    }
    if (textToImageWorkflowId.trim().isEmpty ||
        imageToImageWorkflowId.trim().isEmpty) {
      throw const FormatException('默认工作流 ID 不能为空');
    }
  }

  static const defaultMaxImagePixels = 1024 * 1024;
  static const minImagePixels = 512 * 512;
  static const maxPixelsLimit = 4096 * 4096;
  final int maxImagePixels;
  final String textToImageWorkflowId;
  final String imageToImageWorkflowId;

  String workflowIdFor(ComfyWorkflowType type) => switch (type) {
    ComfyWorkflowType.textToImage => textToImageWorkflowId,
    ComfyWorkflowType.imageToImage => imageToImageWorkflowId,
  };

  ComfySettings copyWith({String? baseUrl}) => ComfySettings(
    baseUrl: baseUrl ?? this.baseUrl,
    maxImagePixels: maxImagePixels,
    textToImageWorkflowId: textToImageWorkflowId,
    imageToImageWorkflowId: imageToImageWorkflowId,
  );

  /// 空字符串表示尚未配置；允许反向代理的路径前缀。
  final String baseUrl;

  static String normalizeBaseUrl(String value) {
    final text = value.trim();
    if (text.isEmpty) return '';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('请输入有效的 HTTP/HTTPS 服务地址，不包含账号、查询参数或片段');
    }
    return text.replaceFirst(RegExp(r'/+$'), '');
  }

  factory ComfySettings.fromJson(Map<String, dynamic> json) => ComfySettings(
    baseUrl: json['baseUrl'] as String,
    maxImagePixels: json['maxImagePixels'] as int,
    textToImageWorkflowId: json['textToImageWorkflowId'] as String,
    imageToImageWorkflowId: json['imageToImageWorkflowId'] as String,
  );

  Map<String, dynamic> toJson() => {
    'baseUrl': baseUrl,
    'maxImagePixels': maxImagePixels,
    'textToImageWorkflowId': textToImageWorkflowId,
    'imageToImageWorkflowId': imageToImageWorkflowId,
  };
}
