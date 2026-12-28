part of 'dashboard_screen.dart';

/// Home's one balance card: the total, then every shown account as a small
/// card in a row that swipes sideways, ending with an Add account card.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.snapshot,
    required this.onEditAccount,
    required this.onReconcileAccount,
    required this.onAddAccount,
    required this.onShowArchived,
  });

  final DashboardSnapshot snapshot;
  final ValueChanged<AccountBalance> onEditAccount;
  final ValueChanged<AccountBalance> onReconcileAccount;
  final VoidCallback onAddAccount;
  final VoidCallback onShowArchived;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final shown = snapshot.shownAccountBalances;
    final archived = snapshot.accounts.where((item) => item.archived).length;

    // No fixed height: the card grows with the phone's text size.
    return Container(
      key: const ValueKey('home-balance-card'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'TOTAL BALANCE',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.subtleForeground(0.58),
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: _FittedMoney(
              key: const ValueKey('home-total-balance'),
              value: snapshot.totalBalance,
              style: theme.textTheme.displaySmall?.copyWith(
                color: palette.foreground,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (shown.isEmpty)
            AppEmptyState(
              icon: Icons.account_balance_wallet_outlined,
              title: 'No accounts found',
              message:
                  'Add cash, bKash, Nagad, a card or a bank account to start.',
              actionLabel: 'Add Account',
              onAction: onAddAccount,
              compact: true,
            )
          else
            _AccountStrip(
              accounts: shown,
              onEdit: onEditAccount,
              onReconcile: onReconcileAccount,
              onAdd: onAddAccount,
            ),
          if (archived > 0)
            TextButton.icon(
              key: const ValueKey('archived-accounts-button'),
              onPressed: onShowArchived,
              icon: const Icon(Icons.archive_outlined),
              label: Text('Archived accounts ($archived)'),
            ),
        ],
      ),
    );
  }
}

/// The accounts as a sideways row of small cards, all as tall as the
/// tallest one, so a long name or large text makes every card grow alike.
class _AccountStrip extends StatelessWidget {
  const _AccountStrip({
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
    // Wider with large text, so names and balances keep their size longer.
    final scaled = MediaQuery.textScalerOf(context).scale(150);
    final width = scaled.clamp(150.0, 230.0).toDouble();
    return SingleChildScrollView(
      // Its own key, so it comes back where it was swiped to after Home is
      // scrolled away and back, not at Home's own scroll offset.
      key: const PageStorageKey<String>('home-account-strip'),
      scrollDirection: Axis.horizontal,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, item) in accounts.indexed) ...[
              SizedBox(
                width: width,
                child: FadeSlideIn(
                  index: index,
                  child: _AccountCard(
                    item: item,
                    onEdit: onEdit,
                    onReconcile: onReconcile,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            SizedBox(
              width: width * 0.7,
              child: _AddAccountCard(onTap: onAdd),
            ),
          ],
        ),
      ),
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
    final theme = Theme.of(context);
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
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.28)),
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
                  padding: const EdgeInsets.fromLTRB(12, 6, 2, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Icon(icon, color: color, size: 17),
                          ),
                          const Spacer(),
                          IconButton(
                            key: ValueKey(
                              'account-reconcile-${item.account.id}',
                            ),
                            tooltip: 'Reconcile balance',
                            onPressed: () => onReconcile(item),
                            icon: const Icon(
                              Icons.fact_check_outlined,
                              size: 20,
                            ),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              foregroundColor:
                                  theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(
                          item.account.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(
                          [
                            accountTypeLabel(item.account.type),
                            // Shown only while it still holds money.
                            if (item.account.archived) 'archived',
                          ].join(' · ').toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: _FittedMoney(
                          key: ValueKey('account-balance-${item.account.id}'),
                          value: item.balance,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: item.balance < 0 ? palette.rose : color,
                            fontWeight: FontWeight.w900,
                          ),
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

/// The end of the account row: adds an account.
class _AddAccountCard extends StatelessWidget {
  const _AddAccountCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final emerald = context.palette.emerald;
    return Material(
      color: emerald.withValues(alpha: 0.08),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: emerald.withValues(alpha: 0.4)),
      ),
      child: InkWell(
        key: const ValueKey('add-account-button'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_rounded, color: emerald),
              const SizedBox(height: 6),
              Text(
                'Add account',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: emerald,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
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
