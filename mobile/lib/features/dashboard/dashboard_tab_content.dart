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

/// The active tab, as slivers of the dashboard's scroll view. Activity
/// builds its rows only as they're scrolled near; the other tabs are
/// shorter and build whole.
class _DashboardTabContent extends StatelessWidget {
  const _DashboardTabContent({
    required this.activeTab,
    required this.snapshot,
    required this.activity,
    required this.activityActions,
    required this.ledgerActions,
    required this.budgetMonth,
    required this.budgetActions,
    required this.investmentActions,
  });

  final DashboardTab activeTab;
  final DashboardSnapshot snapshot;
  final _ActivityView activity;
  final _ActivityActions activityActions;
  final _LedgerActions ledgerActions;
  final DateTime budgetMonth;
  final _BudgetActions budgetActions;
  final _InvestmentActions investmentActions;

  @override
  Widget build(BuildContext context) {
    return switch (activeTab) {
      DashboardTab.activity => _ActivityTab(
        snapshot: snapshot,
        view: activity,
        actions: activityActions,
      ),
      DashboardTab.ledger => _TabBox(
        child: _LedgerTab(
          snapshot: snapshot,
          onAddPerson: ledgerActions.onAddPerson,
          onLoanAction: ledgerActions.onLoanAction,
          onViewPerson: ledgerActions.onViewPerson,
          onEditPerson: ledgerActions.onEditPerson,
          onDeletePerson: ledgerActions.onDeletePerson,
        ),
      ),
      DashboardTab.budget => _TabBox(
        child: _BudgetTab(
          snapshot: snapshot,
          selectedMonth: budgetMonth,
          onPreviousMonth: budgetActions.onPreviousMonth,
          onNextMonth: budgetActions.onNextMonth,
          onSetBudgets: budgetActions.onSetBudgets,
          onCopyLastMonth: budgetActions.onCopyLastMonth,
        ),
      ),
      DashboardTab.investments => _TabBox(
        child: _InvestmentsTab(
          snapshot: snapshot,
          onNewInvestment: investmentActions.onNewInvestment,
          onAddFunds: investmentActions.onAddFunds,
          onRecordReturn: investmentActions.onRecordReturn,
          onEdit: investmentActions.onEdit,
          onSetStatus: investmentActions.onSetStatus,
          onDelete: investmentActions.onDelete,
          onOpen: investmentActions.onOpen,
          onUpdateValue: investmentActions.onUpdateValue,
        ),
      ),
    };
  }
}

/// A tab built whole, laid out as it was inside the old tab switcher:
/// centred, free to be narrower than the list.
class _TabBox extends StatelessWidget {
  const _TabBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(child: Center(heightFactor: 1, child: child));
  }
}

/// Fades the tab content in when the tab changes (the first tab shows
/// without a fade), and gives each tab its own subtree.
class _TabFadeIn extends StatefulWidget {
  const _TabFadeIn({required this.tab, required this.sliver});

  final DashboardTab tab;
  final Widget sliver;

  @override
  State<_TabFadeIn> createState() => _TabFadeInState();
}

class _TabFadeInState extends State<_TabFadeIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didUpdateWidget(_TabFadeIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab != widget.tab) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SliverFadeTransition(
      opacity: _opacity,
      sliver: KeyedSubtree(key: ValueKey(widget.tab), child: widget.sliver),
    );
  }
}
