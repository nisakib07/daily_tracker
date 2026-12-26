import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/amount_input.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../data/money_repository.dart';
import '../../data/reconcile.dart';
import '../../shared/theme/app_theme.dart';
import '../../models/money_models.dart';
import '../../shared/widgets/app_dialogs.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'account_types.dart';

/// What the account form did before it closed.
enum AccountEditResult {
  saved,
  archived,
  restored,

  /// The difference from the real balance was saved as an adjustment.
  reconciled,

  /// The real balance typed was already the app's: nothing was saved.
  alreadyMatched,
}

/// Opens the account form. [isOnlyActiveAccount] stops the last account in
/// use from being archived. Null when it was closed without a change.
///
/// [snapshots] (the dashboard's data as it changes, changes waiting to sync
/// included) keeps the balance shown here current, so a real balance is
/// compared with the balance the app shows now, not when the form opened.
/// [lastReconciledAt] is when the account was last reconciled.
/// [startReconciling] opens it ready to type the real balance.
Future<AccountEditResult?> showAccountEditSheet({
  required BuildContext context,
  required AccountBalance accountBalance,
  bool isOnlyActiveAccount = false,
  MoneyDataSource? dataSource,
  Stream<DashboardSnapshot>? snapshots,
  DateTime? lastReconciledAt,
  bool startReconciling = false,
}) async {
  // Object: closing pops false, as the other forms do.
  final result = await Navigator.of(context).push<Object?>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => AccountEditSheet(
        accountBalance: accountBalance,
        isOnlyActiveAccount: isOnlyActiveAccount,
        dataSource: dataSource,
        snapshots: snapshots,
        lastReconciledAt: lastReconciledAt,
        startReconciling: startReconciling,
      ),
    ),
  );
  return result is AccountEditResult ? result : null;
}

/// What the Balance Adjustment section does: match the real balance
/// (reconcile), or add or remove an amount.
enum _AdjustMode { match, add, remove }

class AccountEditSheet extends StatefulWidget {
  const AccountEditSheet({
    super.key,
    required this.accountBalance,
    this.isOnlyActiveAccount = false,
    this.dataSource,
    this.snapshots,
    this.lastReconciledAt,
    this.startReconciling = false,
  });

  final AccountBalance accountBalance;
  final bool isOnlyActiveAccount;
  final MoneyDataSource? dataSource;
  final Stream<DashboardSnapshot>? snapshots;
  final DateTime? lastReconciledAt;
  final bool startReconciling;

  @override
  State<AccountEditSheet> createState() => _AccountEditSheetState();
}

class _AccountEditSheetState extends State<AccountEditSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _realBalanceController = TextEditingController();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  _AdjustMode _mode = _AdjustMode.match;
  bool _isSaving = false;
  bool _closing = false;
  String? _error;

  /// The balance the app shows now (kept current by widget.snapshots).
  late double _appBalance = widget.accountBalance.balance;
  late DateTime? _lastReconciledAt = widget.lastReconciledAt;
  StreamSubscription<DashboardSnapshot>? _snapshotSubscription;

  /// A snapshot that arrived while saving: applied only if the save fails,
  /// so the form doesn't flash "Already matches" as its own change lands.
  DashboardSnapshot? _snapshotWhileSaving;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.accountBalance.account.name;
    _realBalanceController.addListener(_onAmountChanged);
    _amountController.addListener(_onAmountChanged);
    _snapshotSubscription = widget.snapshots?.listen(_onSnapshot);
  }

  @override
  void dispose() {
    _snapshotSubscription?.cancel();
    _realBalanceController.removeListener(_onAmountChanged);
    _amountController.removeListener(_onAmountChanged);
    _nameController.dispose();
    _realBalanceController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _onAmountChanged() {
    setState(() {});
  }

  void _onSnapshot(DashboardSnapshot snapshot) {
    if (!mounted || _closing) return;
    if (_isSaving) {
      _snapshotWhileSaving = snapshot;
      return;
    }
    _applySnapshot(snapshot);
  }

  void _applySnapshot(DashboardSnapshot snapshot) {
    for (final item in snapshot.accountBalances) {
      if (item.account.id != _account.id) continue;
      setState(() {
        _appBalance = item.balance;
        _lastReconciledAt = lastReconciledAt(
          snapshot.transactions,
          _account.id,
        );
      });
      return;
    }
  }

  bool _hasUnsavedChanges() {
    return _nameController.text != widget.accountBalance.account.name ||
        _realBalanceController.text.trim().isNotEmpty ||
        _amountController.text.trim().isNotEmpty ||
        _noteController.text.trim().isNotEmpty;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final reconciliation = _reconciliation;
    final nameChanged = _nameController.text.trim() != _account.name;
    if (reconciliation != null && reconciliation.matches && !nameChanged) {
      // Nothing to save: say so instead of sending an empty change.
      _close(AccountEditResult.alreadyMatched);
      return;
    }

    final double adjustment;
    final bool addMoney;
    final String note;
    if (_mode == _AdjustMode.match) {
      if (reconciliation != null && !reconciliation.matches) {
        adjustment = reconciliation.adjustmentAmount;
        addMoney = reconciliation.addsMoney;
        note = reconcileNote(
          realBalance: reconciliation.realBalance,
          note: _noteController.text,
        );
      } else {
        // No real balance typed: only the name is saved.
        adjustment = 0;
        addMoney = true;
        note = '';
      }
    } else {
      adjustment = _adjustmentAmount;
      addMoney = _mode == _AdjustMode.add;
      note = _noteController.text;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .updateAccount(
            accountId: widget.accountBalance.account.id,
            name: _nameController.text,
            adjustmentAmount: adjustment,
            addMoney: addMoney,
            note: note,
          );

      if (mounted) {
        final reconciled = _mode == _AdjustMode.match && adjustment > 0;
        _close(
          reconciled ? AccountEditResult.reconciled : AccountEditResult.saved,
        );
      }
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = 'Could not save account. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
        // The save failed (or it closed, and this does nothing): catch up
        // with any change that arrived meanwhile.
        final missed = _snapshotWhileSaving;
        _snapshotWhileSaving = null;
        if (missed != null) _onSnapshot(missed);
      }
    }
  }

  /// Closes the form with [result]. The balance stops following the
  /// dashboard first: the change just saved would otherwise flash "Already
  /// matches" while the form slides away.
  void _close(AccountEditResult result) {
    _snapshotSubscription?.cancel();
    _snapshotSubscription = null;
    _closing = true;
    Navigator.of(context).pop(result);
  }

  Account get _account => widget.accountBalance.account;

  /// Archiving needs an empty account, so no money disappears from view.
  bool get _hasMoney => _appBalance.abs() >= 0.005;

  /// Why it can't be archived now; null when it can (or it's archived).
  String? get _archiveBlockedReason {
    if (_account.archived) return null;
    if (widget.isOnlyActiveAccount) {
      return "This is the only account you use, so it can't be archived. "
          'Add another account first.';
    }
    if (_hasMoney) {
      return 'Bring its balance to \u09F30 first: transfer the money to '
          'another account, or type \u09F30 as its real balance above.';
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
        _close(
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
    final direction = _mode == _AdjustMode.add ? 1 : -1;
    return _appBalance + (_adjustmentAmount * direction);
  }

  /// The real balance typed against the app's, while matching; null until
  /// a valid balance is typed.
  Reconciliation? get _reconciliation {
    if (_mode != _AdjustMode.match) return null;
    if (validateSignedAmount(_realBalanceController.text) != null) return null;
    final real = parseSignedAmount(_realBalanceController.text);
    if (real == null) return null;
    return Reconciliation(appBalance: _appBalance, realBalance: real);
  }

  /// Whether saving now records an adjustment (so a note can go with it).
  bool get _willAdjust {
    if (_mode != _AdjustMode.match) return _adjustmentAmount > 0;
    final reconciliation = _reconciliation;
    return reconciliation != null && !reconciliation.matches;
  }

  String? _validateRealBalance(String? value) {
    final error = validateSignedAmount(value, required: false);
    if (error != null) return error;
    final reconciliation = _reconciliation;
    if (reconciliation != null && reconciliation.adjustmentAmount > maxAmount) {
      return "That's over \u09F3100 crore away from the app's balance. "
          'Check the amount';
    }
    return null;
  }

  /// Where to read the real balance, for this kind of account. Cards (and
  /// any account already below ৳0) also say how to type a balance owed.
  String get _realBalanceHelp {
    final where = switch (_account.type) {
      'cash' => 'Count the cash and type the total.',
      'card' => 'Type the balance your card app or statement shows.',
      'bank' => 'Type the balance your bank app shows.',
      _ => 'Type the balance your ${_account.name} app shows.',
    };
    if (_account.type == 'card' || _appBalance < 0) {
      return '$where Owe money on it? Type a minus, like -5000.';
    }
    return where;
  }

  Color get _accountColor => accountTypeColor(_account.type, context.palette);

  IconData get _accountIcon => accountTypeIcon(_account.type);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                      subtitle: 'Current balance ${formatMoney(_appBalance)}',
                      icon: _accountIcon,
                      color: _accountColor,
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      key: const ValueKey('account-edit-name-field'),
                      controller: _nameController,
                      // Opened to reconcile, the real balance gets the focus.
                      autofocus: !widget.startReconciling,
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
                          if (_lastReconciledAt != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              lastReconciledLabel(_lastReconciledAt!),
                              key: const ValueKey('account-last-reconciled'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          _AdjustModeButton(
                            mode: _mode,
                            onChanged: (mode) => setState(() => _mode = mode),
                          ),
                          const SizedBox(height: 12),
                          if (_mode == _AdjustMode.match) ...[
                            TextFormField(
                              key: const ValueKey('account-real-balance-field'),
                              controller: _realBalanceController,
                              autofocus: widget.startReconciling,
                              // signed: a minus key, for a card owed on.
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  ),
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: 'Real balance',
                                hintText: 'What it shows now',
                                helperText: _realBalanceHelp,
                                helperMaxLines: 3,
                                prefixText: '\u09F3 ',
                                prefixIcon: const Icon(
                                  Icons.fact_check_outlined,
                                ),
                              ),
                              validator: _validateRealBalance,
                            ),
                            if (_reconciliation != null) ...[
                              const SizedBox(height: 10),
                              _ReconcilePreview(
                                reconciliation: _reconciliation!,
                              ),
                            ],
                          ] else ...[
                            TextFormField(
                              key: const ValueKey(
                                'account-adjust-amount-field',
                              ),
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
                                addMoney: _mode == _AdjustMode.add,
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                    if (_willAdjust) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('account-adjust-note-field'),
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
                        color: context.palette.rose,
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
    final palette = context.palette;
    final color = archived ? palette.emerald : palette.rose;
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
                color: palette.amber,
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

/// Match (type the real balance), Add or Remove. Icons only where all three
/// fit with them (not on a 320-wide phone).
class _AdjustModeButton extends StatelessWidget {
  const _AdjustModeButton({required this.mode, required this.onChanged});

  final _AdjustMode mode;
  final ValueChanged<_AdjustMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final icons = constraints.maxWidth >= 330;
        ButtonSegment<_AdjustMode> segment(
          _AdjustMode value,
          IconData icon,
          String label,
        ) {
          return ButtonSegment<_AdjustMode>(
            value: value,
            icon: icons ? Icon(icon) : null,
            label: Text(label, maxLines: 1, softWrap: false),
          );
        }

        return SegmentedButton<_AdjustMode>(
          key: const ValueKey('account-adjust-mode'),
          showSelectedIcon: false,
          expandedInsets: EdgeInsets.zero,
          selected: {mode},
          onSelectionChanged: (selection) => onChanged(selection.first),
          segments: [
            segment(_AdjustMode.match, Icons.fact_check_outlined, 'Match'),
            segment(_AdjustMode.add, Icons.south_west, 'Add'),
            segment(_AdjustMode.remove, Icons.north_east, 'Remove'),
          ],
        );
      },
    );
  }
}

/// Before saving a reconcile: the app's balance, the real one, and what
/// happens to the difference.
class _ReconcilePreview extends StatelessWidget {
  const _ReconcilePreview({required this.reconciliation});

  final Reconciliation reconciliation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final color = reconciliation.matches
        ? palette.cyan
        : reconciliation.addsMoney
        ? palette.emerald
        : palette.rose;
    final icon = reconciliation.matches
        ? Icons.check_circle_outline
        : reconciliation.addsMoney
        ? Icons.south_west
        : Icons.north_east;

    Widget line(String label, double amount, Key key) {
      return Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Flexible(
            child: Text(
              formatMoney(amount),
              key: key,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      );
    }

    return Container(
      key: const ValueKey('reconcile-preview'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          line(
            'In the app',
            reconciliation.appBalance,
            const ValueKey('reconcile-app-balance'),
          ),
          const SizedBox(height: 4),
          line(
            'Real balance',
            reconciliation.realBalance,
            const ValueKey('reconcile-real-balance'),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  reconciliation.summary,
                  key: const ValueKey('reconcile-summary'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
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
    final palette = context.palette;
    final color = addMoney ? palette.emerald : palette.rose;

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
