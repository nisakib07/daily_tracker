import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/amount_input.dart';
import '../../core/date_times.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../data/money_repository.dart';
import '../../data/recurring.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'recurring_screen.dart';

/// Opens a due recurring entry to change before adding it: a bill that
/// came to a different amount, another account, another day. Returns the
/// entry as added, or null.
Future<RecurringEntry?> showRecurringEntryForm({
  required BuildContext context,
  required RecurringDue due,
  required List<AccountBalance> accounts,
  RecurringDataSource? dataSource,
  DateTime Function()? clock,
}) async {
  // The form shell pops false when closed without saving.
  final result = await Navigator.of(context).push<Object?>(
    MaterialPageRoute<Object?>(
      fullscreenDialog: true,
      builder: (context) => RecurringEntryForm(
        due: due,
        accounts: accounts,
        dataSource: dataSource,
        clock: clock,
      ),
    ),
  );
  return result is RecurringEntry ? result : null;
}

class RecurringEntryForm extends StatefulWidget {
  const RecurringEntryForm({
    super.key,
    required this.due,
    required this.accounts,
    this.dataSource,
    this.clock,
  });

  final RecurringDue due;

  /// The accounts it can use (the ones not archived).
  final List<AccountBalance> accounts;
  final RecurringDataSource? dataSource;
  final DateTime Function()? clock;

  @override
  State<RecurringEntryForm> createState() => _RecurringEntryFormState();
}

class _RecurringEntryFormState extends State<RecurringEntryForm> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String? _accountId;
  String? _toAccountId;
  late DateTime _date;
  bool _isSaving = false;
  String? _error;
  late final String _initialState;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  bool get _isIncome => widget.due.rule.isIncome;

  bool get _isTransfer => widget.due.rule.isTransfer;

  Color get _accent =>
      recurringTypeColor(widget.due.rule.type, context.palette);

  @override
  void initState() {
    super.initState();
    final rule = widget.due.rule;
    final amount = rule.amount;
    _amountController.text = amount == amount.roundToDouble()
        ? amount.toStringAsFixed(0)
        : amount.toString();
    _noteController.text = rule.note ?? '';
    _accountId = _isIncome ? rule.toAccountId : rule.fromAccountId;
    _toAccountId = _isTransfer ? rule.toAccountId : null;
    if (!_hasAccount(_accountId)) _accountId = _firstAccountExcept(null);
    if (_isTransfer &&
        (!_hasAccount(_toAccountId) || _toAccountId == _accountId)) {
      _toAccountId = _firstAccountExcept(_accountId);
    }
    _date = widget.due.date;
    _initialState = _stateKey();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String _stateKey() => [
    _amountController.text,
    _noteController.text,
    _accountId,
    _toAccountId,
    _date,
  ].join('|');

  bool _hasUnsavedChanges() => _stateKey() != _initialState;

  bool _hasAccount(String? id) {
    return id != null && widget.accounts.any((item) => item.account.id == id);
  }

  String? _firstAccountExcept(String? id) {
    for (final item in widget.accounts) {
      if (item.account.id != id) return item.account.id;
    }
    return null;
  }

  Future<void> _pickDate() async {
    final today = dateOnly(_now);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isAfter(today) ? today : _date,
      firstDate: DateTime(2000),
      lastDate: today,
    );
    if (picked != null) setState(() => _date = dateOnly(picked));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isTransfer && _accountId == _toAccountId) {
      setState(() => _error = 'Choose two different accounts for a transfer.');
      return;
    }
    final rule = widget.due.rule;
    final now = _now;
    final note = _noteController.text.trim();
    final entry = RecurringEntry(
      ruleId: rule.id,
      date: widget.due.date,
      type: rule.type,
      amount: parseAmount(_amountController.text)!,
      fromAccountId: _isIncome ? null : _accountId,
      toAccountId: _isIncome
          ? _accountId
          : _isTransfer
          ? _toAccountId
          : null,
      category: _isTransfer ? 'Transfer' : rule.category,
      note: note.isEmpty ? null : note,
      occurredAt: DateTime(
        _date.year,
        _date.month,
        _date.day,
        now.hour,
        now.minute,
        now.second,
      ),
    );
    final source =
        widget.dataSource ?? MoneyRepository(Supabase.instance.client);

    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await source.addRecurringEntry(entry);
      if (mounted) Navigator.of(context).pop(entry);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = 'Could not add. ${friendlyErrorMessage(error)}');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rule = widget.due.rule;
    final today = dateOnly(_now);
    final canSave =
        widget.accounts.isNotEmpty &&
        (!_isTransfer || widget.accounts.length > 1);
    final title = 'Add ${rule.title}';
    final category = _isTransfer ? null : rule.category;
    final due = recurringDateLabel(widget.due.date, today).toLowerCase();

    return AppFormPage(
      title: title,
      accent: _accent,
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
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppFormHeader(
                      title: title,
                      subtitle: '${describeRecurringSchedule(rule)}, due $due',
                      icon: recurringTypeIcon(rule.type),
                      color: _accent,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('recurring-entry-amount'),
                      controller: _amountController,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Amount',
                        prefixText: '\u09F3 ',
                        helperText:
                            'Usually ${formatMoney(rule.amount)}. Change it '
                            'for this time only.',
                      ),
                      validator: validateAmount,
                    ),
                    const SizedBox(height: 14),
                    if (widget.accounts.isEmpty)
                      AppInlineNotice(
                        icon: Icons.account_balance_wallet_outlined,
                        message: 'No accounts to use. Add one first.',
                        color: context.palette.rose,
                      )
                    else ...[
                      _accountField(
                        key: const ValueKey('recurring-entry-account'),
                        label: _isIncome ? 'To account' : 'From account',
                        value: _accountId,
                        disabledId: _isTransfer ? _toAccountId : null,
                        onChanged: (value) =>
                            setState(() => _accountId = value),
                      ),
                      if (_isTransfer && widget.accounts.length > 1) ...[
                        const SizedBox(height: 12),
                        _accountField(
                          key: const ValueKey('recurring-entry-to-account'),
                          label: 'To account',
                          value: _toAccountId,
                          disabledId: _accountId,
                          onChanged: (value) =>
                              setState(() => _toAccountId = value),
                        ),
                      ],
                    ],
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const ValueKey('recurring-entry-date'),
                      onPressed: _pickDate,
                      icon: Icon(Icons.event_outlined, color: _accent),
                      label: Text(
                        DateFormat('EEEE, MMM d, yyyy').format(_date),
                      ),
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('recurring-entry-note'),
                      controller: _noteController,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Note',
                        hintText: 'Optional',
                        prefixIcon: Icon(Icons.notes),
                      ),
                    ),
                    if (category != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Category: $category',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      AppInlineNotice(
                        key: const ValueKey('recurring-entry-error'),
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
              accent: _accent,
              saveLabel: 'Add',
              isSaving: _isSaving,
              canSave: canSave,
              onCancel: () => Navigator.of(context).maybePop(),
              onSave: _save,
            ),
          ],
        ),
      ),
    );
  }

  Widget _accountField({
    required Key key,
    required String label,
    required String? value,
    required ValueChanged<String?> onChanged,
    String? disabledId,
  }) {
    return DropdownButtonFormField<String>(
      key: key,
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
      ),
      items: [
        for (final item in widget.accounts)
          DropdownMenuItem(
            value: item.account.id,
            enabled: item.account.id != disabledId,
            child: Text(
              '${item.account.name}  ${formatMoney(item.balance)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: onChanged,
      validator: (value) => value == null ? 'Select an account' : null,
    );
  }
}
