part of 'dashboard_screen.dart';

/// The Activity tab, as slivers: its controls, then a group per day (per
/// month in a search) whose rows are built only as they're scrolled near.
class _ActivityTab extends StatelessWidget {
  const _ActivityTab({
    required this.snapshot,
    required this.view,
    required this.actions,
  });

  final DashboardSnapshot snapshot;
  final _ActivityView view;
  final _ActivityActions actions;

  @override
  Widget build(BuildContext context) {
    final effectiveAccountFilter =
        snapshot.accounts.any((account) => account.id == view.accountFilter)
        ? view.accountFilter
        : 'all';
    final query = view.searchQuery.trim().toLowerCase();
    final terms = query.split(RegExp(r'\s+')).where((term) => term.isNotEmpty);
    final hasSearchQuery = query.isNotEmpty;
    final hasAccountFilter = effectiveAccountFilter != 'all';
    final hasRefinement = hasSearchQuery || hasAccountFilter;
    final search = _ActivitySearchIndex.of(snapshot);
    const periodLabel = 'this period';
    // The cash flow card always covers the selected day or month.
    final periodFiltered = snapshot.transactions.where((transaction) {
      return _matchesSelectedPeriod(transaction) &&
          _matchesTypeFilter(transaction) &&
          _matchesAccountFilter(transaction, effectiveAccountFilter);
    }).toList();
    // A search looks through all history, not just the selected day or
    // month, so "when did I last pay the electricity bill?" works from the
    // default Today view. Results are grouped by month.
    final searchMatches = snapshot.transactions.where((transaction) {
      return hasSearchQuery &&
          _matchesTypeFilter(transaction) &&
          _matchesAccountFilter(transaction, effectiveAccountFilter) &&
          terms.every(search.textOf(transaction).contains);
    }).toList();
    final allFiltered = hasSearchQuery ? searchMatches : periodFiltered;
    final filtered = allFiltered.take(view.visibleLimit).toList();
    final hasMore = filtered.length < allFiltered.length;
    final groups = _groupTransactions(filtered, byMonth: hasSearchQuery);
    final periodTitle = switch (view.mode) {
      ActivityMode.daily =>
        _isSameDay(view.selectedDay, DateTime.now())
            ? "Today's Activity"
            : 'Activity on ${DateFormat('MMM d').format(view.selectedDay)}',
      ActivityMode.monthly => 'Activity in ${formatMonth(view.selectedMonth)}',
    };
    final countLabel = hasRefinement
        ? '${allFiltered.length} match${allFiltered.length == 1 ? '' : 'es'}'
        : hasMore
        ? '${filtered.length} of ${allFiltered.length}'
        : '${allFiltered.length}';
    final emptyText = hasSearchQuery
        ? 'Nothing in your history matches this search.'
        : hasRefinement
        ? 'No transaction matches the selected filters in $periodLabel.'
        : 'Transactions matching $periodLabel will show here.';
    final older = allFiltered.length - filtered.length;
    final showMatches = hasSearchQuery && allFiltered.isNotEmpty;

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _ActivityControls(
            accounts: snapshot.accounts,
            view: view,
            actions: actions,
            accountFilter: effectiveAccountFilter,
            // The Income/Expense chips still list balance adjustments (they
            // move balances), but the totals leave them out: they aren't
            // money earned or spent.
            moneyIn: _moneyIn(periodFiltered),
            moneyOut: _moneyOut(periodFiltered),
            title: hasSearchQuery ? 'Search results' : periodTitle,
            countLabel: countLabel,
            matches: showMatches ? searchMatches : null,
          ),
        ),
        if (allFiltered.isEmpty)
          SliverToBoxAdapter(
            child: _EmptyCard(
              icon: Icons.receipt_long_outlined,
              title: 'No activity found',
              subtitle: emptyText,
            ),
          )
        else
          for (final group in groups)
            _ActivityGroupSliver(
              group: group,
              accountName: search.accountName,
              onEdit: actions.onEditTransaction,
              onDelete: actions.onDeleteTransaction,
            ),
        if (hasMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Center(
                child: OutlinedButton.icon(
                  onPressed: actions.onLoadMore,
                  icon: const Icon(Icons.expand_more),
                  label: Text('Load ${older > 100 ? 100 : older} older'),
                ),
              ),
            ),
          ),
      ],
    );
  }

  bool _matchesSelectedPeriod(TransactionRecord transaction) {
    final transactionDate = _dateOnly(_localDate(transaction.displayDate));

    return switch (view.mode) {
      ActivityMode.daily => _isSameDay(transactionDate, view.selectedDay),
      ActivityMode.monthly => _isSameMonth(transactionDate, view.selectedMonth),
    };
  }

  // Each type belongs to exactly one filter. Income and Expense used to
  // include loans and investments too, so they didn't match the monthly
  // totals, which only count real income and spending.
  bool _matchesTypeFilter(TransactionRecord transaction) {
    return switch (view.typeFilter) {
      'income' => transaction.type == 'income',
      'expense' => transaction.type == 'expense',
      'transfer' => transaction.type == 'transfer',
      'investments' => const {
        'invest',
        'invest_return',
      }.contains(transaction.type),
      'loans' => const {
        'lend',
        'borrow',
        'repay',
        'receive',
      }.contains(transaction.type),
      _ => true,
    };
  }

  bool _matchesAccountFilter(
    TransactionRecord transaction,
    String selectedAccountId,
  ) {
    if (selectedAccountId == 'all') return true;
    return transaction.fromAccountId == selectedAccountId ||
        transaction.toAccountId == selectedAccountId;
  }

  static double _moneyIn(List<TransactionRecord> transactions) {
    return transactions
        .where((transaction) => transaction.countsAsIncome)
        .fold<double>(0, (sum, transaction) => sum + transaction.amount);
  }

  static double _moneyOut(List<TransactionRecord> transactions) {
    return transactions
        .where((transaction) => transaction.countsAsExpense)
        .fold<double>(0, (sum, transaction) => sum + transaction.amount);
  }

  List<_TransactionGroup> _groupTransactions(
    List<TransactionRecord> transactions, {
    bool byMonth = false,
  }) {
    final sorted = [...transactions]
      ..sort(
        (a, b) =>
            _localDate(b.displayDate).compareTo(_localDate(a.displayDate)),
      );
    final byDay = <int, List<TransactionRecord>>{};

    for (final transaction in sorted) {
      final date = _localDate(transaction.displayDate);
      final day = byMonth ? _monthOnly(date) : _dateOnly(date);
      byDay.putIfAbsent(day.millisecondsSinceEpoch, () => []).add(transaction);
    }

    final groups =
        byDay.entries
            .map(
              (entry) => _TransactionGroup(
                date: DateTime.fromMillisecondsSinceEpoch(entry.key),
                items: entry.value,
                byMonth: byMonth,
              ),
            )
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));

    return groups;
  }
}

/// What an Activity search looks through, per snapshot: each transaction's
/// text, lower-cased, made the first time it's searched and kept with the
/// snapshot (a snapshot never changes). A keystroke then only compares
/// text, instead of looking up names and formatting every entry again.
class _ActivitySearchIndex {
  _ActivitySearchIndex._(this._snapshot);

  static final Expando<_ActivitySearchIndex> _bySnapshot = Expando(
    'activity search',
  );

  static _ActivitySearchIndex of(DashboardSnapshot snapshot) {
    return _bySnapshot[snapshot] ??= _ActivitySearchIndex._(snapshot);
  }

  final DashboardSnapshot _snapshot;
  final DateFormat _dateFormat = DateFormat('MMM d, yyyy');
  final Map<TransactionRecord, String> _texts = Map.identity();

  // With a label, two people with the same name don't look identical.
  late final Map<String, String> _personLabels = personLabels(_snapshot.people);

  String textOf(TransactionRecord transaction) {
    return _texts[transaction] ??= _textOf(transaction);
  }

  String accountName(String accountId) {
    for (final account in _snapshot.accounts) {
      if (account.id == accountId) return account.name;
    }
    return '';
  }

  String _investmentName(String investmentId) {
    for (final investment in _snapshot.investments) {
      if (investment.id == investmentId) return investment.name;
    }
    return '';
  }

  String _textOf(TransactionRecord transaction) {
    final accountNames = <String>[
      if (transaction.fromAccountId != null)
        accountName(transaction.fromAccountId!),
      if (transaction.toAccountId != null)
        accountName(transaction.toAccountId!),
    ];
    final personName = transaction.personId == null
        ? null
        : _personLabels[transaction.personId!] ?? '';
    final investmentName = transaction.investmentId == null
        ? null
        : _investmentName(transaction.investmentId!);
    return [
      transaction.type,
      _transactionTypeLabel(transaction.type),
      transaction.category,
      transaction.note,
      personName,
      investmentName,
      ...accountNames,
      transaction.amount.toStringAsFixed(0),
      transaction.amount.toStringAsFixed(2),
      formatMoney(transaction.amount),
      _dateFormat.format(transaction.displayDate),
    ].whereType<String>().join(' ').toLowerCase();
  }
}

/// The top of the Activity tab: the period's cash flow, search, filters,
/// and the title over the list.
class _ActivityControls extends StatelessWidget {
  const _ActivityControls({
    required this.accounts,
    required this.view,
    required this.actions,
    required this.accountFilter,
    required this.moneyIn,
    required this.moneyOut,
    required this.title,
    required this.countLabel,
    required this.matches,
  });

  final List<Account> accounts;
  final _ActivityView view;
  final _ActivityActions actions;

  /// The account filter in effect ('all' once the chosen account is gone).
  final String accountFilter;
  final double moneyIn;
  final double moneyOut;
  final String title;
  final String countLabel;

  /// What a search found, for its money in and out; null without a
  /// search, or when it found nothing.
  final List<TransactionRecord>? matches;

  @override
  Widget build(BuildContext context) {
    final matches = this.matches;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          elevation: 10,
          shadowColor: AppTheme.neonCyan.withValues(alpha: 0.3),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Cash flow',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: _ActivityModeSwitcher(
                        mode: view.mode,
                        onChanged: actions.onModeChanged,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _ActivityPeriodNavigator(
                  mode: view.mode,
                  selectedDay: view.selectedDay,
                  selectedMonth: view.selectedMonth,
                  onPreviousDay: actions.onPreviousDay,
                  onNextDay: actions.onNextDay,
                  onPickDay: actions.onPickDay,
                  onToday: actions.onToday,
                  onPreviousMonth: actions.onPreviousMonth,
                  onNextMonth: actions.onNextMonth,
                  onPickMonth: actions.onPickMonth,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _ActivitySummaryCard(
                        key: const ValueKey('activity-money-in'),
                        label: 'Money in',
                        value: '+${formatMoney(moneyIn)}',
                        color: AppTheme.neonEmerald,
                        icon: Icons.south_west,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ActivitySummaryCard(
                        key: const ValueKey('activity-money-out'),
                        label: 'Money out',
                        value: '-${formatMoney(moneyOut)}',
                        color: AppTheme.neonRose,
                        icon: Icons.north_east,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final sideBySide = constraints.maxWidth >= 620;
            final search = _ActivitySearchField(
                  controller: view.searchController,
                  query: view.searchQuery,
                  onChanged: actions.onSearchChanged,
                  onClear: actions.onClearSearch,
                ),
                account = _ActivityAccountFilter(
                  accounts: accounts,
                  value: accountFilter,
                  onChanged: actions.onAccountFilterChanged,
                );

            if (sideBySide) {
              return Row(
                children: [
                  Expanded(flex: 3, child: search),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: account),
                ],
              );
            }

            return Column(
              children: [search, const SizedBox(height: 10), account],
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 7, right: 10),
              child: Text(
                'Show',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _FilterChipButton(
                    label: 'All',
                    value: 'all',
                    activeValue: view.typeFilter,
                    onChanged: actions.onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Income',
                    value: 'income',
                    activeValue: view.typeFilter,
                    color: AppTheme.neonEmerald,
                    onChanged: actions.onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Expense',
                    value: 'expense',
                    activeValue: view.typeFilter,
                    color: AppTheme.neonRose,
                    onChanged: actions.onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Transfer',
                    value: 'transfer',
                    activeValue: view.typeFilter,
                    color: AppTheme.neonCyan,
                    onChanged: actions.onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Loans',
                    value: 'loans',
                    activeValue: view.typeFilter,
                    color: AppTheme.neonAmber,
                    onChanged: actions.onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Investments',
                    value: 'investments',
                    activeValue: view.typeFilter,
                    color: AppTheme.neonViolet,
                    onChanged: actions.onTypeFilterChanged,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _SectionTitle(title: title, actionLabel: countLabel),
        const SizedBox(height: 10),
        if (matches != null) ...[
          Row(
            children: [
              Expanded(
                child: _ActivitySummaryCard(
                  key: const ValueKey('activity-search-money-in'),
                  label: 'Matches in',
                  value: '+${formatMoney(_ActivityTab._moneyIn(matches))}',
                  color: AppTheme.neonEmerald,
                  icon: Icons.south_west,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _ActivitySummaryCard(
                  key: const ValueKey('activity-search-money-out'),
                  label: 'Matches out',
                  value: '-${formatMoney(_ActivityTab._moneyOut(matches))}',
                  color: AppTheme.neonRose,
                  icon: Icons.north_east,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

/// One day's transactions (one month's, in a search): its header, then a
/// card of rows that are built only as they're scrolled near. The card is
/// painted as the [Card] it replaces was: the theme's card colour and
/// shape, the border over the rows, and the rows clipped to its corners.
class _ActivityGroupSliver extends StatelessWidget {
  const _ActivityGroupSliver({
    required this.group,
    required this.accountName,
    required this.onEdit,
    required this.onDelete,
  });

  final _TransactionGroup group;
  final String Function(String accountId) accountName;
  final ValueChanged<TransactionRecord> onEdit;
  final ValueChanged<TransactionRecord> onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cardTheme = theme.cardTheme;
    final shape = cardTheme.shape ?? _defaultCardShape;
    final color = cardTheme.color ?? theme.colorScheme.surfaceContainerLow;
    final items = group.items;

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ActivityGroupHeader(group: group),
          ),
        ),
        DecoratedSliver(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(shape: shape),
          sliver: DecoratedSliver(
            decoration: ShapeDecoration(
              color: color,
              shape: _withoutBorder(shape),
            ),
            sliver: SliverList.separated(
              itemCount: items.length,
              itemBuilder: (context, index) {
                final transaction = items[index];
                return _CardRow(
                  shape: shape,
                  first: index == 0,
                  last: index == items.length - 1,
                  child: _TransactionTile(
                    transaction: transaction,
                    accountName: accountName,
                    onEdit: transaction.existsOnServer ? onEdit : null,
                    onDelete: transaction.existsOnServer ? onDelete : null,
                  ),
                );
              },
              separatorBuilder: (context, index) {
                return const Divider(height: 1, indent: 66);
              },
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    );
  }
}

/// Material 3's card shape, for a theme that doesn't set one.
const _defaultCardShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(12)),
);

/// [shape] without its border line: the card's fill, under its rows.
ShapeBorder _withoutBorder(ShapeBorder shape) {
  if (shape is OutlinedBorder) return shape.copyWith(side: BorderSide.none);
  return shape;
}

/// A row of a card made of slivers. The first and last rows are clipped to
/// the card's rounded corners, as the card clipped them, so a swipe's
/// colour doesn't show past them.
class _CardRow extends StatelessWidget {
  const _CardRow({
    required this.shape,
    required this.first,
    required this.last,
    required this.child,
  });

  final ShapeBorder shape;
  final bool first;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = this.shape;
    if (!first && !last || shape is! RoundedRectangleBorder) return child;

    final radius = shape.borderRadius.resolve(Directionality.of(context));
    return ClipRRect(
      borderRadius: BorderRadius.only(
        topLeft: first ? radius.topLeft : Radius.zero,
        topRight: first ? radius.topRight : Radius.zero,
        bottomLeft: last ? radius.bottomLeft : Radius.zero,
        bottomRight: last ? radius.bottomRight : Radius.zero,
      ),
      child: child,
    );
  }
}

class _ActivityModeSwitcher extends StatelessWidget {
  const _ActivityModeSwitcher({required this.mode, required this.onChanged});

  final ActivityMode mode;
  final ValueChanged<ActivityMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 336;
        return SegmentedButton<ActivityMode>(
          key: const ValueKey('activity-mode-switcher'),
          showSelectedIcon: false,
          expandedInsets: EdgeInsets.zero,
          selected: {mode},
          onSelectionChanged: (selection) => onChanged(selection.first),
          style: ButtonStyle(
            visualDensity: VisualDensity.compact,
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
            ),
            textStyle: WidgetStatePropertyAll(
              Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          segments: [
            ButtonSegment<ActivityMode>(
              value: ActivityMode.daily,
              icon: compact ? null : const Icon(Icons.today_outlined),
              label: const Text('Daily'),
            ),
            ButtonSegment<ActivityMode>(
              value: ActivityMode.monthly,
              icon: compact ? null : const Icon(Icons.calendar_month_outlined),
              label: const Text('Monthly'),
            ),
          ],
        );
      },
    );
  }
}

class _ActivityPeriodNavigator extends StatelessWidget {
  const _ActivityPeriodNavigator({
    required this.mode,
    required this.selectedDay,
    required this.selectedMonth,
    required this.onPreviousDay,
    required this.onNextDay,
    required this.onPickDay,
    required this.onToday,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onPickMonth,
  });

  final ActivityMode mode;
  final DateTime selectedDay;
  final DateTime selectedMonth;
  final VoidCallback onPreviousDay;
  final VoidCallback onNextDay;
  final VoidCallback onPickDay;
  final VoidCallback onToday;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onPickMonth;

  @override
  Widget build(BuildContext context) {
    final today = _dateOnly(DateTime.now());
    final nowMonth = _monthOnly(DateTime.now());
    final daily = mode == ActivityMode.daily;
    final atCurrentPeriod = daily
        ? _isSameDay(selectedDay, today)
        : _isSameMonth(selectedMonth, nowMonth);
    final label = daily
        ? atCurrentPeriod
              ? 'Today'
              : DateFormat('EEE, MMM d').format(selectedDay)
        : formatMonth(selectedMonth);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 336;
        return Container(
          padding: EdgeInsets.all(compact ? 8 : 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              IconButton.outlined(
                tooltip: daily ? 'Previous day' : 'Previous month',
                onPressed: daily ? onPreviousDay : onPreviousMonth,
                icon: const Icon(Icons.chevron_left),
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: daily ? onPickDay : onPickMonth,
                  icon: const Icon(Icons.calendar_today_outlined, size: 16),
                  label: Text(label, overflow: TextOverflow.ellipsis),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    alignment: Alignment.centerLeft,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: daily ? 'Next day' : 'Next month',
                onPressed: atCurrentPeriod
                    ? null
                    : daily
                    ? onNextDay
                    : onNextMonth,
                icon: const Icon(Icons.chevron_right),
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              if (daily && !atCurrentPeriod) ...[
                const SizedBox(width: 6),
                if (compact)
                  IconButton(
                    tooltip: 'Jump to today',
                    onPressed: onToday,
                    icon: const Icon(Icons.today),
                  )
                else
                  TextButton(onPressed: onToday, child: const Text('Today')),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ActivitySearchField extends StatelessWidget {
  const _ActivitySearchField({
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final hasQuery = query.trim().isNotEmpty;

    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: 'Search all history',
        hintText: 'Note, category, account, person',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: hasQuery
            ? IconButton(
                tooltip: 'Clear search',
                onPressed: onClear,
                icon: const Icon(Icons.close),
              )
            : null,
      ),
    );
  }
}

class _ActivityAccountFilter extends StatelessWidget {
  const _ActivityAccountFilter({
    required this.accounts,
    required this.value,
    required this.onChanged,
  });

  final List<Account> accounts;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Account',
        prefixIcon: Icon(Icons.account_balance_wallet_outlined),
      ),
      items: [
        const DropdownMenuItem(value: 'all', child: Text('All accounts')),
        ...accounts.map(
          (account) => DropdownMenuItem(
            value: account.id,
            child: Text(account.name, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
      onChanged: (next) {
        if (next == null) return;
        onChanged(next);
      },
    );
  }
}

class _ActivitySummaryCard extends StatelessWidget {
  const _ActivitySummaryCard({
    super.key,
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.16)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  value,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityGroupHeader extends StatelessWidget {
  const _ActivityGroupHeader({required this.group});

  final _TransactionGroup group;

  @override
  Widget build(BuildContext context) {
    final count = group.items.length;
    final title = group.byMonth
        ? formatMonth(group.date)
        : _activityGroupTitle(group.date);
    final dateLabel = group.byMonth
        ? '$count match${count == 1 ? '' : 'es'}'
        : DateFormat('MMM d, yyyy').format(group.date);

    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '${group.items.length}',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              Text(
                dateLabel,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TransactionGroup {
  const _TransactionGroup({
    required this.date,
    required this.items,
    this.byMonth = false,
  });

  /// The day, or the first of the month when [byMonth] is set.
  final DateTime date;
  final List<TransactionRecord> items;

  /// Search results are grouped by month rather than by day.
  final bool byMonth;
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.value,
    required this.activeValue,
    required this.onChanged,
    this.color,
  });

  final String label;
  final String value;
  final String activeValue;
  final ValueChanged<String> onChanged;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final active = value == activeValue;
    final activeColor = color ?? Theme.of(context).colorScheme.primary;

    return ChoiceChip(
      label: Text(label),
      selected: active,
      selectedColor: activeColor.withValues(alpha: 0.16),
      checkmarkColor: activeColor,
      labelStyle: TextStyle(
        color: active ? activeColor : Theme.of(context).colorScheme.onSurface,
        fontWeight: FontWeight.w800,
      ),
      onSelected: (_) => onChanged(value),
    );
  }
}
