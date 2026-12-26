import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/amount_input.dart';
import '../../core/date_times.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../data/investment_summary.dart';
import '../../data/money_repository.dart';
import '../../models/money_models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_dialogs.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/overspend_notice.dart';

Future<bool?> showInvestmentEntrySheet({
  required BuildContext context,
  required List<AccountBalance> accounts,
  MoneyDataSource? dataSource,
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) =>
          InvestmentEntrySheet(accounts: accounts, dataSource: dataSource),
    ),
  );
}

Future<bool?> showInvestmentFundsSheet({
  required BuildContext context,
  required Investment investment,
  required List<AccountBalance> accounts,
  MoneyDataSource? dataSource,
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => InvestmentFundsSheet(
        investment: investment,
        accounts: accounts,
        dataSource: dataSource,
      ),
    ),
  );
}

Future<bool?> showInvestmentReturnSheet({
  required BuildContext context,
  required List<Investment> investments,
  required List<AccountBalance> accounts,
  Investment? selectedInvestment,
  MoneyDataSource? dataSource,
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => InvestmentReturnSheet(
        investments: investments,
        accounts: accounts,
        selectedInvestment: selectedInvestment,
        dataSource: dataSource,
      ),
    ),
  );
}

class InvestmentEntrySheet extends StatefulWidget {
  const InvestmentEntrySheet({
    super.key,
    required this.accounts,
    this.dataSource,
  });

  final List<AccountBalance> accounts;
  final MoneyDataSource? dataSource;

  @override
  State<InvestmentEntrySheet> createState() => _InvestmentEntrySheetState();
}

class _InvestmentEntrySheetState extends State<InvestmentEntrySheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String? _accountId;
  DateTime _selectedDate = DateTime.now();
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.accounts.isNotEmpty) {
      _accountId = widget.accounts.first.account.id;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  bool _hasUnsavedChanges() {
    return _nameController.text.trim().isNotEmpty ||
        _descriptionController.text.trim().isNotEmpty ||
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
          .createInvestment(
            name: _nameController.text,
            description: _descriptionController.text,
            amount: parseAmount(_amountController.text)!,
            fromAccountId: _accountId!,
            occurredAt: _dateWithCurrentTime(_selectedDate),
            note: _noteController.text,
          );

      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not create investment. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _pickDate() async {
    final next = await _pickInvestmentDate(context, _selectedDate);
    if (next != null) setState(() => _selectedDate = next);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppFormPage(
      title: 'New Investment',
      accent: palette.cyan,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      child: Form(
        key: _formKey,
        child: _InvestmentSheetBody(
          title: 'New Investment',
          subtitle: 'Track a business, asset, or fund',
          icon: Icons.trending_up,
          accent: palette.cyan,
          actionLabel: 'Create Investment',
          isSaving: _isSaving,
          canSave: widget.accounts.isNotEmpty,
          error: _error,
          onCancel: () => Navigator.of(context).maybePop(false),
          onSave: _save,
          children: [
            _InvestmentAmountField(
              controller: _amountController,
              accent: palette.cyan,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameController,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Investment name',
                prefixIcon: Icon(Icons.work_outline),
              ),
              validator: (value) {
                if ((value ?? '').trim().isEmpty) return 'Enter a name';
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _descriptionController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'Optional',
                prefixIcon: Icon(Icons.subject_outlined),
              ),
            ),
            const SizedBox(height: 12),
            if (widget.accounts.isEmpty)
              const _NoInvestmentAccountsNotice()
            else
              _InvestmentAccountDropdown(
                label: 'From account',
                value: _accountId,
                accounts: widget.accounts,
                accent: palette.cyan,
                onChanged: (value) => setState(() => _accountId = value),
              ),
            OverspendNotice(
              controller: _amountController,
              account: accountBalanceById(widget.accounts, _accountId),
            ),
            const SizedBox(height: 12),
            _InvestmentDateButton(
              date: _selectedDate,
              accent: palette.cyan,
              onPressed: _pickDate,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _noteController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Note',
                hintText: 'Optional',
                prefixIcon: Icon(Icons.notes),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class InvestmentFundsSheet extends StatefulWidget {
  const InvestmentFundsSheet({
    super.key,
    required this.investment,
    required this.accounts,
    this.dataSource,
  });

  final Investment investment;
  final List<AccountBalance> accounts;
  final MoneyDataSource? dataSource;

  @override
  State<InvestmentFundsSheet> createState() => _InvestmentFundsSheetState();
}

class _InvestmentFundsSheetState extends State<InvestmentFundsSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String? _accountId;
  DateTime _selectedDate = DateTime.now();
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.accounts.isNotEmpty) {
      _accountId = widget.accounts.first.account.id;
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  bool _hasUnsavedChanges() {
    return _amountController.text.trim().isNotEmpty ||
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
          .addInvestmentFunds(
            investmentId: widget.investment.id,
            amount: parseAmount(_amountController.text)!,
            fromAccountId: _accountId!,
            occurredAt: _dateWithCurrentTime(_selectedDate),
            note: _noteController.text,
          );

      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = 'Could not add funds. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _pickDate() async {
    final next = await _pickInvestmentDate(context, _selectedDate);
    if (next != null) setState(() => _selectedDate = next);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppFormPage(
      title: 'Add Funds',
      accent: palette.cyan,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      child: Form(
        key: _formKey,
        child: _InvestmentSheetBody(
          title: 'Add Funds',
          subtitle: widget.investment.name,
          icon: Icons.add,
          accent: palette.cyan,
          actionLabel: 'Add Funds',
          isSaving: _isSaving,
          canSave: widget.accounts.isNotEmpty,
          error: _error,
          onCancel: () => Navigator.of(context).maybePop(false),
          onSave: _save,
          children: [
            _InvestmentAmountField(
              controller: _amountController,
              accent: palette.cyan,
            ),
            const SizedBox(height: 16),
            _InvestmentInfoPill(
              label: 'Adding to',
              value: widget.investment.name,
            ),
            const SizedBox(height: 12),
            if (widget.accounts.isEmpty)
              const _NoInvestmentAccountsNotice()
            else
              _InvestmentAccountDropdown(
                label: 'From account',
                value: _accountId,
                accounts: widget.accounts,
                accent: palette.cyan,
                onChanged: (value) => setState(() => _accountId = value),
              ),
            OverspendNotice(
              controller: _amountController,
              account: accountBalanceById(widget.accounts, _accountId),
            ),
            const SizedBox(height: 12),
            _InvestmentDateButton(
              date: _selectedDate,
              accent: palette.cyan,
              onPressed: _pickDate,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _noteController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Note',
                hintText: 'Optional',
                prefixIcon: Icon(Icons.notes),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool?> showInvestmentEditSheet({
  required BuildContext context,
  required Investment investment,
  MoneyDataSource? dataSource,
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) =>
          InvestmentEditSheet(investment: investment, dataSource: dataSource),
    ),
  );
}

/// Renames an investment or changes its description, open or closed.
class InvestmentEditSheet extends StatefulWidget {
  const InvestmentEditSheet({
    super.key,
    required this.investment,
    this.dataSource,
  });

  final Investment investment;
  final MoneyDataSource? dataSource;

  @override
  State<InvestmentEditSheet> createState() => _InvestmentEditSheetState();
}

class _InvestmentEditSheetState extends State<InvestmentEditSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.investment.name);
    _descriptionController = TextEditingController(
      text: widget.investment.description ?? '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  bool _hasUnsavedChanges() {
    return _nameController.text.trim() != widget.investment.name.trim() ||
        _descriptionController.text.trim() !=
            (widget.investment.description ?? '').trim();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (!_hasUnsavedChanges()) {
      Navigator.of(context).pop(false);
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .updateInvestment(
            investmentId: widget.investment.id,
            name: _nameController.text,
            description: _descriptionController.text,
          );

      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not save the investment. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final closed = widget.investment.status != 'active';
    return AppFormPage(
      title: 'Edit Investment',
      accent: palette.cyan,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      child: Form(
        key: _formKey,
        child: _InvestmentSheetBody(
          title: 'Edit Investment',
          subtitle: closed ? 'Closed investment' : 'Active investment',
          icon: Icons.edit_outlined,
          accent: palette.cyan,
          actionLabel: 'Save Changes',
          isSaving: _isSaving,
          canSave: true,
          error: _error,
          onCancel: () => Navigator.of(context).maybePop(false),
          onSave: _save,
          children: [
            TextFormField(
              key: const ValueKey('investment-edit-name'),
              controller: _nameController,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Investment name',
                prefixIcon: Icon(Icons.work_outline),
              ),
              validator: (value) {
                if ((value ?? '').trim().isEmpty) return 'Enter a name';
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('investment-edit-description'),
              controller: _descriptionController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'Optional',
                prefixIcon: Icon(Icons.subject_outlined),
              ),
            ),
            if (closed) ...[
              const SizedBox(height: 12),
              _InvestmentNotice(
                icon: Icons.lock_outline,
                message:
                    'This investment is closed. To add money or record '
                    'returns again, choose Reopen from its menu.',
                color: palette.cyan,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the current-value form saved.
enum InvestmentValueChange { saved, removed }

/// Where an investment's current value is saved: [source] when it can,
/// else the server directly.
InvestmentValueDataSource investmentValueWriterFor(MoneyDataSource? source) {
  return source is InvestmentValueDataSource
      ? source as InvestmentValueDataSource
      : MoneyRepository(Supabase.instance.client);
}

/// Asks what an active investment is worth today, and from which day.
/// Returns what was saved, or null when nothing was.
Future<InvestmentValueChange?> showInvestmentValueSheet({
  required BuildContext context,
  required InvestmentSummary summary,
  required InvestmentValueDataSource dataSource,
  DateTime Function()? clock,
}) async {
  // AppFormPage closes with false, so the route takes any result.
  final result = await Navigator.of(context).push<Object?>(
    MaterialPageRoute<Object?>(
      fullscreenDialog: true,
      builder: (context) => InvestmentValueSheet(
        summary: summary,
        dataSource: dataSource,
        clock: clock,
      ),
    ),
  );
  return result is InvestmentValueChange ? result : null;
}

/// The current value of an investment (a DPS balance, shares at today's
/// price) and the day it's from, with the estimate it gives. Only an
/// estimate: no money moves.
class InvestmentValueSheet extends StatefulWidget {
  const InvestmentValueSheet({
    super.key,
    required this.summary,
    required this.dataSource,
    this.clock,
  });

  final InvestmentSummary summary;
  final InvestmentValueDataSource dataSource;
  final DateTime Function()? clock;

  @override
  State<InvestmentValueSheet> createState() => _InvestmentValueSheetState();
}

class _InvestmentValueSheetState extends State<InvestmentValueSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _valueController;
  late final String _initialText;
  late final DateTime _initialDay;
  late DateTime _asOf;
  bool _isSaving = false;
  String? _error;

  Investment get _investment => widget.summary.investment;

  DateTime get _today => dateOnly(widget.clock?.call() ?? DateTime.now());

  @override
  void initState() {
    super.initState();
    final value = _investment.currentValue;
    _initialText = value == null ? '' : _amountText(value);
    _valueController = TextEditingController(text: _initialText)
      ..addListener(_changed);
    // Usually typed in on the day it's read off a statement or app.
    _initialDay = _today;
    _asOf = _initialDay;
  }

  @override
  void dispose() {
    _valueController
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool _hasUnsavedChanges() {
    return _valueController.text.trim() != _initialText || _asOf != _initialDay;
  }

  Future<void> _pickDate() async {
    final next = await _pickInvestmentDate(context, _asOf);
    if (next != null) setState(() => _asOf = dateOnly(next));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    await _write(
      value: parseAmount(_valueController.text)!,
      asOf: _asOf,
      change: InvestmentValueChange.saved,
    );
  }

  Future<void> _remove() async {
    final confirmed = await showAppConfirmation(
      context: context,
      title: 'Remove the value?',
      message:
          'The estimated profit or loss goes away until you add a value '
          'again. No money moves.',
      confirmLabel: 'Remove value',
      icon: Icons.backspace_outlined,
    );
    if (!confirmed || !mounted) return;
    await _write(
      value: null,
      asOf: null,
      change: InvestmentValueChange.removed,
    );
  }

  Future<void> _write({
    required double? value,
    required DateTime? asOf,
    required InvestmentValueChange change,
  }) async {
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.dataSource.setInvestmentValue(
        investmentId: _investment.id,
        value: value,
        asOf: asOf,
      );
      if (mounted) Navigator.of(context).pop(change);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () =>
            _error = 'Could not save the value. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final typed = parseAmount(_valueController.text);
    final estimate = InvestmentEstimate.of(
      value: typed ?? 0,
      asOf: _asOf,
      history: widget.summary.history,
    );
    final day = formatLongDate(_asOf);
    final putIn =
        'Put in by $day (minus returns): '
        '${formatMoney(estimate.netPutIn)}.';
    final String preview;
    if (typed == null) {
      preview = '$putIn Type what it is worth to see the estimate.';
    } else {
      final kind = estimate.gain ? 'profit' : 'loss';
      preview = '$putIn Estimated $kind: ${formatEstimate(estimate)}.';
    }
    final palette = context.palette;

    return AppFormPage(
      title: 'Current Value',
      accent: palette.cyan,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      child: Form(
        key: _formKey,
        child: _InvestmentSheetBody(
          title: 'Current Value',
          subtitle: _investment.name,
          icon: Icons.query_stats,
          accent: palette.cyan,
          actionLabel: 'Save Value',
          isSaving: _isSaving,
          canSave: true,
          error: _error,
          onCancel: () => Navigator.of(context).maybePop(false),
          onSave: _save,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.cyan.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.cyan.withValues(alpha: 0.15)),
              ),
              child: TextFormField(
                key: const ValueKey('investment-value'),
                controller: _valueController,
                autofocus: !_investment.hasValue,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
                decoration: InputDecoration(
                  labelText: 'What it is worth',
                  helperText: "A DPS balance, shares at today's price...",
                  prefixText: '\u09F3 ',
                  prefixIcon: Icon(
                    Icons.account_balance_outlined,
                    color: palette.cyan,
                  ),
                ),
                validator: (value) => validateAmount(value, allowZero: true),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Value as of',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            _InvestmentDateButton(
              date: _asOf,
              accent: palette.cyan,
              onPressed: _pickDate,
            ),
            const SizedBox(height: 12),
            AppInlineNotice(
              key: const ValueKey('investment-value-preview'),
              icon: Icons.insights_outlined,
              message: preview,
              color: palette.cyan,
            ),
            const SizedBox(height: 8),
            _InvestmentNotice(
              icon: Icons.info_outline,
              message:
                  'An estimate only: no money moves and no account balance '
                  'changes. Entries after this day are left out until you '
                  'update the value.',
              color: palette.violet,
            ),
            if (_investment.hasValue) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('investment-value-remove'),
                  onPressed: _isSaving ? null : _remove,
                  icon: const Icon(Icons.backspace_outlined, size: 18),
                  label: const Text('Remove value'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// [value] as an amount field shows it: "62000" or "18.5".
String _amountText(double value) {
  final paisa = (value * 100).round();
  if (paisa % 100 == 0) return '${paisa ~/ 100}';
  return (paisa / 100).toStringAsFixed(2);
}

class InvestmentReturnSheet extends StatefulWidget {
  const InvestmentReturnSheet({
    super.key,
    required this.investments,
    required this.accounts,
    this.selectedInvestment,
    this.dataSource,
  });

  final List<Investment> investments;
  final List<AccountBalance> accounts;
  final Investment? selectedInvestment;
  final MoneyDataSource? dataSource;

  @override
  State<InvestmentReturnSheet> createState() => _InvestmentReturnSheetState();
}

class _InvestmentReturnSheetState extends State<InvestmentReturnSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String? _investmentId;
  String? _accountId;
  DateTime _selectedDate = DateTime.now();
  bool _closeInvestment = false;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final selectedId = widget.selectedInvestment?.id;
    final selectedStillExists = widget.investments.any(
      (investment) => investment.id == selectedId,
    );
    _investmentId = selectedStillExists
        ? selectedId
        : (widget.investments.isEmpty ? null : widget.investments.first.id);
    if (widget.accounts.isNotEmpty) {
      _accountId = widget.accounts.first.account.id;
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  bool _hasUnsavedChanges() {
    return _amountController.text.trim().isNotEmpty ||
        _noteController.text.trim().isNotEmpty ||
        _closeInvestment;
  }

  String get _investmentName {
    for (final investment in widget.investments) {
      if (investment.id == _investmentId) return investment.name;
    }
    return 'this investment';
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_closeInvestment) {
      final name = _investmentName;
      final close = await showAppConfirmation(
        context: context,
        title: 'Close $name?',
        message:
            'Recording this return also closes $name. Its profit or loss '
            'becomes final and it moves to your closed investments. You can '
            'reopen it later from its menu on the Investments tab.',
        confirmLabel: 'Record and close',
        icon: Icons.lock_outline,
        color: context.palette.emerald,
      );
      if (!close || !mounted) return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .recordInvestmentReturn(
            investmentId: _investmentId!,
            amount: parseAmount(_amountController.text)!,
            toAccountId: _accountId!,
            occurredAt: _dateWithCurrentTime(_selectedDate),
            closeInvestment: _closeInvestment,
            note: _noteController.text,
          );

      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () =>
            _error = 'Could not record return. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _pickDate() async {
    final next = await _pickInvestmentDate(context, _selectedDate);
    if (next != null) setState(() => _selectedDate = next);
  }

  @override
  Widget build(BuildContext context) {
    final canSave = widget.accounts.isNotEmpty && widget.investments.isNotEmpty;
    final palette = context.palette;

    return AppFormPage(
      title: 'Record Return',
      accent: palette.emerald,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      child: Form(
        key: _formKey,
        child: _InvestmentSheetBody(
          title: 'Record Return',
          subtitle: 'Money coming back from an investment',
          icon: Icons.call_received,
          accent: palette.emerald,
          actionLabel: 'Record Return',
          isSaving: _isSaving,
          canSave: canSave,
          error: _error,
          onCancel: () => Navigator.of(context).maybePop(false),
          onSave: _save,
          children: [
            _InvestmentAmountField(
              controller: _amountController,
              accent: palette.emerald,
            ),
            const SizedBox(height: 16),
            if (widget.investments.isEmpty)
              const _NoInvestmentsNotice()
            else
              DropdownButtonFormField<String>(
                initialValue: _investmentId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Investment',
                  prefixIcon: Icon(Icons.trending_up),
                ),
                items: widget.investments.map((investment) {
                  return DropdownMenuItem(
                    value: investment.id,
                    child: Text(
                      investment.name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }).toList(),
                onChanged: (value) => setState(() => _investmentId = value),
                validator: (value) =>
                    value == null ? 'Select an investment' : null,
              ),
            const SizedBox(height: 12),
            if (widget.accounts.isEmpty)
              const _NoInvestmentAccountsNotice()
            else
              _InvestmentAccountDropdown(
                label: 'To account',
                value: _accountId,
                accounts: widget.accounts,
                accent: palette.emerald,
                onChanged: (value) => setState(() => _accountId = value),
              ),
            const SizedBox(height: 12),
            _InvestmentDateButton(
              date: _selectedDate,
              accent: palette.emerald,
              onPressed: _pickDate,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _noteController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Note',
                hintText: 'Optional',
                prefixIcon: Icon(Icons.notes),
              ),
            ),
            const SizedBox(height: 8),
            Material(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                value: _closeInvestment,
                activeThumbColor: palette.emerald,
                secondary: const Icon(Icons.lock_outline),
                title: const Text('Close after return'),
                subtitle: const Text('Mark this investment as closed'),
                onChanged: (value) => setState(() => _closeInvestment = value),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InvestmentSheetBody extends StatelessWidget {
  const _InvestmentSheetBody({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.actionLabel,
    required this.isSaving,
    required this.canSave,
    required this.error,
    required this.children,
    required this.onCancel,
    required this.onSave,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final String actionLabel;
  final bool isSaving;
  final bool canSave;
  final String? error;
  final List<Widget> children;
  final VoidCallback onCancel;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            key: ValueKey('investment-form-scroll-$actionLabel'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: appFormContentPadding(context),
            children: [
              AppFormHeader(
                title: title,
                subtitle: subtitle,
                icon: icon,
                color: accent,
              ),
              const SizedBox(height: 18),
              ...children,
              if (error != null) ...[
                const SizedBox(height: 12),
                _InvestmentError(message: error!),
              ],
            ],
          ),
        ),
        AppFormActionBar(
          accent: accent,
          saveLabel: actionLabel,
          isSaving: isSaving,
          canSave: canSave,
          onCancel: onCancel,
          onSave: onSave,
        ),
      ],
    );
  }
}

class _InvestmentAmountField extends StatelessWidget {
  const _InvestmentAmountField({
    required this.controller,
    required this.accent,
  });

  final TextEditingController controller;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withValues(alpha: 0.15)),
      ),
      child: TextFormField(
        key: const ValueKey('investment-amount'),
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textInputAction: TextInputAction.next,
        style: Theme.of(
          context,
        ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
        decoration: InputDecoration(
          labelText: 'Amount',
          prefixText: '\u09F3 ',
          prefixIcon: Icon(Icons.payments_outlined, color: accent),
        ),
        validator: validateAmount,
      ),
    );
  }
}

class _InvestmentAccountDropdown extends StatelessWidget {
  const _InvestmentAccountDropdown({
    required this.label,
    required this.value,
    required this.accounts,
    required this.accent,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final List<AccountBalance> accounts;
  final Color accent;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(Icons.account_balance_wallet_outlined, color: accent),
      ),
      items: accounts.map((item) {
        return DropdownMenuItem(
          value: item.account.id,
          child: Text(
            '${item.account.name}  ${formatMoney(item.balance)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      }).toList(),
      onChanged: onChanged,
      validator: (value) => value == null ? 'Select an account' : null,
    );
  }
}

class _InvestmentDateButton extends StatelessWidget {
  const _InvestmentDateButton({
    required this.date,
    required this.accent,
    required this.onPressed,
  });

  final DateTime date;
  final Color accent;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(Icons.calendar_today, color: accent),
        label: Text(
          DateFormat('MMM d, yyyy').format(date),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        style: OutlinedButton.styleFrom(
          alignment: Alignment.centerLeft,
          foregroundColor: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _InvestmentInfoPill extends StatelessWidget {
  const _InvestmentInfoPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.trending_up, color: context.palette.cyan, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  value,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NoInvestmentAccountsNotice extends StatelessWidget {
  const _NoInvestmentAccountsNotice();

  @override
  Widget build(BuildContext context) {
    return const _InvestmentNotice(
      icon: Icons.account_balance_wallet_outlined,
      message:
          'No accounts to use. Add one from Your accounts on the dashboard first.',
    );
  }
}

class _NoInvestmentsNotice extends StatelessWidget {
  const _NoInvestmentsNotice();

  @override
  Widget build(BuildContext context) {
    return const _InvestmentNotice(
      icon: Icons.trending_up,
      message: 'No active investments found.',
    );
  }
}

class _InvestmentNotice extends StatelessWidget {
  const _InvestmentNotice({
    required this.icon,
    required this.message,
    this.color,
  });

  final IconData icon;
  final String message;

  /// Rose unless given.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return AppInlineNotice(
      icon: icon,
      message: message,
      color: color ?? context.palette.rose,
    );
  }
}

class _InvestmentError extends StatelessWidget {
  const _InvestmentError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<DateTime?> _pickInvestmentDate(
  BuildContext context,
  DateTime initialDate,
) {
  final range = pickableDateRange(initialDate);
  return showDatePicker(
    context: context,
    initialDate: initialDate,
    firstDate: range.first,
    lastDate: range.last,
    builder: (context, child) {
      return Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(
            context,
          ).colorScheme.copyWith(primary: context.palette.cyan),
        ),
        child: child!,
      );
    },
  );
}

DateTime _dateWithCurrentTime(DateTime date) {
  final now = DateTime.now();
  return DateTime(
    date.year,
    date.month,
    date.day,
    now.hour,
    now.minute,
    now.second,
  );
}
