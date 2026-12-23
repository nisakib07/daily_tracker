import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/amount_input.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../data/money_repository.dart';
import '../../shared/theme/app_theme.dart';
import '../../models/money_models.dart';
import '../../shared/widgets/app_dialogs.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'account_types.dart';

/// What the account form did before it closed.
enum AccountEditResult { saved, archived, restored }

/// Opens the account form. [isOnlyActiveAccount] stops the last account in
/// use from being archived. Null when it was closed without a change.
Future<AccountEditResult?> showAccountEditSheet({
  required BuildContext context,
  required AccountBalance accountBalance,
  bool isOnlyActiveAccount = false,
  MoneyDataSource? dataSource,
}) async {
  // Object: closing pops false, as the other forms do.
  final result = await Navigator.of(context).push<Object?>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => AccountEditSheet(
        accountBalance: accountBalance,
        isOnlyActiveAccount: isOnlyActiveAccount,
        dataSource: dataSource,
      ),
    ),
  );
  return result is AccountEditResult ? result : null;
}

class AccountEditSheet extends StatefulWidget {
  const AccountEditSheet({
    super.key,
    required this.accountBalance,
    this.isOnlyActiveAccount = false,
    this.dataSource,
  });

  final AccountBalance accountBalance;
  final bool isOnlyActiveAccount;
  final MoneyDataSource? dataSource;

  @override
  State<AccountEditSheet> createState() => _AccountEditSheetState();
}

class _AccountEditSheetState extends State<AccountEditSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  bool _addMoney = true;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.accountBalance.account.name;
    _amountController.addListener(_onAmountChanged);
  }

  @override
  void dispose() {
    _amountController.removeListener(_onAmountChanged);
    _nameController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _onAmountChanged() {
    setState(() {});
  }

  bool _hasUnsavedChanges() {
    return _nameController.text != widget.accountBalance.account.name ||
        _amountController.text.trim().isNotEmpty ||
        _noteController.text.trim().isNotEmpty;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .updateAccount(
            accountId: widget.accountBalance.account.id,
            name: _nameController.text,
            adjustmentAmount: _adjustmentAmount,
            addMoney: _addMoney,
            note: _noteController.text,
          );

      if (mounted) Navigator.of(context).pop(AccountEditResult.saved);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = 'Could not save account. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Account get _account => widget.accountBalance.account;

  /// Archiving needs an empty account, so no money disappears from view.
  bool get _hasMoney => widget.accountBalance.balance.abs() >= 0.005;

  /// Why it can't be archived now; null when it can (or it's archived).
  String? get _archiveBlockedReason {
    if (_account.archived) return null;
    if (widget.isOnlyActiveAccount) {
      return "This is the only account you use, so it can't be archived. "
          'Add another account first.';
    }
    if (_hasMoney) {
      return 'Bring its balance to \u09F30 first: transfer the money to '
          'another account, or remove it with a balance adjustment above.';
    }
    return null;
  }

  Future<void> _setArchived(bool archived) async {
    if (archived) {
      final confirmed = await showAppDestructiveConfirmation(
        context: context,
        title: 'Archive ${_account.name}?',
        message:
            "It'll be hidden from the dashboard and from new entries. Its "
            'past transactions stay, and you can restore it from Archived '
            'accounts.',
        confirmLabel: 'Archive',
        icon: Icons.archive_outlined,
      );
      if (!confirmed || !mounted) return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .setAccountArchived(accountId: _account.id, archived: archived);

      if (mounted) {
        Navigator.of(context).pop(
          archived ? AccountEditResult.archived : AccountEditResult.restored,
        );
      }
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      final action = archived ? 'archive' : 'restore';
      setState(
        () => _error =
            'Could not $action account. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  double get _adjustmentAmount {
    return parseAmount(_amountController.text) ?? 0;
  }

  double get _previewBalance {
    final direction = _addMoney ? 1 : -1;
    return widget.accountBalance.balance + (_adjustmentAmount * direction);
  }

  Color get _accountColor => accountTypeColor(_account.type);

  IconData get _accountIcon => accountTypeIcon(_account.type);

  @override
  Widget build(BuildContext context) {
    return AppFormPage(
      title: 'Edit Account',
      accent: _accountColor,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      child: Form(
        key: _formKey,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: appFormContentPadding(context),
                child: Column(
                  children: [
                    AppFormHeader(
                      title: 'Edit Account',
                      subtitle:
                          'Current balance ${formatMoney(widget.accountBalance.balance)}',
                      icon: _accountIcon,
                      color: _accountColor,
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      controller: _nameController,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Account name',
                        prefixIcon: Icon(Icons.edit_outlined),
                      ),
                      validator: (value) {
                        if ((value ?? '').trim().isEmpty) {
                          return 'Enter an account name';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.balance, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Balance Adjustment',
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w900),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            expandedInsets: EdgeInsets.zero,
                            selected: {_addMoney},
                            onSelectionChanged: (selection) {
                              setState(() => _addMoney = selection.first);
                            },
                            segments: const [
                              ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.south_west),
                                label: Text('Add'),
                              ),
                              ButtonSegment<bool>(
                                value: false,
                                icon: Icon(Icons.north_east),
                                label: Text('Remove'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _amountController,
                            builder: (context, value, _) {
                              return Column(
                                children: [
                                  TextFormField(
                                    controller: _amountController,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    textInputAction: TextInputAction.next,
                                    decoration: const InputDecoration(
                                      labelText: 'Amount',
                                      hintText: 'Optional',
                                      prefixText: '\u09F3 ',
                                      prefixIcon: Icon(Icons.payments_outlined),
                                    ),
                                    validator: (value) => validateAmount(
                                      value,
                                      required: false,
                                      allowZero: true,
                                    ),
                                  ),
                                  if (_adjustmentAmount > 0) ...[
                                    const SizedBox(height: 10),
                                    _PreviewBalance(
                                      balance: _previewBalance,
                                      addMoney: _addMoney,
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    if (_adjustmentAmount > 0) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _noteController,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: 'Adjustment note',
                          hintText: 'Optional',
                          prefixIcon: Icon(Icons.notes),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    _ArchiveSection(
                      archived: _account.archived,
                      blockedReason: _archiveBlockedReason,
                      onPressed: _isSaving
                          ? null
                          : () => _setArchived(!_account.archived),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      AppInlineNotice(
                        icon: Icons.error_outline,
                        message: _error!,
                        color: AppTheme.neonRose,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            AppFormActionBar(
              accent: _accountColor,
              saveLabel: 'Save Changes',
              isSaving: _isSaving,
              onCancel: () => Navigator.of(context).maybePop(false),
              onSave: _save,
            ),
          ],
        ),
      ),
    );
  }
}

/// Archive (or, for an archived account, restore), saying what it does.
class _ArchiveSection extends StatelessWidget {
  const _ArchiveSection({
    required this.archived,
    required this.blockedReason,
    required this.onPressed,
  });

  final bool archived;

  /// Why it can't be archived now; null when it can.
  final String? blockedReason;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = archived ? AppTheme.neonEmerald : AppTheme.neonRose;
    final icon = archived ? Icons.unarchive_outlined : Icons.archive_outlined;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  archived ? 'Archived' : 'Archive',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            archived
                ? 'Restore it to show it on the dashboard and use it again.'
                : 'Stopped using it? Archived accounts are hidden from the '
                      'dashboard and new entries. Their history stays, and '
                      'you can restore them any time.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (blockedReason != null) ...[
            const SizedBox(height: 8),
            Text(
              blockedReason!,
              key: const ValueKey('archive-blocked-reason'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppTheme.neonAmber,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('account-archive-button'),
            style: OutlinedButton.styleFrom(
              foregroundColor: color,
              side: BorderSide(color: color.withValues(alpha: 0.5)),
              minimumSize: const Size(0, 44),
            ),
            onPressed: blockedReason == null ? onPressed : null,
            icon: Icon(icon),
            label: Text(archived ? 'Restore Account' : 'Archive Account'),
          ),
        ],
      ),
    );
  }
}

class _PreviewBalance extends StatelessWidget {
  const _PreviewBalance({required this.balance, required this.addMoney});

  final double balance;
  final bool addMoney;

  @override
  Widget build(BuildContext context) {
    final color = addMoney ? AppTheme.neonEmerald : AppTheme.neonRose;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(addMoney ? Icons.south_west : Icons.north_east, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'New balance',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Flexible(
            child: Text(
              formatMoney(balance),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
