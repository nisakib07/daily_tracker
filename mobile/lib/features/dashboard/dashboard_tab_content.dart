part of 'dashboard_screen.dart';

/// What the Activity tab shows: its period, filters and search.
class _ActivityView {
  const _ActivityView({
    required this.mode,
    required this.selectedDay,
    required this.selectedMonth,
    required this.typeFilter,
    required this.accountFilter,
    required this.searchController,
    required this.searchQuery,
    required this.visibleLimit,
  });

  final ActivityMode mode;
  final DateTime selectedDay;
  final DateTime selectedMonth;
  final String typeFilter;
  final String accountFilter;
  final TextEditingController searchController;
  final String searchQuery;
  final int visibleLimit;
}

/// What the Activity tab's controls and rows do.
class _ActivityActions {
  const _ActivityActions({
    required this.onLoadMore,
    required this.onModeChanged,
    required this.onPreviousDay,
    required this.onNextDay,
    required this.onPickDay,
    required this.onToday,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onPickMonth,
    required this.onTypeFilterChanged,
    required this.onAccountFilterChanged,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onEditTransaction,
    required this.onDeleteTransaction,
  });

  final VoidCallback onLoadMore;
  final ValueChanged<ActivityMode> onModeChanged;
  final VoidCallback onPreviousDay;
  final VoidCallback onNextDay;
  final VoidCallback onPickDay;
  final VoidCallback onToday;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onPickMonth;
  final ValueChanged<String> onTypeFilterChanged;
  final ValueChanged<String> onAccountFilterChanged;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final ValueChanged<TransactionRecord> onEditTransaction;
  final ValueChanged<TransactionRecord> onDeleteTransaction;
}

/// What the Ledger tab's buttons and rows do.
class _LedgerActions {
  const _LedgerActions({
    required this.onAddPerson,
    required this.onLoanAction,
    required this.onViewPerson,
    required this.onEditPerson,
    required this.onDeletePerson,
  });

  final VoidCallback onAddPerson;
  final void Function(LoanAction action, String? personId) onLoanAction;
  final ValueChanged<Person> onViewPerson;
  final ValueChanged<Person> onEditPerson;
  final ValueChanged<Person> onDeletePerson;
}

/// What the Budget tab's buttons do.
class _BudgetActions {
  const _BudgetActions({
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onSetBudgets,
    required this.onCopyLastMonth,
  });

  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onSetBudgets;
  final VoidCallback onCopyLastMonth;
}

/// What the Investments tab's buttons and cards do.
class _InvestmentActions {
  const _InvestmentActions({
    required this.onNewInvestment,
    required this.onAddFunds,
    required this.onRecordReturn,
    required this.onEdit,
    required this.onSetStatus,
    required this.onDelete,
    required this.onOpen,
    required this.onUpdateValue,
  });

  final VoidCallback onNewInvestment;
  final ValueChanged<Investment> onAddFunds;
  final ValueChanged<Investment> onRecordReturn;
  final ValueChanged<Investment> onEdit;
  final void Function(Investment investment, bool active) onSetStatus;
  final ValueChanged<Investment> onDelete;
  final ValueChanged<Investment> onOpen;
  final ValueChanged<Investment> onUpdateValue;
}

/// A page built whole (Ledger, Budget, Invest), laid out as it was inside
/// the old tab switcher: centred, free to be narrower than the list.
class _TabBox extends StatelessWidget {
  const _TabBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(child: Center(heightFactor: 1, child: child));
  }
}
