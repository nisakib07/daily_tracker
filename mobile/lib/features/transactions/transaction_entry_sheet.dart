import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/category_store.dart';
import '../../core/amount_input.dart';
import '../../core/date_times.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../core/mimi_time.dart';
import '../../core/person_labels.dart';
import '../../data/budget_status.dart';
import '../../data/money_repository.dart';
import '../../data/quick_add_shortcut_store.dart';
import '../../models/money_models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/overspend_notice.dart';

enum TransactionEntryKind { income, expense, transfer }

/// How much of the screen above the keyboard a new entry needs to keep its
/// header in sight along with the app bar, the quick add shortcuts, the
/// amount and the Save row. Less than this, as on a small phone, and the
/// header steps aside while the keyboard is up.
const _roomForHeaderWithKeyboard = 380.0;

List<Color> _quickAddShortcutColors(AppPalette palette) => [
  palette.amber,
  palette.cyan,
  palette.rose,
  palette.teal,
  palette.emerald,
  palette.violet,
];

Future<bool?> showTransactionEntrySheet({
  required BuildContext context,
  required TransactionEntryKind kind,
  required List<AccountBalance> accounts,
  MoneyDataSource? dataSource,
  DateTime? initialDate,
  List<Budget> budgets = const [],
  List<TransactionRecord> transactions = const [],
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) {
        return TransactionEntrySheet(
          kind: kind,
          accounts: accounts,
          dataSource: dataSource,
          initialDate: initialDate,
          budgets: budgets,
          transactions: transactions,
        );
      },
    ),
  );
}

/// Where the account the last expense or income was saved to is kept, so
/// the next one starts there. Kept on this phone only.
const lastEntryAccountKey = 'dmt_last_entry_account_id';

/// Where the category the last expense or income was saved under is kept,
/// one key per kind, so the next entry starts there.
const lastExpenseCategoryKey = 'dmt_last_expense_category';
const lastIncomeCategoryKey = 'dmt_last_income_category';

Future<bool?> showEditTransactionSheet({
  required BuildContext context,
  required TransactionRecord transaction,
  required List<AccountBalance> accounts,
  required List<Person> people,
  MoneyDataSource? dataSource,
  Future<String?> Function(BuildContext context)? onRepeat,
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) {
        return EditTransactionSheet(
          transaction: transaction,
          accounts: accounts,
          people: people,
          dataSource: dataSource,
          onRepeat: onRepeat,
        );
      },
    ),
  );
}

class TransactionEntrySheet extends StatefulWidget {
  const TransactionEntrySheet({
    super.key,
    required this.kind,
    required this.accounts,
    this.dataSource,
    this.initialDate,
    this.budgets = const [],
    this.transactions = const [],
  });

  final TransactionEntryKind kind;
  final List<AccountBalance> accounts;
  final MoneyDataSource? dataSource;

  /// Budgets and transactions so far, to warn when an expense takes its
  /// category over budget.
  final List<Budget> budgets;
  final List<TransactionRecord> transactions;

  /// The day the entry starts on, such as the day being viewed on the
  /// dashboard. Today when not given or when it's a future day.
  final DateTime? initialDate;

  @override
  State<TransactionEntrySheet> createState() => _TransactionEntrySheetState();
}

class _TransactionEntrySheetState extends State<TransactionEntrySheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _amountFocus = FocusNode();
  final _noteController = TextEditingController();
  final _scrollController = ScrollController();

  String? _primaryAccountId;
  String? _toAccountId;
  String? _category;
  List<String> _categories = const [];
  List<QuickAddShortcut> _quickAddShortcuts = const [];
  DateTime _selectedDate = DateTime.now();
  bool _isSaving = false;
  String? _error;

  /// Entries saved with "Save and add another" while the form stayed open.
  /// They aren't in [TransactionEntrySheet.accounts] or its transactions
  /// yet, so balances and budget warnings add them in.
  final List<TransactionRecord> _savedHere = [];
  String? _savedMessage;

  // What the form started with, to tell whether leaving would lose
  // anything the user picked or typed.
  String? _initialAccountId;
  String? _initialToAccountId;
  String? _initialCategory;
  late DateTime _initialDate;

  bool get _isIncome => widget.kind == TransactionEntryKind.income;
  bool get _isExpense => widget.kind == TransactionEntryKind.expense;
  bool get _isTransfer => widget.kind == TransactionEntryKind.transfer;

  Color get _accent {
    final palette = context.palette;
    if (_isIncome) return palette.emerald;
    if (_isExpense) return palette.rose;
    return palette.cyan;
  }

  IconData get _heroIcon {
    if (_isIncome) return Icons.south_west;
    if (_isExpense) return Icons.north_east;
    return Icons.swap_horiz;
  }

  String get _title {
    if (_isIncome) return 'Add Income';
    if (_isExpense) return 'Add Expense';
    return 'Transfer';
  }

  String get _accountLabel {
    if (_isIncome) return 'To account';
    if (_isExpense) return 'From account';
    return 'From account';
  }

  @override
  void initState() {
    super.initState();
    if (widget.accounts.isNotEmpty) {
      _primaryAccountId = widget.accounts.first.account.id;
      if (_isTransfer && widget.accounts.length > 1) {
        _toAccountId = widget.accounts[1].account.id;
      }
    }
    if (!_isTransfer) {
      _categories = _defaultCategories;
      _category = _categories.first;
      _loadCategories();
    }
    if (_isExpense) {
      _loadQuickAddShortcuts();
    }
    final initialDate = widget.initialDate;
    // Only an earlier day: today keeps the current time, and a future day
    // falls back to today.
    if (initialDate != null &&
        !DateUtils.isSameDay(initialDate, _selectedDate) &&
        initialDate.isBefore(_selectedDate)) {
      _selectedDate = initialDate;
    }
    if (!_isTransfer && widget.accounts.length > 1) {
      _loadLastAccount();
    }
    _initialAccountId = _primaryAccountId;
    _initialToAccountId = _toAccountId;
    _initialCategory = _category;
    _initialDate = _selectedDate;
    MimiTime.instance.enabled.addListener(_onMimiTimeChanged);
  }

  @override
  void dispose() {
    MimiTime.instance.enabled.removeListener(_onMimiTimeChanged);
    _amountController.dispose();
    _amountFocus.dispose();
    _noteController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Whether the header has room. With the keyboard up on a short phone it
  /// gives its room to the shortcuts and the amount, which then stay in
  /// sight; the app bar still says what the form is.
  bool _showHeader(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    if (keyboard <= 0) return true;
    final aboveKeyboard =
        MediaQuery.sizeOf(context).height -
        keyboard -
        MediaQuery.paddingOf(context).top;
    return aboveKeyboard >= _roomForHeaderWithKeyboard;
  }

  bool _hasUnsavedChanges() {
    return _amountController.text.trim().isNotEmpty ||
        _noteController.text.trim().isNotEmpty ||
        _primaryAccountId != _initialAccountId ||
        _toAccountId != _initialToAccountId ||
        _category != _initialCategory ||
        !DateUtils.isSameDay(_selectedDate, _initialDate);
  }

  void _onMimiTimeChanged() {
    if (mounted) setState(() {});
  }

  /// Whether this expense will be saved under Mimi (see MimiTime).
  bool get _mimiTime => _isExpense && MimiTime.instance.isOn;

  List<String> get _defaultCategories {
    if (_isIncome) return defaultIncomeCategories;
    if (_isExpense) return defaultExpenseCategories;
    return const [];
  }

  Future<void> _loadCategories() async {
    final kind = _isIncome ? CategoryKind.income : CategoryKind.expense;
    final categories = await CategoryStore().loadMerged(kind);
    final last = await _lastCategory();
    if (!mounted) return;
    setState(() {
      final untouched = _category == _initialCategory;
      _categories = categories;
      // Start on the category the last entry used, if it's still listed
      // and nothing (a shortcut, the user) picked one meanwhile.
      if (untouched && last != null && categories.contains(last)) {
        _category = last;
      }
      // The built-in shown before the list loaded may have been removed or
      // renamed since. The dropdown's value has to be one of its items, and
      // saving under the old name would bring that name back.
      if (!categories.contains(_category)) {
        _category = categories.isEmpty ? null : categories.first;
      }
      if (untouched) _initialCategory = _category;
    });
  }

  String get _lastCategoryKey =>
      _isIncome ? lastIncomeCategoryKey : lastExpenseCategoryKey;

  Future<String?> _lastCategory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_lastCategoryKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadQuickAddShortcuts() async {
    final shortcuts = await QuickAddShortcutStore().load();
    if (!mounted) return;
    setState(() => _quickAddShortcuts = shortcuts);
  }

  /// Starts on the account the last expense or income was saved to, if it
  /// still exists, instead of always the first one.
  Future<void> _loadLastAccount() async {
    String? saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = prefs.getString(lastEntryAccountKey);
    } catch (_) {
      return;
    }
    if (!mounted || saved == null) return;
    final exists = widget.accounts.any((item) => item.account.id == saved);
    // A shortcut or the user may already have picked one.
    final untouched = _primaryAccountId == _initialAccountId;
    if (!exists || !untouched) return;
    setState(() {
      _primaryAccountId = saved;
      _initialAccountId = saved;
    });
  }

  /// Remembers the account and category for the next entry.
  Future<void> _rememberChoices({
    required String accountId,
    String? category,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(lastEntryAccountKey, accountId);
      if (category != null) await prefs.setString(_lastCategoryKey, category);
    } catch (_) {
      // Only a convenience for next time: the entry itself was saved.
    }
  }

  /// The accounts with entries saved from this form so far counted in.
  List<AccountBalance> get _accounts {
    if (_savedHere.isEmpty) return widget.accounts;
    return [
      for (final item in widget.accounts)
        AccountBalance(
          account: item.account,
          balance: _savedHere.fold(item.balance, (balance, saved) {
            if (saved.toAccountId == item.account.id) balance += saved.amount;
            if (saved.fromAccountId == item.account.id) balance -= saved.amount;
            return balance;
          }),
        ),
    ];
  }

  /// The category this expense is saved under: Mimi during Mimi time.
  String? get _savedCategory {
    final category = _category;
    if (category == null || !_mimiTime) return category;
    return MimiTime.apply(category: category, note: '').category;
  }

  Future<void> _save({bool addAnother = false}) async {
    if (!_formKey.currentState!.validate()) return;

    final amount = parseAmount(_amountController.text)!;
    final occurredAt = _dateWithCurrentTime(_selectedDate);
    final repository =
        widget.dataSource ?? MoneyRepository(Supabase.instance.client);

    setState(() {
      _isSaving = true;
      _error = null;
      _savedMessage = null;
    });

    try {
      String? savedCategory;
      if (_isIncome) {
        savedCategory = _category!;
        await repository.createMoneyIn(
          amount: amount,
          accountId: _primaryAccountId!,
          category: savedCategory,
          occurredAt: occurredAt,
          note: _noteController.text,
        );
      } else if (_isExpense) {
        final saved = _mimiTime
            ? MimiTime.apply(category: _category!, note: _noteController.text)
            : (category: _category!, note: _noteController.text);
        savedCategory = saved.category;
        await repository.createMoneyOut(
          amount: amount,
          accountId: _primaryAccountId!,
          category: saved.category,
          occurredAt: occurredAt,
          note: saved.note,
        );
      } else {
        await repository.createTransfer(
          amount: amount,
          fromAccountId: _primaryAccountId!,
          toAccountId: _toAccountId!,
          occurredAt: occurredAt,
          note: _noteController.text,
        );
      }
      if (!_isTransfer) {
        await _rememberChoices(
          accountId: _primaryAccountId!,
          category: _category,
        );
      }

      if (!mounted) return;
      if (!addAnother) {
        Navigator.of(context).pop(true);
        return;
      }
      _readyForNext(
        TransactionRecord(
          id: 'saved-here-${_savedHere.length}',
          type: _isIncome
              ? 'income'
              : _isExpense
              ? 'expense'
              : 'transfer',
          amount: amount,
          fromAccountId: _isIncome ? null : _primaryAccountId,
          toAccountId: _isIncome
              ? _primaryAccountId
              : _isTransfer
              ? _toAccountId
              : null,
          category: savedCategory,
          occurredAt: occurredAt,
          createdAt: DateTime.now(),
        ),
      );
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

  /// After "Save and add another": clears the amount and note for the next
  /// entry, keeping the account, category and day, which are usually the
  /// same for a run of receipts.
  void _readyForNext(TransactionRecord saved) {
    setState(() {
      _savedHere.add(saved);
      final count = _savedHere.length;
      final category = saved.category;
      _savedMessage =
          'Saved ${formatMoney(saved.amount)}'
          '${category == null ? '' : ' in $category'}. '
          '${count == 1 ? 'Add the next one.' : '$count saved so far.'}';
      _amountController.clear();
      _noteController.clear();
      _initialAccountId = _primaryAccountId;
      _initialToAccountId = _toAccountId;
      _initialCategory = _category;
      _initialDate = _selectedDate;
    });
    // Back to the top, where the shortcuts sit above the amount.
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }
    _amountFocus.requestFocus();
  }

  Future<void> _pickDate() async {
    final range = pickableDateRange(_selectedDate);
    final next = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: range.first,
      lastDate: range.last,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(
              context,
            ).colorScheme.copyWith(primary: _accent),
          ),
          child: child!,
        );
      },
    );

    if (next != null) {
      setState(() => _selectedDate = next);
    }
  }

  void _applyShortcut(QuickAddShortcut shortcut) {
    setState(() {
      // A shortcut always files under its own category. If that category
      // was removed from the list, it's added back for this entry so the
      // dropdown shows what will be saved, instead of silently keeping
      // whatever was selected before.
      final listed = _categories.where(shortcut.hasCategory);
      if (listed.isNotEmpty) {
        _category = listed.first;
      } else {
        _categories = [shortcut.category, ..._categories];
        _category = shortcut.category;
      }
      _noteController.text = shortcut.subCategory;
      _amountController.text = shortcut.amount == null
          ? ''
          : _amountText(shortcut.amount!);

      if (widget.accounts.any(
        (item) => item.account.id == shortcut.accountId,
      )) {
        _primaryAccountId = shortcut.accountId;
      }
    });
    if (shortcut.amount == null) {
      // Only the amount is left to type, so the cursor goes there.
      _amountFocus.requestFocus();
    } else {
      // Everything is filled in: the keyboard goes away, leaving Save.
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSave =
        widget.accounts.isNotEmpty &&
        (!_isTransfer || widget.accounts.length > 1);

    final accounts = _accounts;
    final showShortcuts =
        _isExpense &&
        _quickAddShortcuts.isNotEmpty &&
        widget.accounts.isNotEmpty;

    return AppFormPage(
      title: _title,
      accent: _accent,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      closeResult: _savedHere.isNotEmpty,
      child: Form(
        key: _formKey,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: appFormContentPadding(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Always one slot, so the fields below keep their place
                    // (and the amount its focus) when the header steps
                    // aside for the keyboard.
                    if (_showHeader(context))
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: showShortcuts ? 14 : 18,
                        ),
                        child: AppFormHeader(
                          title: _title,
                          subtitle: DateFormat(
                            'EEEE, MMM d',
                          ).format(_selectedDate),
                          icon: _heroIcon,
                          color: _accent,
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    // Above the amount, so they stay in sight while the
                    // keyboard is up.
                    if (showShortcuts) ...[
                      _QuickAddShortcuts(
                        shortcuts: _quickAddShortcuts,
                        onSelect: _applyShortcut,
                      ),
                      const SizedBox(height: 12),
                    ],
                    _AmountField(
                      controller: _amountController,
                      focusNode: _amountFocus,
                      color: _accent,
                      autofocus: true,
                    ),
                    if (_savedMessage case final message?) ...[
                      const SizedBox(height: 12),
                      AppInlineNotice(
                        key: const ValueKey('entry-saved-notice'),
                        icon: Icons.check_circle_outline,
                        message: message,
                        color: context.palette.emerald,
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (widget.accounts.isEmpty)
                      const _NoAccountsNotice()
                    else ...[
                      _AccountDropdown(
                        label: _accountLabel,
                        value: _primaryAccountId,
                        accounts: accounts,
                        color: _accent,
                        disabledAccountId: _toAccountId,
                        onChanged: (value) {
                          setState(() => _primaryAccountId = value);
                        },
                      ),
                      if (!_isIncome)
                        OverspendNotice(
                          controller: _amountController,
                          account: accountBalanceById(
                            accounts,
                            _primaryAccountId,
                          ),
                        ),
                      if (_isTransfer) ...[
                        const SizedBox(height: 12),
                        if (widget.accounts.length < 2)
                          const _TransferNeedsTwoAccountsNotice()
                        else ...[
                          _TransferPath(
                            from: _accountName(_primaryAccountId),
                            to: _accountName(_toAccountId),
                          ),
                          const SizedBox(height: 12),
                          _AccountDropdown(
                            label: 'To account',
                            value: _toAccountId,
                            accounts: accounts,
                            color: _accent,
                            disabledAccountId: _primaryAccountId,
                            onChanged: (value) {
                              setState(() => _toAccountId = value);
                            },
                          ),
                        ],
                      ],
                      if (!_isTransfer) ...[
                        if (_mimiTime) ...[
                          const SizedBox(height: 12),
                          AppInlineNotice(
                            key: const ValueKey('mimi-time-notice'),
                            icon: Icons.favorite_outline,
                            message:
                                'Mimi time is on, so this expense is saved '
                                'under Mimi. What it was for goes at the '
                                'start of its note.',
                            color: context.palette.violet,
                          ),
                        ],
                        const SizedBox(height: 12),
                        _CategoryDropdown(
                          value: _category,
                          categories: _categories,
                          label: _mimiTime ? 'What for' : 'Category',
                          onChanged: (value) {
                            setState(() => _category = value);
                          },
                        ),
                        if (_isExpense)
                          _BudgetNotice(
                            controller: _amountController,
                            budgets: widget.budgets,
                            transactions: [
                              ...widget.transactions,
                              ..._savedHere,
                            ],
                            category: _savedCategory,
                            date: _selectedDate,
                          ),
                      ],
                      const SizedBox(height: 12),
                      _DateButton(
                        date: _selectedDate,
                        color: _accent,
                        onPressed: _pickDate,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _noteController,
                        minLines: 2,
                        maxLines: 3,
                        textInputAction: TextInputAction.newline,
                        decoration: const InputDecoration(
                          labelText: 'Note',
                          hintText: 'Optional',
                          prefixIcon: Icon(Icons.notes),
                        ),
                      ),
                    ],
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
              accent: _accent,
              saveLabel: _title,
              isSaving: _isSaving,
              canSave: canSave,
              onCancel: () => Navigator.of(context).maybePop(false),
              onSave: _save,
              onSaveAndAddAnother: () => _save(addAnother: true),
            ),
          ],
        ),
      ),
    );
  }

  String? _accountName(String? accountId) {
    if (accountId == null) return null;
    for (final item in widget.accounts) {
      if (item.account.id == accountId) return item.account.name;
    }
    return null;
  }
}

class EditTransactionSheet extends StatefulWidget {
  const EditTransactionSheet({
    super.key,
    required this.transaction,
    required this.accounts,
    required this.people,
    this.dataSource,
    this.onRepeat,
  });

  final TransactionRecord transaction;
  final List<AccountBalance> accounts;
  final List<Person> people;
  final MoneyDataSource? dataSource;

  /// Sets up a recurring entry like this one (Repeat this). Returns what to
  /// say once one was saved, or null. Not offered when null.
  final Future<String?> Function(BuildContext context)? onRepeat;

  @override
  State<EditTransactionSheet> createState() => _EditTransactionSheetState();
}

class _EditTransactionSheetState extends State<EditTransactionSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  String? _accountId;
  String? _toAccountId;
  String? _personId;
  String? _category;
  List<String> _categories = const [];
  late DateTime _selectedDate;
  bool _isSaving = false;
  String? _error;
  String? _repeatNotice;

  // What the form started with, to tell whether leaving would lose an edit.
  String? _originalAccountId;
  String? _originalToAccountId;
  String? _originalPersonId;
  String? _originalCategory;

  TransactionRecord get _transaction => widget.transaction;
  bool get _isTransfer => _transaction.type == 'transfer';
  bool get _isLoanRelated {
    return const {
      'lend',
      'borrow',
      'repay',
      'receive',
    }.contains(_transaction.type);
  }

  bool get _isInvestmentRelated {
    return const {'invest', 'invest_return'}.contains(_transaction.type);
  }

  bool get _showCategory {
    return !_isTransfer && !_isLoanRelated && !_isInvestmentRelated;
  }

  bool get _showPerson {
    return _isLoanRelated || (!_isTransfer && !_isInvestmentRelated);
  }

  Color get _accent {
    final palette = context.palette;
    if (_isTransfer) return palette.cyan;
    if (_transaction.isIncomeLike) return palette.emerald;
    return palette.rose;
  }

  IconData get _heroIcon {
    return switch (_transaction.type) {
      'income' => Icons.south_west,
      'expense' => Icons.north_east,
      'transfer' => Icons.swap_horiz,
      'lend' => Icons.person_remove_alt_1,
      'borrow' => Icons.person_add_alt_1,
      'repay' => Icons.call_made,
      'receive' => Icons.call_received,
      'invest' => Icons.trending_up,
      'invest_return' => Icons.savings_outlined,
      _ => Icons.receipt_long,
    };
  }

  String get _typeLabel {
    return switch (_transaction.type) {
      'income' => 'Income',
      'expense' => 'Expense',
      'transfer' => 'Transfer',
      'lend' => 'Loan Given',
      'borrow' => 'Borrowed',
      'repay' => 'Loan Repaid',
      'receive' => 'Loan Received',
      'invest' => 'Investment',
      'invest_return' => 'Investment Return',
      _ => 'Transaction',
    };
  }

  String get _accountLabel {
    if (_isTransfer) return 'From account';
    if (_transaction.isIncomeLike) return 'To account';
    return 'From account';
  }

  @override
  void initState() {
    super.initState();
    _amountController.text = _amountText(_transaction.amount);
    _noteController.text = _transaction.note ?? '';
    _selectedDate = _transaction.displayDate;
    _accountId = _initialAccountId();
    _toAccountId = _transaction.toAccountId;
    _personId = _transaction.personId;

    if (!_hasAccount(_accountId)) {
      _accountId = widget.accounts.isEmpty
          ? null
          : widget.accounts.first.account.id;
    }

    if (_isTransfer) {
      if (!_hasAccount(_toAccountId) || _toAccountId == _accountId) {
        _toAccountId = _firstAccountExcept(_accountId);
      }
    } else {
      _toAccountId = null;
    }

    if (!_hasPerson(_personId)) {
      _personId = null;
    }

    if (_showCategory) {
      _category = _transaction.category ?? _defaultCategory();
      _categories = _withCurrentCategory(_defaultCategoryList);
      _loadCategories();
    }
    _originalAccountId = _accountId;
    _originalToAccountId = _toAccountId;
    _originalPersonId = _personId;
    _originalCategory = _category;
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  bool _hasUnsavedChanges() {
    return _amountController.text != _amountText(_transaction.amount) ||
        _noteController.text != (_transaction.note ?? '') ||
        _accountId != _originalAccountId ||
        _toAccountId != _originalToAccountId ||
        _personId != _originalPersonId ||
        _category != _originalCategory ||
        !DateUtils.isSameDay(_selectedDate, _transaction.displayDate);
  }

  List<String> get _defaultCategoryList {
    if (_transaction.isIncomeLike) return defaultIncomeCategories;
    if (_transaction.isExpenseLike) return defaultExpenseCategories;
    return const [];
  }

  // The transaction's saved category may be a legacy/custom value that
  // isn't in the default or merged list; the dropdown requires its value
  // to be one of its items, so make sure it's always included.
  List<String> _withCurrentCategory(List<String> categories) {
    if (_category == null || categories.contains(_category)) {
      return categories;
    }
    return [_category!, ...categories];
  }

  Future<void> _loadCategories() async {
    final kind = _transaction.isIncomeLike
        ? CategoryKind.income
        : CategoryKind.expense;
    final categories = await CategoryStore().loadMerged(kind);
    if (!mounted) return;
    setState(() {
      final untouched = _category == _originalCategory;
      // A transaction saved without a category starts on the first one in
      // the user's list, not on a built-in they may have removed. One saved
      // with a category keeps it, even if it's no longer in the list.
      if (_transaction.category == null && !categories.contains(_category)) {
        _category = categories.isEmpty ? null : categories.first;
      }
      if (untouched) _originalCategory = _category;
      _categories = _withCurrentCategory(categories);
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_isTransfer && _accountId == _toAccountId) {
      setState(() => _error = 'Choose two different accounts for a transfer.');
      return;
    }
    if (_isLoanRelated && (_personId == null || _personId!.isEmpty)) {
      setState(() => _error = 'Select a person for this loan entry.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .updateTransaction(
            transaction: _transaction,
            amount: parseAmount(_amountController.text)!,
            accountId: _accountId!,
            toAccountId: _isTransfer ? _toAccountId : null,
            personId: _showPerson ? _personId : _transaction.personId,
            category: _showCategory ? _category : _transaction.category,
            note: _noteController.text,
            occurredAt: _dateWithOriginalTime(
              _selectedDate,
              _transaction.occurredAt,
            ),
          );

      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = 'Could not save changes. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _pickDate() async {
    final range = pickableDateRange(_selectedDate);
    final next = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: range.first,
      lastDate: range.last,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(
              context,
            ).colorScheme.copyWith(primary: _accent),
          ),
          child: child!,
        );
      },
    );

    if (next != null) {
      setState(() => _selectedDate = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSave =
        widget.accounts.isNotEmpty &&
        (!_isTransfer || widget.accounts.length > 1) &&
        (!_isLoanRelated || widget.people.isNotEmpty);

    return AppFormPage(
      title: 'Edit Transaction',
      accent: _accent,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      actions: [
        if (widget.onRepeat != null && _repeatable)
          IconButton(
            key: const ValueKey('transaction-repeat'),
            tooltip: 'Repeat this',
            onPressed: _isSaving ? null : _repeat,
            icon: Icon(Icons.event_repeat, color: _accent),
          ),
      ],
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
                      title: 'Edit Transaction',
                      subtitle: DateFormat(
                        'EEEE, MMM d',
                      ).format(DateTime.now()),
                      icon: _heroIcon,
                      color: _accent,
                    ),
                    const SizedBox(height: 12),
                    _TypePill(
                      label: _typeLabel,
                      icon: _heroIcon,
                      color: _accent,
                    ),
                    const SizedBox(height: 18),
                    _AmountField(controller: _amountController, color: _accent),
                    const SizedBox(height: 16),
                    if (widget.accounts.isEmpty)
                      const _NoAccountsNotice()
                    else ...[
                      _AccountDropdown(
                        label: _accountLabel,
                        value: _accountId,
                        accounts: widget.accounts,
                        color: _accent,
                        disabledAccountId: _isTransfer ? _toAccountId : null,
                        onChanged: (value) {
                          setState(() => _accountId = value);
                        },
                      ),
                      if (_isTransfer || _transaction.isExpenseLike)
                        OverspendNotice(
                          controller: _amountController,
                          account: accountBalanceById(
                            widget.accounts,
                            _accountId,
                          ),
                          // The saved amount already left this account; only
                          // a bigger amount takes more.
                          alreadyTaken: _transaction.fromAccountId == _accountId
                              ? _transaction.amount
                              : 0,
                        ),
                      if (_isTransfer) ...[
                        const SizedBox(height: 12),
                        _TransferPath(
                          from: _accountName(_accountId),
                          to: _accountName(_toAccountId),
                        ),
                        const SizedBox(height: 12),
                        _AccountDropdown(
                          label: 'To account',
                          value: _toAccountId,
                          accounts: widget.accounts,
                          color: _accent,
                          disabledAccountId: _accountId,
                          onChanged: (value) {
                            setState(() => _toAccountId = value);
                          },
                        ),
                      ],
                      if (_showCategory) ...[
                        const SizedBox(height: 12),
                        _CategoryDropdown(
                          value: _category,
                          categories: _categories,
                          onChanged: (value) {
                            setState(() => _category = value);
                          },
                        ),
                      ],
                      if (_showPerson) ...[
                        const SizedBox(height: 12),
                        if (_isLoanRelated && widget.people.isEmpty)
                          const _NoPeopleNotice()
                        else
                          _PersonDropdown(
                            value: _personId,
                            people: widget.people,
                            color: _accent,
                            requiredPerson: _isLoanRelated,
                            onChanged: (value) {
                              setState(() => _personId = value);
                            },
                          ),
                      ],
                      const SizedBox(height: 12),
                      _DateButton(
                        date: _selectedDate,
                        color: _accent,
                        onPressed: _pickDate,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _noteController,
                        minLines: 2,
                        maxLines: 3,
                        textInputAction: TextInputAction.newline,
                        decoration: const InputDecoration(
                          labelText: 'Note',
                          hintText: 'Optional',
                          prefixIcon: Icon(Icons.notes),
                        ),
                      ),
                    ],
                    if (_repeatNotice != null) ...[
                      const SizedBox(height: 12),
                      AppInlineNotice(
                        key: const ValueKey('transaction-repeat-notice'),
                        icon: Icons.event_repeat,
                        message: _repeatNotice!,
                        color: _accent,
                      ),
                    ],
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
              accent: _accent,
              saveLabel: 'Save Changes',
              isSaving: _isSaving,
              canSave: canSave,
              onCancel: () => Navigator.of(context).maybePop(false),
              onSave: _save,
            ),
          ],
        ),
      ),
    );
  }

  /// Income, expense and transfer can repeat; loans and investments can't.
  bool get _repeatable =>
      const {'income', 'expense', 'transfer'}.contains(_transaction.type);

  Future<void> _repeat() async {
    final message = await widget.onRepeat!(context);
    if (!mounted || message == null) return;
    setState(() => _repeatNotice = message);
  }

  String? _initialAccountId() {
    if (_isTransfer || _transaction.isExpenseLike) {
      return _transaction.fromAccountId ?? _transaction.toAccountId;
    }
    return _transaction.toAccountId ?? _transaction.fromAccountId;
  }

  String _defaultCategory() {
    if (_transaction.isIncomeLike) return defaultIncomeCategories.first;
    if (_transaction.isExpenseLike) return defaultExpenseCategories.first;
    return _typeLabel;
  }

  String? _accountName(String? accountId) {
    if (accountId == null) return null;
    for (final item in widget.accounts) {
      if (item.account.id == accountId) return item.account.name;
    }
    return null;
  }

  bool _hasAccount(String? accountId) {
    return accountId != null &&
        widget.accounts.any((item) => item.account.id == accountId);
  }

  String? _firstAccountExcept(String? accountId) {
    for (final item in widget.accounts) {
      if (item.account.id != accountId) return item.account.id;
    }
    return null;
  }

  bool _hasPerson(String? personId) {
    return personId != null &&
        widget.people.any((person) => person.id == personId);
  }
}

class _TypePill extends StatelessWidget {
  const _TypePill({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: color.withValues(alpha: 0.18)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AmountField extends StatelessWidget {
  const _AmountField({
    required this.controller,
    required this.color,
    this.autofocus = false,
    this.focusNode,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final Color color;

  /// Opens the keyboard on the amount, the first thing typed in a new
  /// entry. Off when editing, where the amount is usually left alone.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final amount = parseAmount(value.text) ?? 0;
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withValues(alpha: 0.16)),
          ),
          child: TextFormField(
            controller: controller,
            focusNode: focusNode,
            autofocus: autofocus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.next,
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: '\u09F3 ',
              suffixText: amount > 0 ? formatMoney(amount) : null,
              suffixStyle: TextStyle(color: color, fontWeight: FontWeight.w700),
              filled: true,
            ),
            validator: validateAmount,
          ),
        );
      },
    );
  }
}

class _AccountDropdown extends StatelessWidget {
  const _AccountDropdown({
    required this.label,
    required this.value,
    required this.accounts,
    required this.color,
    required this.onChanged,
    this.disabledAccountId,
  });

  final String label;
  final String? value;
  final List<AccountBalance> accounts;
  final Color color;
  final ValueChanged<String?> onChanged;
  final String? disabledAccountId;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(Icons.account_balance_wallet_outlined, color: color),
      ),
      items: accounts.map((item) {
        final disabled = item.account.id == disabledAccountId;
        return DropdownMenuItem(
          value: item.account.id,
          enabled: !disabled,
          child: Text(
            '${item.account.name}  ${formatMoney(item.balance)}',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: disabled
                ? TextStyle(color: Theme.of(context).disabledColor)
                : null,
          ),
        );
      }).toList(),
      onChanged: onChanged,
      validator: (value) => value == null ? 'Select an account' : null,
    );
  }
}

class _PersonDropdown extends StatelessWidget {
  const _PersonDropdown({
    required this.value,
    required this.people,
    required this.color,
    required this.requiredPerson,
    required this.onChanged,
  });

  final String? value;
  final List<Person> people;
  final Color color;
  final bool requiredPerson;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final labels = personLabels(people);
    return DropdownButtonFormField<String>(
      initialValue: requiredPerson ? value : value ?? '',
      isExpanded: true,
      decoration: InputDecoration(
        labelText: requiredPerson ? 'Person' : 'Person',
        helperText: requiredPerson ? null : 'Optional',
        prefixIcon: Icon(Icons.person_outline, color: color),
      ),
      items: [
        if (!requiredPerson)
          const DropdownMenuItem(value: '', child: Text('No person')),
        ...people.map((person) {
          return DropdownMenuItem(
            value: person.id,
            child: Text(
              labels[person.id] ?? person.name,
              overflow: TextOverflow.ellipsis,
            ),
          );
        }),
      ],
      onChanged: (value) =>
          onChanged(value == null || value.isEmpty ? null : value),
      validator: (value) {
        if (requiredPerson && (value == null || value.isEmpty)) {
          return 'Select a person';
        }
        return null;
      },
    );
  }
}

class _QuickAddShortcuts extends StatelessWidget {
  const _QuickAddShortcuts({required this.shortcuts, required this.onSelect});

  final List<QuickAddShortcut> shortcuts;
  final ValueChanged<QuickAddShortcut> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = _quickAddShortcutColors(context.palette);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final chips = SingleChildScrollView(
      key: const ValueKey('quick-add-scroll'),
      scrollDirection: Axis.horizontal,
      // Room to scroll the last chip clear of the fade at the end.
      padding: const EdgeInsets.only(right: _quickAddFade),
      child: Row(
        children: [
          for (var i = 0; i < shortcuts.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _QuickAddChip(
              shortcut: shortcuts[i],
              color: colors[i % colors.length],
              onSelect: onSelect,
            ),
          ],
        ],
      ),
    );

    return Row(
      key: const ValueKey('quick-add-row'),
      children: [
        Tooltip(
          message: 'Quick add',
          excludeFromSemantics: true,
          child: Icon(
            Icons.bolt,
            size: 20,
            color: muted,
            semanticLabel: 'Quick add',
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          // Scrolling the shortcuts sideways isn't dragging the form, which
          // would put the keyboard away.
          child: NotificationListener<ScrollNotification>(
            onNotification: (_) => true,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: _fadeAtEnd,
              child: chips,
            ),
          ),
        ),
      ],
    );
  }

  /// Fades the chips out at the end of the row, a hint that it scrolls.
  static Shader _fadeAtEnd(Rect bounds) {
    final start = (1 - _quickAddFade / bounds.width).clamp(0.0, 1.0);
    return LinearGradient(
      colors: const [Colors.black, Colors.black, Colors.transparent],
      stops: [0, start, 1],
    ).createShader(bounds);
  }
}

/// How wide the fade at the end of the quick add row is.
const _quickAddFade = 20.0;

class _QuickAddChip extends StatelessWidget {
  const _QuickAddChip({
    required this.shortcut,
    required this.color,
    required this.onSelect,
  });

  final QuickAddShortcut shortcut;
  final Color color;
  final ValueChanged<QuickAddShortcut> onSelect;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(shortcut.subCategory),
      labelStyle: TextStyle(color: color, fontWeight: FontWeight.w800),
      backgroundColor: color.withValues(alpha: 0.1),
      side: BorderSide(color: color.withValues(alpha: 0.24)),
      onPressed: () => onSelect(shortcut),
    );
  }
}

class _CategoryDropdown extends StatelessWidget {
  const _CategoryDropdown({
    required this.value,
    required this.categories,
    required this.onChanged,
    this.label = 'Category',
  });

  final String? value;
  final List<String> categories;
  final ValueChanged<String?> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.sell_outlined),
      ),
      items: categories.map((category) {
        return DropdownMenuItem(
          value: category,
          child: Text(category, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
      }).toList(),
      onChanged: onChanged,
      validator: (value) => value == null ? 'Select a category' : null,
    );
  }
}

class _DateButton extends StatelessWidget {
  const _DateButton({
    required this.date,
    required this.color,
    required this.onPressed,
  });

  final DateTime date;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(Icons.calendar_today, color: color),
      label: Text(DateFormat('MMM d, yyyy').format(date)),
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        foregroundColor: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }
}

class _TransferPath extends StatelessWidget {
  const _TransferPath({required this.from, required this.to});

  final String? from;
  final String? to;

  @override
  Widget build(BuildContext context) {
    final cyan = context.palette.cyan;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cyan.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              from ?? 'Source',
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Icon(Icons.arrow_forward, color: cyan, size: 18),
          ),
          Expanded(
            child: Text(to ?? 'Destination', overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

class _NoAccountsNotice extends StatelessWidget {
  const _NoAccountsNotice();

  @override
  Widget build(BuildContext context) {
    return AppInlineNotice(
      icon: Icons.account_balance_wallet_outlined,
      message:
          'No accounts to use. Add one from Your accounts on the dashboard first.',
      color: context.palette.rose,
    );
  }
}

class _TransferNeedsTwoAccountsNotice extends StatelessWidget {
  const _TransferNeedsTwoAccountsNotice();

  @override
  Widget build(BuildContext context) {
    return AppInlineNotice(
      icon: Icons.swap_horiz,
      message: 'A transfer needs at least two accounts.',
      color: context.palette.cyan,
    );
  }
}

class _NoPeopleNotice extends StatelessWidget {
  const _NoPeopleNotice();

  @override
  Widget build(BuildContext context) {
    return AppInlineNotice(
      icon: Icons.person_off_outlined,
      message: 'No people found. Add a person before editing loan entries.',
      color: context.palette.rose,
    );
  }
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

DateTime _dateWithOriginalTime(DateTime date, DateTime original) {
  final localOriginal = original.isUtc ? original.toLocal() : original;
  return DateTime(
    date.year,
    date.month,
    date.day,
    localOriginal.hour,
    localOriginal.minute,
    localOriginal.second,
  );
}

String _amountText(double value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  return value.toString();
}

/// Warns when the amount typed takes the expense's category over its
/// budget for that month, or when the category is already over. Saving is
/// never blocked.
class _BudgetNotice extends StatelessWidget {
  const _BudgetNotice({
    required this.controller,
    required this.budgets,
    required this.transactions,
    required this.category,
    required this.date,
  });

  final TextEditingController controller;
  final List<Budget> budgets;
  final List<TransactionRecord> transactions;
  final String? category;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    if (budgets.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final warning = budgetWarning(
          budgets: budgets,
          transactions: transactions,
          category: category,
          date: date,
          amount: parseAmount(value.text),
        );
        if (warning == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: AppInlineNotice(
            key: const ValueKey('budget-warning-notice'),
            icon: Icons.pie_chart_outline,
            message: warning,
            color: context.palette.rose,
          ),
        );
      },
    );
  }
}
