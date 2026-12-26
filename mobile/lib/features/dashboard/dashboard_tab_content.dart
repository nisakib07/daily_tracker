part of 'dashboard_screen.dart';

class _DashboardTabContent extends StatelessWidget {
  const _DashboardTabContent({
    required this.activeTab,
    required this.snapshot,
    required this.activityMode,
    required this.selectedDay,
    required this.selectedActivityMonth,
    required this.typeFilter,
    required this.activityAccountFilter,
    required this.activitySearchController,
    required this.activitySearchQuery,
    required this.activityVisibleLimit,
    required this.onLoadMoreActivity,
    required this.onActivityModeChanged,
    required this.onPreviousActivityDay,
    required this.onNextActivityDay,
    required this.onPickActivityDay,
    required this.onTodayActivity,
    required this.onPreviousActivityMonth,
    required this.onNextActivityMonth,
    required this.onPickActivityMonth,
    required this.onTypeFilterChanged,
    required this.onActivityAccountFilterChanged,
    required this.onActivitySearchChanged,
    required this.onClearActivitySearch,
    required this.onEditTransaction,
    required this.onDeleteTransaction,
    required this.onAddPerson,
    required this.onLoanAction,
    required this.onViewPerson,
    required this.onEditPerson,
    required this.onDeletePerson,
    required this.selectedBudgetMonth,
    required this.onPreviousBudgetMonth,
    required this.onNextBudgetMonth,
    required this.onOpenBudget,
    required this.onCopyLastMonthBudgets,
    required this.onNewInvestment,
    required this.onAddInvestmentFunds,
    required this.onRecordInvestmentReturn,
    required this.onEditInvestment,
    required this.onSetInvestmentStatus,
    required this.onDeleteInvestment,
    required this.onOpenInvestment,
    required this.onUpdateInvestmentValue,
  });

  final DashboardTab activeTab;
  final DashboardSnapshot snapshot;
  final ActivityMode activityMode;
  final DateTime selectedDay;
  final DateTime selectedActivityMonth;
  final String typeFilter;
  final String activityAccountFilter;
  final TextEditingController activitySearchController;
  final String activitySearchQuery;
  final int activityVisibleLimit;
  final VoidCallback onLoadMoreActivity;
  final ValueChanged<ActivityMode> onActivityModeChanged;
  final VoidCallback onPreviousActivityDay;
  final VoidCallback onNextActivityDay;
  final VoidCallback onPickActivityDay;
  final VoidCallback onTodayActivity;
  final VoidCallback onPreviousActivityMonth;
  final VoidCallback onNextActivityMonth;
  final VoidCallback onPickActivityMonth;
  final ValueChanged<String> onTypeFilterChanged;
  final ValueChanged<String> onActivityAccountFilterChanged;
  final ValueChanged<String> onActivitySearchChanged;
  final VoidCallback onClearActivitySearch;
  final ValueChanged<TransactionRecord> onEditTransaction;
  final ValueChanged<TransactionRecord> onDeleteTransaction;
  final VoidCallback onAddPerson;
  final void Function(LoanAction action, String? personId) onLoanAction;
  final ValueChanged<Person> onViewPerson;
  final ValueChanged<Person> onEditPerson;
  final ValueChanged<Person> onDeletePerson;
  final DateTime selectedBudgetMonth;
  final VoidCallback onPreviousBudgetMonth;
  final VoidCallback onNextBudgetMonth;
  final VoidCallback onOpenBudget;
  final VoidCallback onCopyLastMonthBudgets;
  final VoidCallback onNewInvestment;
  final ValueChanged<Investment> onAddInvestmentFunds;
  final ValueChanged<Investment> onRecordInvestmentReturn;
  final ValueChanged<Investment> onEditInvestment;
  final void Function(Investment investment, bool active) onSetInvestmentStatus;
  final ValueChanged<Investment> onDeleteInvestment;
  final ValueChanged<Investment> onOpenInvestment;
  final ValueChanged<Investment> onUpdateInvestmentValue;

  @override
  Widget build(BuildContext context) {
    return switch (activeTab) {
      DashboardTab.activity => _ActivityTab(
        snapshot: snapshot,
        mode: activityMode,
        selectedDay: selectedDay,
        selectedMonth: selectedActivityMonth,
        typeFilter: typeFilter,
        accountFilter: activityAccountFilter,
        searchController: activitySearchController,
        searchQuery: activitySearchQuery,
        visibleLimit: activityVisibleLimit,
        onLoadMore: onLoadMoreActivity,
        onModeChanged: onActivityModeChanged,
        onPreviousDay: onPreviousActivityDay,
        onNextDay: onNextActivityDay,
        onPickDay: onPickActivityDay,
        onToday: onTodayActivity,
        onPreviousMonth: onPreviousActivityMonth,
        onNextMonth: onNextActivityMonth,
        onPickMonth: onPickActivityMonth,
        onTypeFilterChanged: onTypeFilterChanged,
        onAccountFilterChanged: onActivityAccountFilterChanged,
        onSearchChanged: onActivitySearchChanged,
        onClearSearch: onClearActivitySearch,
        onEditTransaction: onEditTransaction,
        onDeleteTransaction: onDeleteTransaction,
      ),
      DashboardTab.ledger => _LedgerTab(
        snapshot: snapshot,
        onAddPerson: onAddPerson,
        onLoanAction: onLoanAction,
        onViewPerson: onViewPerson,
        onEditPerson: onEditPerson,
        onDeletePerson: onDeletePerson,
      ),
      DashboardTab.budget => _BudgetTab(
        snapshot: snapshot,
        selectedMonth: selectedBudgetMonth,
        onPreviousMonth: onPreviousBudgetMonth,
        onNextMonth: onNextBudgetMonth,
        onSetBudgets: onOpenBudget,
        onCopyLastMonth: onCopyLastMonthBudgets,
      ),
      DashboardTab.investments => _InvestmentsTab(
        snapshot: snapshot,
        onNewInvestment: onNewInvestment,
        onAddFunds: onAddInvestmentFunds,
        onRecordReturn: onRecordInvestmentReturn,
        onEdit: onEditInvestment,
        onSetStatus: onSetInvestmentStatus,
        onDelete: onDeleteInvestment,
        onOpen: onOpenInvestment,
        onUpdateValue: onUpdateInvestmentValue,
      ),
    };
  }
}
