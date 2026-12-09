import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../notifiers/provider_notifier.dart';
import '../../widgets/provider_logo.dart';
import 'provider_detail_page.dart';
import 'provider_editor_dialog.dart';

class ProviderListPage extends ConsumerWidget {
  const ProviderListPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(providersProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('API 服务商')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('add-provider'),
        icon: const Icon(Icons.add),
        label: const Text('自定义服务商'),
        onPressed: () async {
          final id = await showDialog<String>(
            context: context,
            barrierDismissible: false,
            builder: (_) => const ProviderEditorDialog(),
          );
          if (context.mounted && id != null)
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => ProviderDetailPage(id: id)),
            );
        },
      ),
      body: providers.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error:
            (_, __) => Center(
              child: TextButton(
                onPressed: () => ref.invalidate(providersProvider),
                child: const Text('服务商读取失败，重试'),
              ),
            ),
        data:
            (value) => ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              children: [
                if (value.issues.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('部分服务商文件无法读取，原文件已保留。'),
                  ),
                for (final builtin in [true, false]) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Text(
                      builtin ? '预装服务商' : '自定义服务商',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  for (final entry in value.items.where(
                    (entry) => entry.profile.isBuiltin == builtin,
                  ))
                    Card(
                      child: ListTile(
                        key: ValueKey('provider-${entry.id}'),
                        isThreeLine: true,
                        leading: ProviderLogo(providerId: entry.id),
                        title: Text(entry.name),
                        subtitle: Text(
                          '${entry.hasKey ? '已配置 Key' : '未配置 Key'} · ${entry.models.length} 个模型\n${entry.issue ?? entry.profile.baseUrl}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap:
                            () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder:
                                    (_) => ProviderDetailPage(id: entry.id),
                              ),
                            ),
                      ),
                    ),
                ],
              ],
            ),
      ),
    );
  }
}
