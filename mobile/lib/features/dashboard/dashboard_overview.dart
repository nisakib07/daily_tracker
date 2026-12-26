part of 'dashboard_screen.dart';

class _DashboardOverview extends StatelessWidget {
  const _DashboardOverview({
    required this.snapshot,
    required this.email,
    required this.onEditAccount,
    required this.onReconcileAccount,
    required this.onAddAccount,
    required this.onShowArchived,
  });

  final DashboardSnapshot snapshot;
  final String? email;
  final ValueChanged<AccountBalance> onEditAccount;
  final ValueChanged<AccountBalance> onReconcileAccount;
  final VoidCallback onAddAccount;
  final VoidCallback onShowArchived;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 820;
        final shown = snapshot.shownAccountBalances;
        final archived = snapshot.accounts.where((item) => item.archived);
        final accounts = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SectionTitle(
              title: 'Your accounts',
              actionLabel: '${shown.length}',
              trailing: TextButton.icon(
                key: const ValueKey('add-account-button'),
                onPressed: onAddAccount,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add'),
              ),
            ),
            const SizedBox(height: 10),
            _AccountGrid(
              accounts: shown,
              onEdit: onEditAccount,
              onReconcile: onReconcileAccount,
              onAdd: onAddAccount,
            ),
            if (archived.isNotEmpty) ...[
              const SizedBox(height: 6),
              TextButton.icon(
                key: const ValueKey('archived-accounts-button'),
                onPressed: onShowArchived,
                icon: const Icon(Icons.archive_outlined),
                label: Text('Archived accounts (${archived.length})'),
              ),
            ],
          ],
        );

        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 352,
                child: _WelcomeBalanceCard(snapshot: snapshot, email: email),
              ),
              const SizedBox(width: 20),
              Expanded(child: accounts),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _WelcomeBalanceCard(snapshot: snapshot, email: email),
            const SizedBox(height: 18),
            accounts,
          ],
        );
      },
    );
  }
}

class _WelcomeBalanceCard extends StatelessWidget {
  const _WelcomeBalanceCard({required this.snapshot, required this.email});

  final DashboardSnapshot snapshot;
  final String? email;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final greeting = now.hour < 12
        ? 'Good morning'
        : now.hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    final rawName = email?.split('@').first.trim();
    final displayName = rawName == null || rawName.isEmpty ? 'there' : rawName;
    final palette = context.palette;

    return Container(
      constraints: const BoxConstraints(minHeight: 216),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette.heroGradient,
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: palette.borderStrong),
        boxShadow: [
          BoxShadow(
            color: palette.emerald.withValues(alpha: 0.16),
            blurRadius: 40,
            spreadRadius: -6,
            offset: const Offset(0, 18),
          ),
          BoxShadow(
            color: palette.violet.withValues(alpha: 0.14),
            blurRadius: 36,
            spreadRadius: -10,
            offset: const Offset(-10, -6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$greeting, $displayName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: palette.foreground,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      DateFormat('EEEE, MMM d').format(now),
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: palette.subtleForeground(0.58),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: palette.emerald.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: palette.emerald.withValues(alpha: 0.32),
                  ),
                ),
                child: Icon(
                  Icons.auto_awesome,
                  color: palette.emerald,
                  size: 18,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            'TOTAL BALANCE',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: palette.subtleForeground(0.58),
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: _AnimatedMoney(
                value: snapshot.totalBalance,
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  color: palette.foreground,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Divider(color: palette.foreground.withValues(alpha: 0.12), height: 1),
          const SizedBox(height: 15),
          Row(
            children: [
              Expanded(
                child: _HeaderMetric(
                  label: 'Money in',
                  value: snapshot.monthIncome,
                  color: palette.emerald,
                  icon: Icons.south_west,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HeaderMetric(
                  label: 'Money out',
                  value: snapshot.monthExpense,
                  color: palette.rose,
                  icon: Icons.north_east,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeaderMetric extends StatelessWidget {
  const _HeaderMetric({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final double value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.foreground.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 16),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.subtleForeground(0.56),
                  ),
                ),
                _AnimatedMoney(
                  value: value,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: palette.foreground,
                    fontWeight: FontWeight.w800,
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

class _WorkspaceHeader extends StatelessWidget {
  const _WorkspaceHeader({
    required this.title,
    required this.meta,
    required this.icon,
    required this.color,
  });

  final String title;
  final String meta;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              Text(
                meta,
                maxLines: 1,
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

class _AccountGrid extends StatelessWidget {
  const _AccountGrid({
    required this.accounts,
    required this.onEdit,
    required this.onReconcile,
    required this.onAdd,
  });

  final List<AccountBalance> accounts;
  final ValueChanged<AccountBalance> onEdit;
  final ValueChanged<AccountBalance> onReconcile;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    if (accounts.isEmpty) {
      return AppEmptyState(
        icon: Icons.account_balance_wallet_outlined,
        title: 'No accounts found',
        message: 'Add cash, bKash, Nagad, a card or a bank account to start.',
        actionLabel: 'Add Account',
        onAction: onAdd,
        compact: true,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520
            ? 3
            : constraints.maxWidth >= 320
            ? 2
            : 1;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: accounts.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: columns == 1 ? 126 : 154,
          ),
          itemBuilder: (context, index) {
            return FadeSlideIn(
              index: index,
              child: _AccountCard(
                item: accounts[index],
                onEdit: onEdit,
                onReconcile: onReconcile,
              ),
            );
          },
        );
      },
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.item,
    required this.onEdit,
    required this.onReconcile,
  });

  final AccountBalance item;
  final ValueChanged<AccountBalance> onEdit;

  /// Opens the form ready to type the real balance (the card itself opens
  /// it for editing).
  final ValueChanged<AccountBalance> onReconcile;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = accountTypeColor(item.account.type, palette);
    final icon = accountTypeIcon(item.account.type);

    return Semantics(
      button: true,
      label: 'Edit account ${item.account.name}',
      child: PressableScale(
        child: Container(
          key: ValueKey('account-card-${item.account.id}'),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: color.withValues(alpha: 0.28)),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.14),
                blurRadius: 22,
                spreadRadius: -6,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: InkWell(
            onTap: () => onEdit(item),
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [color, color.withValues(alpha: 0.2)],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 15, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(icon, color: color, size: 19),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.account.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  [
                                    accountTypeLabel(item.account.type),
                                    // Shown only while it still holds money.
                                    if (item.account.archived) 'archived',
                                  ].join(' · ').toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                        letterSpacing: 0.6,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            key: ValueKey(
                              'account-reconcile-${item.account.id}',
                            ),
                            tooltip: 'Reconcile balance',
                            onPressed: () => onReconcile(item),
                            icon: const Icon(Icons.fact_check_outlined),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        'Available',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      _AnimatedMoney(
                        value: item.balance,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: item.balance < 0 ? palette.rose : color,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
