import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/amount_input.dart';
import '../../core/date_times.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../data/category_store.dart';
import '../../data/money_repository.dart';
import '../../data/recurring.dart';
import '../../models/money_models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';

/// Opens the form for a new recurring entry, or for editing [rule]. A new
/// one starts from [template] when given (Repeat this, from a saved
/// entry). [anyHandled] says whether any of [rule]'s dates were already
/// added or skipped. Returns the rule as saved, or null.
Future<RecurringRule?> showRecurringRuleForm({
  required BuildContext context,
  required List<AccountBalance> accounts,
  RecurringDataSource? dataSource,
  RecurringRule? rule,
  RecurringRule? template,
  bool anyHandled = false,
  DateTime Function()? clock,
}) async {
  // The form shell pops false when closed without saving.
  final result = await Navigator.of(context).push<Object?>(
    MaterialPageRoute<Object?>(
      fullscreenDialog: true,
      builder: (context) => RecurringRuleForm(
        accounts: accounts,
        dataSource: dataSource,
        rule: rule,
        template: template,
        anyHandled: anyHandled,
        clock: clock,
      ),
    ),
  );
  return result is RecurringRule ? result : null;
}

/// A new rule that repeats [transaction]: same type, amount, accounts,
/// category and note, monthly on its day, from its next date on (never
/// before today, so an old entry doesn't bring back months already
/// entered).
RecurringRule recurringTemplateFrom(
  TransactionRecord transaction, {
  required DateTime today,
}) {
  final day = dateOnly(transaction.displayDate);
  final next = DateTime(day.year, day.month, day.day + 1);
  final start = dateOnly(today).isAfter(next) ? dateOnly(today) : next;
  return RecurringRule(
    id: '',
    type: transaction.type,
    amount: transaction.amount,
    fromAccountId: transaction.type == 'income'
        ? null
        : transaction.fromAccountId,
    toAccountId: transaction.type == 'expense' ? null : transaction.toAccountId,
    category: transaction.type == 'transfer' ? null : transaction.category,
    note: transaction.note,
    frequency: RecurringFrequency.monthly,
    dayOfMonth: day.day,
    weekday: day.weekday,
    monthOfYear: day.month,
    startsOn: start,
    mode: RecurringMode.remind,
    activeFrom: start,
    createdAt: DateTime.now(),
  );
}

enum _EndKind { never, onDate, afterTimes }

class RecurringRuleForm extends StatefulWidget {
  const RecurringRuleForm({
    super.key,
    required this.accounts,
    this.dataSource,
    this.rule,
    this.template,
    this.anyHandled = false,
    this.clock,
  });

  /// The accounts it can use (the ones not archived).
  final List<AccountBalance> accounts;
  final RecurringDataSource? dataSource;
  final RecurringRule? rule;
  final RecurringRule? template;
  final bool anyHandled;
  final DateTime Function()? clock;

  @override
  State<RecurringRuleForm> createState() => _RecurringRuleFormState();
}

class _RecurringRuleFormState extends State<RecurringRuleForm> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  final _timesController = TextEditingController();

  late String _type;
  String? _accountId;
  String? _toAccountId;
  String? _category;
  List<String> _categories = const [];
  late RecurringFrequency _frequency;
  late int _every;
  late int _dayOfMonth;
  late int _weekday;
  late int _monthOfYear;
  late DateTime _startsOn;
  late _EndKind _endKind;
  DateTime? _endsOn;
  late RecurringMode _mode;
  bool _isSaving = false;
  String? _error;
  late final String _initialState;
  final String _newId = const Uuid().v4();

  DateTime get _today => dateOnly(widget.clock?.call() ?? DateTime.now());

  bool get _editing => widget.rule != null;

  bool get _isTransfer => _type == 'transfer';

  bool get _isIncome => _type == 'income';

  Color get _accent {
    final palette = context.palette;
    return _isIncome
        ? palette.emerald
        : _isTransfer
        ? palette.cyan
        : palette.rose;
  }

  @override
  void initState() {
    super.initState();
    final source = widget.rule ?? widget.template;
    final today = _today;
    _type = source?.type ?? 'expense';
    if (source != null) {
      _amountController.text = _amountText(source.amount);
      _noteController.text = source.note ?? '';
      if (source.endAfter case final times?) {
        _timesController.text = '$times';
      }
    }
    _accountId = _isIncome ? source?.toAccountId : source?.fromAccountId;
    _toAccountId = _isTransfer ? source?.toAccountId : null;
    if (!_hasAccount(_accountId)) _accountId = _firstAccountExcept(null);
    if (_isTransfer &&
        (!_hasAccount(_toAccountId) || _toAccountId == _accountId)) {
      _toAccountId = _firstAccountExcept(_accountId);
    }
    _category = source?.category;
    _frequency = source?.frequency ?? RecurringFrequency.monthly;
    _every = source?.every ?? 1;
    _dayOfMonth = source?.dayOfMonth ?? today.day;
    _weekday = source?.weekday ?? today.weekday;
    _monthOfYear = source?.monthOfYear ?? today.month;
    _startsOn = dateOnly(source?.startsOn ?? today);
    _endsOn = source?.endsOn;
    _endKind = source?.endsOn != null
        ? _EndKind.onDate
        : source?.endAfter != null
        ? _EndKind.afterTimes
        : _EndKind.never;
    _mode = source?.mode ?? RecurringMode.remind;
    _initialState = _stateKey();
    _loadCategories();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    _timesController.dispose();
    super.dispose();
  }

  /// Everything entered, to tell whether leaving would lose anything.
  String _stateKey() => [
    _type,
    _amountController.text,
    _noteController.text,
    _timesController.text,
    _accountId,
    _toAccountId,
    _category,
    _frequency,
    _every,
    _dayOfMonth,
    _weekday,
    _monthOfYear,
    _startsOn,
    _endKind,
    _endsOn,
    _mode,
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

  Future<void> _loadCategories() async {
    if (_isTransfer) {
      setState(() => _categories = const []);
      return;
    }
    final kind = _isIncome ? CategoryKind.income : CategoryKind.expense;
    final loaded = await CategoryStore().loadMerged(kind);
    if (!mounted) return;
    setState(() {
      final current = _category;
      _categories = [
        if (current != null && !loaded.contains(current)) current,
        ...loaded,
      ];
      if (_category == null || !_categories.contains(_category)) {
        _category = _categories.isEmpty ? null : _categories.first;
      }
    });
  }

  void _changeType(String type) {
    if (type == _type) return;
    setState(() {
      _type = type;
      _category = null;
      _categories = const [];
      if (_isTransfer && (_toAccountId == null || _toAccountId == _accountId)) {
        _toAccountId = _firstAccountExcept(_accountId);
      }
    });
    _loadCategories();
  }

  /// The rule as the form has it now (not checked).
  RecurringRule _draft() {
    final previous = widget.rule;
    final amount = parseAmount(_amountController.text) ?? 0;
    final note = _noteController.text.trim();
    final draft = RecurringRule(
      id: previous?.id ?? _newId,
      type: _type,
      amount: amount,
      fromAccountId: _isIncome ? null : _accountId,
      toAccountId: _isIncome
          ? _accountId
          : _isTransfer
          ? _toAccountId
          : null,
      category: _isTransfer ? null : _category,
      note: note.isEmpty ? null : note,
      frequency: _frequency,
      every: _every,
      dayOfMonth: _frequency == RecurringFrequency.weekly ? null : _dayOfMonth,
      weekday: _frequency == RecurringFrequency.weekly ? _weekday : null,
      monthOfYear: _frequency == RecurringFrequency.yearly
          ? _monthOfYear
          : null,
      startsOn: _startsOn,
      endsOn: _endKind == _EndKind.onDate ? _endsOn : null,
      endAfter: _endKind == _EndKind.afterTimes
          ? int.tryParse(_timesController.text.trim())
          : null,
      mode: _mode,
      pausedAt: previous?.pausedAt,
      activeFrom: previous?.activeFrom ?? _startsOn,
      createdAt: previous?.createdAt ?? DateTime.now(),
    );
    if (previous == null) return draft.copyWith(activeFrom: _startsOn);
    return draft.copyWith(
      activeFrom: recurringActiveFrom(
        rule: draft,
        today: _today,
        scheduleChanged: recurringScheduleChanged(previous, draft),
        anyHandled: widget.anyHandled,
      ),
    );
  }

  bool get _scheduleChanged {
    final previous = widget.rule;
    return previous != null && recurringScheduleChanged(previous, _draft());
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isTransfer && _accountId == _toAccountId) {
      setState(() => _error = 'Choose two different accounts for a transfer.');
      return;
    }
    final endsOn = _endsOn;
    if (_endKind == _EndKind.onDate && endsOn == null) {
      setState(() => _error = 'Pick the date it ends on.');
      return;
    }
    if (_endKind == _EndKind.onDate && endsOn!.isBefore(_startsOn)) {
      setState(() => _error = "It can't end before it starts.");
      return;
    }
    final source =
        widget.dataSource ?? MoneyRepository(Supabase.instance.client);
    final rule = _draft();

    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      if (_editing) {
        await source.updateRecurringRule(rule);
      } else {
        await source.createRecurringRule(rule);
      }
      if (mounted) Navigator.of(context).pop(rule);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = 'Could not save. ${friendlyErrorMessage(error)}');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<DateTime?> _pickDate(DateTime initial, {DateTime? first}) {
    final today = _today;
    final earliest = first ?? DateTime(2000);
    return showDatePicker(
      context: context,
      initialDate: initial.isBefore(earliest) ? earliest : initial,
      firstDate: earliest,
      lastDate: DateTime(today.year + 10, 12, 31),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft();
    final preview = recurringPreview(draft, today: _today);
    final canSave =
        widget.accounts.isNotEmpty &&
        (!_isTransfer || widget.accounts.length > 1);
    final title = _editing ? 'Edit recurring entry' : 'New recurring entry';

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
                      subtitle: describeRecurringSchedule(draft),
                      icon: Icons.event_repeat,
                      color: _accent,
                    ),
                    const SizedBox(height: 16),
                    _TypeSelector(type: _type, onChanged: _changeType),
                    const SizedBox(height: 14),
                    TextFormField(
                      key: const ValueKey('recurring-amount'),
                      controller: _amountController,
                      autofocus: !_editing && widget.template == null,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Amount',
                        prefixText: '\u09F3 ',
                        helperText: 'Edit it each time if it changes',
                      ),
                      validator: validateAmount,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 14),
                    if (widget.accounts.isEmpty)
                      AppInlineNotice(
                        icon: Icons.account_balance_wallet_outlined,
                        message:
                            'No accounts to use. Add one from Your accounts '
                            'on the dashboard first.',
                        color: context.palette.rose,
                      )
                    else ...[
                      _AccountField(
                        key: ValueKey('recurring-account-$_type'),
                        label: _isIncome ? 'To account' : 'From account',
                        value: _accountId,
                        accounts: widget.accounts,
                        disabledId: _isTransfer ? _toAccountId : null,
                        onChanged: (value) =>
                            setState(() => _accountId = value),
                      ),
                      if (_isTransfer) ...[
                        const SizedBox(height: 12),
                        if (widget.accounts.length < 2)
                          AppInlineNotice(
                            icon: Icons.swap_horiz,
                            message: 'A transfer needs at least two accounts.',
                            color: context.palette.cyan,
                          )
                        else
                          _AccountField(
                            key: const ValueKey('recurring-to-account'),
                            label: 'To account',
                            value: _toAccountId,
                            accounts: widget.accounts,
                            disabledId: _accountId,
                            onChanged: (value) =>
                                setState(() => _toAccountId = value),
                          ),
                      ],
                    ],
                    if (!_isTransfer && _categories.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey('recurring-category-$_type'),
                        initialValue: _category,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Category',
                          prefixIcon: Icon(Icons.sell_outlined),
                        ),
                        items: [
                          for (final category in _categories)
                            DropdownMenuItem(
                              value: category,
                              child: Text(
                                category,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) => setState(() => _category = value),
                        validator: (value) =>
                            value == null ? 'Select a category' : null,
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('recurring-note'),
                      controller: _noteController,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Name',
                        hintText: 'Rent, Internet, DPS...',
                        helperText: 'Optional. Also the note on each entry.',
                        prefixIcon: Icon(Icons.notes),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 20),
                    const _SectionLabel('Repeats'),
                    const SizedBox(height: 8),
                    _ScheduleFields(
                      frequency: _frequency,
                      every: _every,
                      dayOfMonth: _dayOfMonth,
                      weekday: _weekday,
                      monthOfYear: _monthOfYear,
                      onFrequency: (value) =>
                          setState(() => _frequency = value),
                      onEvery: (value) => setState(() => _every = value),
                      onDayOfMonth: (value) =>
                          setState(() => _dayOfMonth = value),
                      onWeekday: (value) => setState(() => _weekday = value),
                      onMonth: (value) => setState(() => _monthOfYear = value),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const ValueKey('recurring-starts-on'),
                      onPressed: () async {
                        final picked = await _pickDate(_startsOn);
                        if (picked != null) {
                          setState(() => _startsOn = dateOnly(picked));
                        }
                      },
                      icon: Icon(Icons.play_arrow_outlined, color: _accent),
                      label: Text('Starts ${_longDate(_startsOn)}'),
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const _SectionLabel('Ends'),
                    const SizedBox(height: 8),
                    _EndSelector(
                      kind: _endKind,
                      onChanged: (kind) => setState(() {
                        _endKind = kind;
                        if (kind == _EndKind.onDate && _endsOn == null) {
                          final first = recurringFirstDate(draft);
                          _endsOn = DateTime(
                            first.year + 1,
                            first.month,
                            first.day,
                          );
                        }
                      }),
                    ),
                    if (_endKind == _EndKind.onDate) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        key: const ValueKey('recurring-ends-on'),
                        onPressed: () async {
                          final picked = await _pickDate(
                            _endsOn ?? _startsOn,
                            first: _startsOn,
                          );
                          if (picked != null) {
                            setState(() => _endsOn = dateOnly(picked));
                          }
                        },
                        icon: Icon(Icons.stop_outlined, color: _accent),
                        label: Text(
                          _endsOn == null
                              ? 'Pick the last date'
                              : 'Last date ${_longDate(_endsOn!)}',
                        ),
                        style: OutlinedButton.styleFrom(
                          alignment: Alignment.centerLeft,
                        ),
                      ),
                    ],
                    if (_endKind == _EndKind.afterTimes) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        key: const ValueKey('recurring-times'),
                        controller: _timesController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'How many times in all',
                          hintText: '12',
                          helperText: 'Counted from the first date',
                        ),
                        validator: (value) {
                          final times = int.tryParse(value?.trim() ?? '');
                          if (times == null || times < 1 || times > 999) {
                            return 'Enter a number from 1 to 999';
                          }
                          return null;
                        },
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
                    const SizedBox(height: 20),
                    const _SectionLabel('On the day'),
                    const SizedBox(height: 8),
                    _ModeOption(
                      key: const ValueKey('recurring-mode-remind'),
                      selected: _mode == RecurringMode.remind,
                      icon: Icons.notifications_active_outlined,
                      title: 'Remind me',
                      detail:
                          'It shows on the dashboard to add or skip in one '
                          'tap. Best for bills that change.',
                      color: _accent,
                      onTap: () => setState(() => _mode = RecurringMode.remind),
                    ),
                    const SizedBox(height: 8),
                    _ModeOption(
                      key: const ValueKey('recurring-mode-auto'),
                      selected: _mode == RecurringMode.auto,
                      icon: Icons.bolt_outlined,
                      title: 'Add automatically',
                      detail:
                          'The app adds it on the day, or the next time you '
                          'open it. Best for fixed amounts like rent or DPS.',
                      color: _accent,
                      onTap: () => setState(() => _mode = RecurringMode.auto),
                    ),
                    const SizedBox(height: 16),
                    AppInlineNotice(
                      key: const ValueKey('recurring-preview'),
                      icon: Icons.event_outlined,
                      color: _accent,
                      message: _previewText(draft, preview),
                    ),
                    if (_editing && _scheduleChanged && widget.anyHandled) ...[
                      const SizedBox(height: 10),
                      const AppInlineNotice(
                        key: ValueKey('recurring-schedule-changed'),
                        icon: Icons.info_outline,
                        message:
                            'Entries already added stay as they are. The new '
                            'dates start tomorrow, so nothing is added twice.',
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      AppInlineNotice(
                        key: const ValueKey('recurring-form-error'),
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
              saveLabel: _editing ? 'Save changes' : 'Save',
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

  String _previewText(RecurringRule draft, List<DateTime> dates) {
    final amount = parseAmount(_amountController.text);
    final money = amount == null ? '' : '${formatMoney(amount)} ';
    if (dates.isEmpty) return 'No dates left: it has ended.';
    final today = _today;
    final first = recurringDateLabel(dates.first, today);
    final rest = dates.skip(1).map(formatShortDate).join(', ');
    final short = _dayOfMonth >= 29 && _frequency != RecurringFrequency.weekly
        ? ' In shorter months it falls on the last day.'
        : '';
    final end = describeRecurringEnd(draft);
    return 'Next: $money$first${rest.isEmpty ? '' : ', then $rest'}.'
        '${end.isEmpty ? '' : ' $end.'}$short';
  }
}

String _longDate(DateTime date) => DateFormat('MMM d, yyyy').format(date);

String _amountText(double value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  return value.toString();
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text.toUpperCase(),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        letterSpacing: 0.6,
        fontWeight: FontWeight.w800,
      ),
    );
  }
}

class _TypeSelector extends StatelessWidget {
  const _TypeSelector({required this.type, required this.onChanged});

  final String type;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final icons = constraints.maxWidth >= 330;
        ButtonSegment<String> segment(
          String value,
          IconData icon,
          String label,
        ) {
          return ButtonSegment<String>(
            value: value,
            icon: icons ? Icon(icon) : null,
            label: Text(label, maxLines: 1, softWrap: false),
          );
        }

        return SegmentedButton<String>(
          key: const ValueKey('recurring-type'),
          showSelectedIcon: false,
          expandedInsets: EdgeInsets.zero,
          selected: {type},
          onSelectionChanged: (selection) => onChanged(selection.first),
          segments: [
            segment('expense', Icons.north_east, 'Expense'),
            segment('income', Icons.south_west, 'Income'),
            segment('transfer', Icons.swap_horiz, 'Transfer'),
          ],
        );
      },
    );
  }
}

class _AccountField extends StatelessWidget {
  const _AccountField({
    super.key,
    required this.label,
    required this.value,
    required this.accounts,
    required this.onChanged,
    this.disabledId,
  });

  final String label;
  final String? value;
  final List<AccountBalance> accounts;
  final ValueChanged<String?> onChanged;
  final String? disabledId;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
      ),
      items: [
        for (final item in accounts)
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

class _ScheduleFields extends StatelessWidget {
  const _ScheduleFields({
    required this.frequency,
    required this.every,
    required this.dayOfMonth,
    required this.weekday,
    required this.monthOfYear,
    required this.onFrequency,
    required this.onEvery,
    required this.onDayOfMonth,
    required this.onWeekday,
    required this.onMonth,
  });

  final RecurringFrequency frequency;
  final int every;
  final int dayOfMonth;
  final int weekday;
  final int monthOfYear;
  final ValueChanged<RecurringFrequency> onFrequency;
  final ValueChanged<int> onEvery;
  final ValueChanged<int> onDayOfMonth;
  final ValueChanged<int> onWeekday;
  final ValueChanged<int> onMonth;

  @override
  Widget build(BuildContext context) {
    final unit = switch (frequency) {
      RecurringFrequency.monthly => 'month',
      RecurringFrequency.weekly => 'week',
      RecurringFrequency.yearly => 'year',
    };
    final everyField = DropdownButtonFormField<int>(
      key: ValueKey('recurring-every-${frequency.name}'),
      initialValue: every,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Every'),
      items: [
        for (var count = 1; count <= 12; count++)
          DropdownMenuItem(
            value: count,
            child: Text(
              count == 1 ? '1 $unit' : '$count ${unit}s',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (value) => onEvery(value ?? 1),
    );
    final dayField = DropdownButtonFormField<int>(
      key: const ValueKey('recurring-day'),
      initialValue: dayOfMonth,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Day'),
      items: [
        for (var day = 1; day <= 31; day++)
          DropdownMenuItem(
            value: day,
            child: Text(
              day == 31 ? '31 (last day)' : '$day',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (value) => onDayOfMonth(value ?? 1),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<RecurringFrequency>(
          key: const ValueKey('recurring-frequency'),
          showSelectedIcon: false,
          expandedInsets: EdgeInsets.zero,
          selected: {frequency},
          onSelectionChanged: (selection) => onFrequency(selection.first),
          segments: const [
            ButtonSegment(
              value: RecurringFrequency.monthly,
              label: Text('Monthly', maxLines: 1, softWrap: false),
            ),
            ButtonSegment(
              value: RecurringFrequency.weekly,
              label: Text('Weekly', maxLines: 1, softWrap: false),
            ),
            ButtonSegment(
              value: RecurringFrequency.yearly,
              label: Text('Yearly', maxLines: 1, softWrap: false),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: everyField),
            const SizedBox(width: 10),
            Expanded(
              child: switch (frequency) {
                RecurringFrequency.monthly => dayField,
                RecurringFrequency.weekly => DropdownButtonFormField<int>(
                  key: const ValueKey('recurring-weekday'),
                  initialValue: weekday,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'On'),
                  items: [
                    for (var day = 1; day <= 7; day++)
                      DropdownMenuItem(
                        value: day,
                        child: Text(
                          weekdayName(day),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => onWeekday(value ?? 1),
                ),
                RecurringFrequency.yearly => DropdownButtonFormField<int>(
                  key: const ValueKey('recurring-month'),
                  initialValue: monthOfYear,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Month'),
                  items: [
                    for (var month = 1; month <= 12; month++)
                      DropdownMenuItem(
                        value: month,
                        child: Text(
                          DateFormat('MMMM').format(DateTime(2000, month)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => onMonth(value ?? 1),
                ),
              },
            ),
          ],
        ),
        if (frequency == RecurringFrequency.yearly) ...[
          const SizedBox(height: 12),
          dayField,
        ],
      ],
    );
  }
}

class _EndSelector extends StatelessWidget {
  const _EndSelector({required this.kind, required this.onChanged});

  final _EndKind kind;
  final ValueChanged<_EndKind> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<_EndKind>(
      key: const ValueKey('recurring-end'),
      showSelectedIcon: false,
      expandedInsets: EdgeInsets.zero,
      selected: {kind},
      onSelectionChanged: (selection) => onChanged(selection.first),
      segments: const [
        ButtonSegment(
          value: _EndKind.never,
          label: Text('Never', maxLines: 1, softWrap: false),
        ),
        ButtonSegment(
          value: _EndKind.onDate,
          label: Text('On a date', maxLines: 1, softWrap: false),
        ),
        ButtonSegment(
          value: _EndKind.afterTimes,
          label: Text('After', maxLines: 1, softWrap: false),
        ),
      ],
    );
  }
}

class _ModeOption extends StatelessWidget {
  const _ModeOption({
    super.key,
    required this.selected,
    required this.icon,
    required this.title,
    required this.detail,
    required this.color,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String detail;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? color.withValues(alpha: 0.12)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? color.withValues(alpha: 0.6)
                    : theme.colorScheme.outlineVariant,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: selected ? color : null, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: selected ? color : theme.colorScheme.onSurfaceVariant,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
