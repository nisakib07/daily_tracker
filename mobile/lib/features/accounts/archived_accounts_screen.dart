import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../data/money_repository.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'account_types.dart';

/// Lists the archived [accounts], each with a Restore button.
/// [onRestored] runs after each one is restored.
Future<void> showArchivedAccountsScreen({
  required BuildContext context,
  required List<AccountBalance> accounts,
  required ValueChanged<AccountBalance> onRestored,
  MoneyDataSource? dataSource,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => ArchivedAccountsScreen(
        accounts: accounts,
        onRestored: onRestored,
        dataSource: dataSource,
      ),
    ),
  );
}

class ArchivedAccountsScreen extends StatefulWidget {
  const ArchivedAccountsScreen({
    super.key,
    required this.accounts,
    this.onRestored,
    this.dataSource,
  });

  final List<AccountBalance> accounts;
  final ValueChanged<AccountBalance>? onRestored;
  final MoneyDataSource? dataSource;

  @override
  State<ArchivedAccountsScreen> createState() => _ArchivedAccountsScreenState();
}

class _ArchivedAccountsScreenState extends State<ArchivedAccountsScreen> {
  late final List<AccountBalance> _accounts = [...widget.accounts];
  String? _restoringId;
  String? _error;

  Future<void> _restore(AccountBalance item) async {
    setState(() {
      _restoringId = item.account.id;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .setAccountArchived(accountId: item.account.id, archived: false);
      if (!mounted) return;
      setState(() => _accounts.remove(item));
      widget.onRestored?.call(item);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error =
            'Could not restore ${item.account.name}. '
            '${friendlyErrorMessage(error)}';
      });
    } finally {
      if (mounted) setState(() => _restoringId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final horizontal = MediaQuery.sizeOf(context).width < 360 ? 12.0 : 20.0;

    return Scaffold(
      appBar: AppBar(title: const Text('Archived accounts')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 24),
              children: [
                Text(
                  'Archived accounts are hidden from the dashboard and new '
                  'entries. Their past transactions are still in History.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                if (_error != null) ...[
                  AppInlineNotice(
                    icon: Icons.error_outline,
                    message: _error!,
                    color: context.palette.rose,
                  ),
                  const SizedBox(height: 12),
                ],
                if (_accounts.isEmpty)
                  const AppEmptyState(
                    icon: Icons.archive_outlined,
                    title: 'No archived accounts',
                    message: 'Accounts you archive will be listed here.',
                    compact: true,
                  )
                else
                  for (final item in _accounts) ...[
                    _ArchivedAccountTile(
                      item: item,
                      restoring: _restoringId == item.account.id,
                      onRestore: _restoringId == null
                          ? () => _restore(item)
                          : null,
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ArchivedAccountTile extends StatelessWidget {
  const _ArchivedAccountTile({
    required this.item,
    required this.restoring,
    required this.onRestore,
  });

  final AccountBalance item;
  final bool restoring;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final account = item.account;
    final color = accountTypeColor(account.type, context.palette);
    final archivedAt = account.archivedAt;

    return Container(
      key: ValueKey('archived-account-${account.id}'),
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(accountTypeIcon(account.type), color: color, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  [
                    accountTypeLabel(account.type),
                    if (archivedAt != null)
                      'archived ${formatShortDate(archivedAt)}',
                    formatMoney(item.balance),
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            key: ValueKey('restore-account-${account.id}'),
            onPressed: onRestore,
            icon: restoring
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.unarchive_outlined),
            label: const Text('Restore'),
          ),
        ],
      ),
    );
  }
}
