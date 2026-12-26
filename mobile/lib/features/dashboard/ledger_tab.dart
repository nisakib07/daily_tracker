part of 'dashboard_screen.dart';

class _LedgerTab extends StatelessWidget {
  const _LedgerTab({
    required this.snapshot,
    required this.onAddPerson,
    required this.onLoanAction,
    required this.onViewPerson,
    required this.onEditPerson,
    required this.onDeletePerson,
  });

  final DashboardSnapshot snapshot;
  final VoidCallback onAddPerson;
  final void Function(LoanAction action, String? personId) onLoanAction;
  final ValueChanged<Person> onViewPerson;
  final ValueChanged<Person> onEditPerson;
  final ValueChanged<Person> onDeletePerson;

  @override
  Widget build(BuildContext context) {
    final openPersonIds = snapshot.ledgerEntries
        .map((entry) => entry.person.id)
        .toSet();
    final labels = personLabels(snapshot.people);
    final settledPeople = snapshot.people.where((person) {
      return !openPersonIds.contains(person.id);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WorkspaceHeader(
          title: 'Ledger',
          meta: '${snapshot.people.length} people',
          icon: Icons.people_alt_outlined,
          color: AppTheme.neonAmber,
        ),
        const SizedBox(height: 14),
        _LedgerNetCard(
          totalToReceive: snapshot.totalToReceive,
          totalToPay: snapshot.totalToPay,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onAddPerson,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Person'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: snapshot.people.isEmpty
                    ? null
                    : () => onLoanAction(LoanAction.borrow, null),
                icon: const Icon(Icons.handshake_outlined),
                label: const Text('Borrow'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppTheme.neonAmber.withValues(alpha: 0.12),
                  foregroundColor: AppTheme.neonAmber,
                  side: BorderSide(
                    color: AppTheme.neonAmber.withValues(alpha: 0.3),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: snapshot.people.isEmpty
                    ? null
                    : () => onLoanAction(LoanAction.lend, null),
                icon: const Icon(Icons.volunteer_activism_outlined),
                label: const Text('Lend'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppTheme.neonEmerald.withValues(alpha: 0.12),
                  foregroundColor: AppTheme.neonEmerald,
                  side: BorderSide(
                    color: AppTheme.neonEmerald.withValues(alpha: 0.3),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _SectionTitle(
          title: 'Open Balances',
          actionLabel: '${snapshot.ledgerEntries.length} active',
        ),
        const SizedBox(height: 8),
        if (snapshot.ledgerEntries.isEmpty)
          _EmptyLedger(hasPeople: snapshot.people.isNotEmpty)
        else
          ...snapshot.ledgerEntries.map(
            (entry) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _LedgerTile(
                entry: entry,
                label: labels[entry.person.id] ?? entry.person.name,
                onSettle: (action) => onLoanAction(action, entry.person.id),
                onView: () => onViewPerson(entry.person),
                onEdit: () => onEditPerson(entry.person),
                onDelete: () => onDeletePerson(entry.person),
              ),
            ),
          ),
        if (snapshot.people.isNotEmpty) ...[
          const SizedBox(height: 6),
          _SectionTitle(
            title: 'People',
            actionLabel: '${snapshot.people.length} saved',
          ),
          const SizedBox(height: 8),
          if (settledPeople.isEmpty)
            const _SettledPeopleEmpty()
          else
            ...settledPeople.map(
              (person) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PersonDirectoryTile(
                  person: person,
                  label: labels[person.id] ?? person.name,
                  onView: () => onViewPerson(person),
                  onEdit: () => onEditPerson(person),
                  onDelete: () => onDeletePerson(person),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// The Ledger tab's hero card: leads with the single net figure (what's
/// actually owed, on net) instead of two equal-weight "To Receive"/"To Pay"
/// boxes that made the reader do the subtraction themselves, plus a slim
/// proportion bar and the receive/pay breakdown underneath for anyone who
/// wants the detail.
class _LedgerNetCard extends StatelessWidget {
  const _LedgerNetCard({
    required this.totalToReceive,
    required this.totalToPay,
  });

  final double totalToReceive;
  final double totalToPay;

  @override
  Widget build(BuildContext context) {
    final net = totalToReceive - totalToPay;
    final total = totalToReceive + totalToPay;
    final hasBalance = total > 0;
    final neutral = Theme.of(context).colorScheme.onSurface;
    final color = net > 0
        ? AppTheme.neonEmerald
        : net < 0
        ? AppTheme.neonAmber
        : neutral;
    final label = net > 0
        ? 'owed to you'
        : net < 0
        ? 'you owe overall'
        : 'all settled';
    final receiveFlex = hasBalance
        ? (totalToReceive / total * 1000).round().clamp(0, 1000)
        : 500;

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: 0.1),
            AppTheme.nebula.withValues(alpha: 0.4),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'NET LEDGER POSITION',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${net > 0
                        ? '+'
                        : net < 0
                        ? '-'
                        : ''}${formatMoney(net.abs())}',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 8,
              child: !hasBalance
                  ? Container(
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant.withValues(alpha: 0.15),
                    )
                  : Row(
                      children: [
                        Expanded(
                          flex: receiveFlex,
                          child: Container(color: AppTheme.neonEmerald),
                        ),
                        Expanded(
                          flex: 1000 - receiveFlex,
                          child: Container(
                            color: AppTheme.neonAmber.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.call_received,
                      size: 13,
                      color: AppTheme.neonEmerald,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'To receive ${formatMoney(totalToReceive)}',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: AppTheme.neonEmerald),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'To pay ${formatMoney(totalToPay)}',
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LedgerTile extends StatelessWidget {
  const _LedgerTile({
    required this.entry,
    required this.label,
    required this.onSettle,
    required this.onView,
    required this.onEdit,
    required this.onDelete,
  });

  final LedgerEntry entry;

  /// The person's name, with a detail when someone else shares it.
  final String label;
  final ValueChanged<LoanAction> onSettle;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final receive = entry.netBalance > 0;
    final color = receive ? AppTheme.neonEmerald : AppTheme.neonAmber;
    final status = receive ? 'They owe you' : 'You owe';
    final action = receive ? LoanAction.receive : LoanAction.repay;
    final actionLabel = receive ? 'Receive' : 'Repay';
    // Most people only ever owe in one direction. Only spell out both sides
    // of the ledger when there's genuinely two-way activity to disambiguate
    // - otherwise the two mini boxes just restate the headline number and
    // crowd out a clear single call to action.
    final hasBothDirections = entry.theyOwe > 0 && entry.youOwe > 0;

    return Card(
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.3),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: color),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color.withValues(alpha: 0.4),
                          width: 1.5,
                        ),
                      ),
                      child: CircleAvatar(
                        backgroundColor: color.withValues(alpha: 0.14),
                        foregroundColor: color,
                        child: Text(
                          entry.person.name.isEmpty
                              ? '?'
                              : entry.person.name[0].toUpperCase(),
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w900),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${receive ? '+' : '-'}${formatMoney(entry.netBalance.abs())}',
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      color: color,
                                      fontWeight: FontWeight.w900,
                                    ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              status,
                              if (entry.lastActivityAt != null)
                                'Last ${formatShortDate(entry.lastActivityAt!)}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                          const SizedBox(height: 10),
                          if (hasBothDirections) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: _MiniLedgerValue(
                                    label: 'They owe',
                                    value: formatMoney(entry.theyOwe),
                                    color: AppTheme.neonEmerald,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _MiniLedgerValue(
                                    label: 'You owe',
                                    value: formatMoney(entry.youOwe),
                                    color: AppTheme.neonAmber,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton(
                                  onPressed: () => onSettle(action),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: color,
                                    minimumSize: const Size(0, 44),
                                  ),
                                  child: Text(actionLabel),
                                ),
                              ),
                              const SizedBox(width: 4),
                              _PersonActionMenu(
                                onView: onView,
                                onEdit: onEdit,
                                onDelete: onDelete,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonDirectoryTile extends StatelessWidget {
  const _PersonDirectoryTile({
    required this.person,
    required this.label,
    required this.onView,
    required this.onEdit,
    required this.onDelete,
  });

  final Person person;

  /// The person's name, with a detail when someone else shares it.
  final String label;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final details = [
      if (person.phone?.isNotEmpty == true) person.phone!,
      if (person.note?.isNotEmpty == true) person.note!,
      if (person.phone?.isNotEmpty != true && person.note?.isNotEmpty != true)
        'No open balance',
    ].join(' | ');
    final avatarColor = AppTheme.colorForLabel(person.name);

    return Semantics(
      button: true,
      label: 'View history for ${person.name}',
      child: Card(
        elevation: 8,
        shadowColor: AppTheme.neonViolet.withValues(alpha: 0.25),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onView,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: avatarColor.withValues(alpha: 0.12),
                  foregroundColor: avatarColor,
                  child: Text(
                    person.name.isEmpty ? '?' : person.name[0].toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        details,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _PersonActionMenu(
                  onView: onView,
                  onEdit: onEdit,
                  onDelete: onDelete,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonActionMenu extends StatelessWidget {
  const _PersonActionMenu({
    required this.onView,
    required this.onEdit,
    required this.onDelete,
  });

  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Person actions',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        switch (value) {
          case 'history':
            onView();
          case 'edit':
            onEdit();
          case 'delete':
            onDelete();
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: 'history',
          child: Row(
            children: [
              Icon(Icons.receipt_long_outlined),
              SizedBox(width: 10),
              Text('History'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit_outlined),
              SizedBox(width: 10),
              Text('Edit'),
            ],
          ),
        ),
        PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete_outline, color: AppTheme.neonRose),
              SizedBox(width: 10),
              Text('Delete'),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettledPeopleEmpty extends StatelessWidget {
  const _SettledPeopleEmpty();

  @override
  Widget build(BuildContext context) {
    return const AppInlineNotice(
      icon: Icons.info_outline,
      message: 'Every saved person currently has an open balance.',
      color: AppTheme.neonCyan,
    );
  }
}

class _MiniLedgerValue extends StatelessWidget {
  const _MiniLedgerValue({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLedger extends StatelessWidget {
  const _EmptyLedger({required this.hasPeople});

  final bool hasPeople;

  @override
  Widget build(BuildContext context) {
    return _EmptyCard(
      icon: hasPeople
          ? Icons.balance_outlined
          : Icons.person_add_alt_1_outlined,
      title: hasPeople ? 'No open balances' : 'No people yet',
      subtitle: hasPeople
          ? 'Borrowing and lending balances will show here.'
          : 'Add a person before tracking loans.',
    );
  }
}
