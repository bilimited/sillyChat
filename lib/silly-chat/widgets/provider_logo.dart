import 'package:material_ui/material_ui.dart';

/// 服务商 Logo 按固定路径约定引用：`assets/provider_logos/<服务商 ID>.png`。
///
/// 预装服务商 ID 形如 `builtin_deepseek`，去掉 `builtin_` 前缀后即为文件名；
/// 自定义服务商没有对应资源时显示占位图标，不影响列表与选择流程。
class ProviderLogo extends StatelessWidget {
  const ProviderLogo({super.key, this.providerId, this.size = 40});

  /// 为空表示没有可用服务商（例如尚未选择模型）。
  final String? providerId;
  final double size;

  /// 固定资源目录，新增预装服务商时只需按 ID 放入同名 PNG。
  static const folder = 'assets/provider_logos';

  /// 由服务商 ID 推导 Logo 资源路径；不合法或自定义 ID 返回 null。
  static String? assetPath(String providerId) {
    final name =
        providerId.startsWith('builtin_')
            ? providerId.substring('builtin_'.length)
            : providerId;
    if (name.isEmpty || !RegExp(r'^[a-z0-9_-]+$').hasMatch(name)) return null;
    return '$folder/$name.png';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(size * 0.22);
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: radius,
      ),
      child: Icon(
        Icons.hub_outlined,
        size: size * 0.5,
        color: colors.onSurfaceVariant,
      ),
    );
    final path = providerId == null ? null : assetPath(providerId!);
    if (path == null) return placeholder;
    return ClipRRect(
      borderRadius: radius,
      child: Image.asset(
        path,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => placeholder,
      ),
    );
  }
}
