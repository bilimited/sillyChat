import 'package:material_ui/material_ui.dart';

import '../api/api.dart' show AccountBalance;

/// 币种符号；未知币种原样显示代码，避免把金额误标成人民币。
String _symbol(String currency) => switch (currency.toUpperCase()) {
  'CNY' || 'RMB' => '¥',
  'USD' => r'$',
  _ => '$currency ',
};

/// 多币种用「 · 」连接；没有余额记录时返回短横线。
String balanceText(AccountBalance? balance) {
  if (balance == null || balance.entries.isEmpty) return '—';
  return balance.entries
      .map((entry) => '${_symbol(entry.currency)}${entry.total}')
      .join(' · ');
}

/// 余额胶囊：不可用时改用错误色，提示需要充值。
class ProviderBalanceChip extends StatelessWidget {
  const ProviderBalanceChip({super.key, required this.balance, this.updatedAt});

  final AccountBalance balance;
  final DateTime? updatedAt;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final time = updatedAt?.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final hint =
        time == null
            ? null
            : '更新于 ${localizations.formatShortDate(time)} '
                '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(time))}';
    final label = balanceText(balance);
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(7),
      ),
      child: ConstrainedBox(
        // 多币种时也只在标题行占固定宽度，避免把服务商名称挤到换行。
        constraints: const BoxConstraints(maxWidth: 132),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.labelSmall?.copyWith(
            color: balance.available ? colors.onSurfaceVariant : colors.error,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
    return hint == null ? chip : Tooltip(message: hint, child: chip);
  }
}
