part of 'dashboard_screen.dart';

class _TransactionTile extends StatelessWidget {
  const _TransactionTile({
    required this.transaction,
    this.accountName,
    this.onEdit,
    this.onDelete,
  });

  final TransactionRecord transaction;

  /// An account's name from its id, to title a reconcile ("Reconciled
  /// bKash").
  final String Function(String accountId)? accountName;
  final ValueChanged<TransactionRecord>? onEdit;
  final ValueChanged<TransactionRecord>? onDelete;

  @override
  Widget build(BuildContext context) {
    final color = transactionColor(transaction);
    final amountText = transactionAmountText(transaction);
    final reconcile = transaction.isReconcileAdjustment
        ? reconcileNoteParts(transaction.note)
        : null;

    final leading = Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        reconcile != null
            ? Icons.fact_check_outlined
            : _iconFor(transaction.type),
        color: color,
        size: 20,
      ),
    );
    final String title;
    final List<String> subtitleLabels;
    if (reconcile != null) {
      // "Reconciled bKash" over "Dec 24 | Real balance ৳4,230".
      final accountId = transaction.toAccountId ?? transaction.fromAccountId;
      final name = accountId == null ? '' : accountName?.call(accountId) ?? '';
      title = name.isEmpty ? 'Reconciled' : 'Reconciled $name';
      subtitleLabels = [
        'Real balance ${reconcile.realBalance}',
        ?reconcile.note,
      ];
    } else {
      // The note ("Breakfast", "Rickshaw") is what people remember, so it
      // leads and the category follows in the small line. Without a note
      // the category is the title, as before.
      final category = transaction.category ?? transaction.type;
      var note = transaction.note?.trim() ?? '';
      final labels = <String>[];
      if (category == mimiCategory) {
        // Mimi-time expenses keep what they were for at the start of the
        // note ("Transport · Rickshaw"); show it like a category instead:
        // Rickshaw over "Sep 28 | Transport | Mimi".
        final parts = MimiTime.split(note);
        if (parts.whatFor != null) labels.add(parts.whatFor!);
        note = parts.note;
      }
      labels.add(category);
      title = note.isEmpty ? labels.first : note;
      subtitleLabels = labels.where((label) => label != title).toList();
    }
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        Text(
          [
            formatShortDate(transaction.displayDate),
            ...subtitleLabels,
          ].join(' | '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (transaction.pending)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_upload_outlined,
                  size: 14,
                  color: AppTheme.neonAmber,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Waiting to sync',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: AppTheme.neonAmber,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    final amount = Text(
      amountText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.end,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w900,
      ),
    );
    final hasActions = onEdit != null || onDelete != null;

    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onEdit == null ? null : () => onEdit!(transaction),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 320;
              final actions = hasActions
                  ? _TransactionActionsMenu(
                      transaction: transaction,
                      onEdit: onEdit,
                      onDelete: onDelete,
                    )
                  : null;

              if (compact) {
                return Column(
                  children: [
                    Row(
                      children: [
                        leading,
                        const SizedBox(width: 12),
                        Expanded(child: details),
                        ?actions,
                      ],
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.only(left: 50),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: amount,
                      ),
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(child: details),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 118),
                    child: amount,
                  ),
                  if (actions != null) ...[const SizedBox(width: 2), actions],
                ],
              );
            },
          ),
        ),
      ),
    );

    final semanticContent = Semantics(
      button: onEdit != null,
      label:
          '$title, ${subtitleLabels.map((label) => '$label, ').join()}$amountText, ${formatShortDate(transaction.displayDate)}${transaction.pending ? ', waiting to sync' : ''}',
      hint: onEdit != null
          ? 'Open to edit. More transaction actions are available.'
          : null,
      child: content,
    );

    if (!hasActions) return semanticContent;

    final direction = onEdit != null && onDelete != null
        ? DismissDirection.horizontal
        : onEdit != null
        ? DismissDirection.startToEnd
        : DismissDirection.endToStart;

    return Semantics(
      customSemanticsActions: {
        if (onEdit != null)
          const CustomSemanticsAction(label: 'Edit transaction'): () {
            onEdit!(transaction);
          },
        if (onDelete != null)
          const CustomSemanticsAction(label: 'Delete transaction'): () {
            onDelete!(transaction);
          },
      },
      child: Dismissible(
        key: ValueKey('transaction-swipe-${transaction.id}'),
        direction: direction,
        dismissThresholds: const {
          DismissDirection.startToEnd: 0.28,
          DismissDirection.endToStart: 0.28,
        },
        movementDuration: const Duration(milliseconds: 180),
        resizeDuration: null,
        background: const _SwipeActionBackground(
          alignment: Alignment.centerLeft,
          color: AppTheme.neonCyan,
          icon: Icons.edit_outlined,
          label: 'Edit',
        ),
        secondaryBackground: const _SwipeActionBackground(
          alignment: Alignment.centerRight,
          color: AppTheme.neonRose,
          icon: Icons.delete_outline,
          label: 'Delete',
        ),
        confirmDismiss: (swipeDirection) async {
          if (swipeDirection == DismissDirection.startToEnd) {
            onEdit?.call(transaction);
          } else if (swipeDirection == DismissDirection.endToStart) {
            onDelete?.call(transaction);
          }
          return false;
        },
        child: semanticContent,
      ),
    );
  }

  IconData _iconFor(String type) {
    return switch (type) {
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
}

class _SwipeActionBackground extends StatelessWidget {
  const _SwipeActionBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final leftAligned = alignment == Alignment.centerLeft;
    final foreground = _readableOn(color);
    return Container(
      alignment: alignment,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        mainAxisAlignment: leftAligned
            ? MainAxisAlignment.start
            : MainAxisAlignment.end,
        children: [
          if (!leftAligned) ...[
            Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Icon(icon, color: foreground, size: 20),
          if (leftAligned) ...[
            const SizedBox(width: 8),
            Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Dark ink or white, whichever contrasts more with [fill]. White on the
/// neon fills was 1.6:1 on cyan and 2.9:1 on rose; the dark ink the filled
/// buttons already use is above 4.5:1 on both.
Color _readableOn(Color fill) {
  const ink = Color(0xFF04231A);
  final fillLuminance = fill.computeLuminance();
  final inkContrast = (fillLuminance + 0.05) / (ink.computeLuminance() + 0.05);
  final whiteContrast = 1.05 / (fillLuminance + 0.05);
  return inkContrast >= whiteContrast ? ink : Colors.white;
}

class _TransactionActionsMenu extends StatelessWidget {
  const _TransactionActionsMenu({
    required this.transaction,
    this.onEdit,
    this.onDelete,
  });

  final TransactionRecord transaction;
  final ValueChanged<TransactionRecord>? onEdit;
  final ValueChanged<TransactionRecord>? onDelete;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Transaction actions',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        if (value == 'edit') onEdit?.call(transaction);
        if (value == 'delete') onDelete?.call(transaction);
      },
      itemBuilder: (context) => [
        if (onEdit != null)
          const PopupMenuItem(
            value: 'edit',
            child: Row(
              children: [
                Icon(Icons.edit_outlined, size: 18),
                SizedBox(width: 8),
                Text('Edit'),
              ],
            ),
          ),
        if (onDelete != null)
          PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete_outline, color: AppTheme.neonRose, size: 18),
                const SizedBox(width: 8),
                Text('Delete', style: TextStyle(color: AppTheme.neonRose)),
              ],
            ),
          ),
      ],
    );
  }
}
