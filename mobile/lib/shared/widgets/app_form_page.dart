import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Dark ink for labels on the light neon accents.
const appFormDarkLabel = Color(0xFF04231A);

/// The label colour for text on an [accent] fill: dark ink or white,
/// whichever contrasts more. White on the neon accents was only 1.4 to
/// 3.2:1; the darker accents keep white.
Color appFormLabelColor(Color accent) {
  final fill = accent.computeLuminance();
  final onDark = (fill + 0.05) / (appFormDarkLabel.computeLuminance() + 0.05);
  final onWhite = 1.05 / (fill + 0.05);
  return onDark >= onWhite ? appFormDarkLabel : Colors.white;
}

/// Asks whether to throw away what was entered on a form. Returns true to
/// discard it.
Future<bool> confirmDiscardChanges(BuildContext context) async {
  final rose = context.palette.rose;
  final discard = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(Icons.delete_outline, color: rose),
      title: const Text('Discard changes?', textAlign: TextAlign.center),
      content: const Text(
        "What you entered hasn't been saved and will be lost.",
        textAlign: TextAlign.center,
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep editing'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: rose,
            foregroundColor: appFormLabelColor(rose),
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Discard'),
        ),
      ],
    ),
  );
  return discard ?? false;
}

class AppFormPage extends StatelessWidget {
  const AppFormPage({
    super.key,
    required this.title,
    required this.accent,
    required this.child,
    this.actions,
    this.isSaving = false,
    this.hasUnsavedChanges,
    this.closeResult = false,
  });

  final String title;
  final Color accent;
  final Widget child;
  final List<Widget>? actions;

  /// While a save runs, the page can't be closed by its close button or the
  /// back gesture, so a save that still goes through isn't mistaken for a
  /// cancelled one.
  final bool isSaving;

  /// Whether leaving now would throw away something the user entered. When
  /// given, it's checked whenever the user tries to leave (close button,
  /// back gesture, or a Cancel that calls [Navigator.maybePop]), and they're
  /// asked first if it returns true.
  final bool Function()? hasUnsavedChanges;

  /// What closing the page returns. True once something was saved from
  /// it, as with "Save and add another", so the screen that opened it
  /// still refreshes when the user then closes it.
  final bool closeResult;

  Future<void> _close(BuildContext context) async {
    if (isSaving) return;
    final dirty = hasUnsavedChanges?.call() ?? false;
    if (dirty && !await confirmDiscardChanges(context)) return;
    if (context.mounted) Navigator.of(context).pop(closeResult);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !isSaving && hasUnsavedChanges == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _close(context);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            onPressed: isSaving ? null : () => _close(context),
            icon: const Icon(Icons.close),
          ),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: actions,
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth > 640
                  ? 640.0
                  : constraints.maxWidth;
              return Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  height: constraints.maxHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      border: Border(
                        top: BorderSide(color: accent, width: 3),
                        left: constraints.maxWidth > 640
                            ? BorderSide(
                                color: Theme.of(
                                  context,
                                ).colorScheme.outlineVariant,
                              )
                            : BorderSide.none,
                        right: constraints.maxWidth > 640
                            ? BorderSide(
                                color: Theme.of(
                                  context,
                                ).colorScheme.outlineVariant,
                              )
                            : BorderSide.none,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.16),
                          blurRadius: 32,
                          offset: const Offset(0, -6),
                        ),
                      ],
                    ),
                    child: FocusTraversalGroup(child: child),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class AppFormHeader extends StatelessWidget {
  const AppFormHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.3)),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.28),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Icon(icon, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
              ),
              Text(
                subtitle,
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

class AppFormActionBar extends StatelessWidget {
  const AppFormActionBar({
    super.key,
    required this.accent,
    required this.saveLabel,
    required this.isSaving,
    required this.onCancel,
    required this.onSave,
    this.canSave = true,
    this.onSaveAndAddAnother,
  });

  final Color accent;
  final String saveLabel;
  final bool isSaving;
  final bool canSave;
  final VoidCallback onCancel;
  final VoidCallback onSave;

  /// When given, an "Add another" button saves and keeps the form open for
  /// the next entry. It shares the row with Cancel and Save, so the bar
  /// stays one row high above the keyboard.
  final VoidCallback? onSaveAndAddAnother;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 360;
        final horizontal = compact ? 12.0 : 18.0;
        return Container(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            12,
            horizontal,
            compact ? 12 : 18,
          ),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (onSaveAndAddAnother case final saveAndAddAnother?)
                _AddAnotherActionRow(
                  width: constraints.maxWidth - 2 * horizontal,
                  gap: compact ? 8 : 10,
                  accent: accent,
                  saveLabel: saveLabel,
                  isSaving: isSaving,
                  canSave: canSave,
                  onCancel: onCancel,
                  onSave: onSave,
                  onSaveAndAddAnother: saveAndAddAnother,
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: isSaving ? null : onCancel,
                        child: const Text(
                          'Cancel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    SizedBox(width: compact ? 8 : 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: isSaving || !canSave ? null : onSave,
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: appFormLabelColor(accent),
                        ),
                        icon: isSaving
                            ? const _SavingIndicator()
                            : const Icon(Icons.check),
                        label: Text(
                          isSaving ? 'Saving...' : saveLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SavingIndicator extends StatelessWidget {
  const _SavingIndicator();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Saving',
      child: const SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }
}

/// Room around a label in the buttons of the one-row bar with Add another,
/// a little less than the theme's so all three fit on a phone.
const _rowButtonPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 12);

/// A button's icon and the gap between it and its label.
const _rowButtonIcon = 18.0 + 8.0;

/// An icon-only button: the smallest comfortable touch target.
const _rowIconButton = 48.0;

const _noStates = <WidgetState>{};

/// What a button in the one-row bar shows. On a narrow screen, or with a
/// large text size, Cancel becomes an icon first, then Save and Add another
/// drop their icons, so the labels stay whole. Only when even that doesn't
/// fit does Add another become an icon too.
class _RowFit {
  const _RowFit({
    required this.cancelIcon,
    required this.anotherIcon,
    required this.anotherLabel,
    required this.saveIcon,
  });

  final bool cancelIcon;
  final bool anotherIcon;
  final bool anotherLabel;
  final bool saveIcon;

  static const _choices = [
    _RowFit(
      cancelIcon: false,
      anotherIcon: true,
      anotherLabel: true,
      saveIcon: true,
    ),
    _RowFit(
      cancelIcon: true,
      anotherIcon: true,
      anotherLabel: true,
      saveIcon: true,
    ),
    _RowFit(
      cancelIcon: true,
      anotherIcon: true,
      anotherLabel: true,
      saveIcon: false,
    ),
    _RowFit(
      cancelIcon: true,
      anotherIcon: false,
      anotherLabel: true,
      saveIcon: false,
    ),
    _RowFit(
      cancelIcon: true,
      anotherIcon: true,
      anotherLabel: false,
      saveIcon: false,
    ),
  ];

  double cancelWidth(_RowLabels labels) {
    return cancelIcon ? _rowIconButton : labels.cancel;
  }

  double anotherWidth(_RowLabels labels) {
    if (!anotherLabel) return _rowIconButton;
    return labels.another + (anotherIcon ? _rowButtonIcon : 0);
  }

  double saveWidth(_RowLabels labels) {
    return labels.save + (saveIcon ? _rowButtonIcon : 0);
  }

  /// The first choice whose buttons fit in [room], or the last one.
  static _RowFit choose(_RowLabels labels, double room) {
    for (final fit in _choices) {
      final needed =
          fit.cancelWidth(labels) +
          fit.anotherWidth(labels) +
          fit.saveWidth(labels);
      if (needed <= room) return fit;
    }
    return _choices.last;
  }
}

/// How wide each button of the one-row bar is with its label alone, in the
/// buttons' own text style and the reader's text size.
class _RowLabels {
  const _RowLabels({
    required this.cancel,
    required this.another,
    required this.save,
  });

  factory _RowLabels.measure(BuildContext context, String saveLabel) {
    final fallback = Theme.of(context).textTheme.labelLarge;
    final outlinedTheme = OutlinedButtonTheme.of(context).style;
    final filledTheme = FilledButtonTheme.of(context).style;
    final outlined = outlinedTheme?.textStyle?.resolve(_noStates) ?? fallback;
    final filled = filledTheme?.textStyle?.resolve(_noStates) ?? fallback;
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);

    double button(String label, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      );
      painter.layout();
      final labelWidth = painter.width;
      painter.dispose();
      return labelWidth + _rowButtonPadding.horizontal;
    }

    final save = button(saveLabel, filled);
    final saving = button('Saving...', filled);
    return _RowLabels(
      cancel: button('Cancel', outlined),
      another: button('Add another', outlined),
      save: save > saving ? save : saving,
    );
  }

  final double cancel;
  final double another;
  final double save;
}

/// Cancel, Add another and Save in one row, so the bar takes no more room
/// above the keyboard than a plain Cancel and Save.
class _AddAnotherActionRow extends StatelessWidget {
  const _AddAnotherActionRow({
    required this.width,
    required this.gap,
    required this.accent,
    required this.saveLabel,
    required this.isSaving,
    required this.canSave,
    required this.onCancel,
    required this.onSave,
    required this.onSaveAndAddAnother,
  });

  final double width;
  final double gap;
  final Color accent;
  final String saveLabel;
  final bool isSaving;
  final bool canSave;
  final VoidCallback onCancel;
  final VoidCallback onSave;
  final VoidCallback onSaveAndAddAnother;

  @override
  Widget build(BuildContext context) {
    final labels = _RowLabels.measure(context, saveLabel);
    // A little slack for rounding, so a label that only just fits isn't
    // cut short by a fraction of a pixel.
    final fit = _RowFit.choose(labels, width - 2 * gap - 4);
    final saveEnabled = !isSaving && canSave;
    final scheme = Theme.of(context).colorScheme;
    final disabledBorder = scheme.onSurface.withValues(alpha: 0.12);

    final cancel = fit.cancelIcon
        ? Tooltip(
            message: 'Cancel',
            excludeFromSemantics: true,
            child: OutlinedButton(
              key: const ValueKey('form-cancel'),
              onPressed: isSaving ? null : onCancel,
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size.square(_rowIconButton),
                fixedSize: const Size.square(_rowIconButton),
              ),
              child: const Icon(Icons.close, semanticLabel: 'Cancel'),
            ),
          )
        : OutlinedButton(
            key: const ValueKey('form-cancel'),
            onPressed: isSaving ? null : onCancel,
            style: OutlinedButton.styleFrom(padding: _rowButtonPadding),
            child: const Text(
              'Cancel',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );

    final anotherSide = WidgetStateProperty.resolveWith((states) {
      final disabled = states.contains(WidgetState.disabled);
      return BorderSide(
        color: disabled ? disabledBorder : accent.withValues(alpha: 0.55),
      );
    });
    const iconOnly = Size.square(_rowIconButton);
    final anotherStyle = OutlinedButton.styleFrom(
      foregroundColor: accent,
      padding: fit.anotherLabel ? _rowButtonPadding : EdgeInsets.zero,
      minimumSize: iconOnly,
      fixedSize: fit.anotherLabel ? null : iconOnly,
    ).copyWith(side: anotherSide);
    const anotherText = Text(
      'Add another',
      semanticsLabel: 'Save and add another',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final onAnother = saveEnabled ? onSaveAndAddAnother : null;
    final another = Tooltip(
      message: 'Save and add another',
      excludeFromSemantics: true,
      child: !fit.anotherLabel
          ? OutlinedButton(
              key: const ValueKey('form-save-and-add-another'),
              onPressed: onAnother,
              style: anotherStyle,
              child: const Icon(
                Icons.playlist_add,
                semanticLabel: 'Save and add another',
              ),
            )
          : fit.anotherIcon
          ? OutlinedButton.icon(
              key: const ValueKey('form-save-and-add-another'),
              onPressed: onAnother,
              style: anotherStyle,
              icon: const Icon(Icons.playlist_add),
              label: anotherText,
            )
          : OutlinedButton(
              key: const ValueKey('form-save-and-add-another'),
              onPressed: onAnother,
              style: anotherStyle,
              child: anotherText,
            ),
    );

    final saveStyle = FilledButton.styleFrom(
      backgroundColor: accent,
      foregroundColor: appFormLabelColor(accent),
      padding: _rowButtonPadding,
    );
    final saveText = Text(
      isSaving ? 'Saving...' : saveLabel,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final save = fit.saveIcon
        ? FilledButton.icon(
            key: const ValueKey('form-save'),
            onPressed: saveEnabled ? onSave : null,
            style: saveStyle,
            icon: isSaving
                ? const _SavingIndicator()
                : const Icon(Icons.check),
            label: saveText,
          )
        : FilledButton(
            key: const ValueKey('form-save'),
            onPressed: saveEnabled ? onSave : null,
            style: saveStyle,
            child: saveText,
          );

    // The labelled buttons share the row in proportion to what their
    // labels need, so the spare room is spread without squeezing one.
    int share(double needed) => (needed * 10).round();
    return Row(
      children: [
        if (fit.cancelIcon)
          cancel
        else
          Expanded(flex: share(fit.cancelWidth(labels)), child: cancel),
        SizedBox(width: gap),
        if (fit.anotherLabel)
          Expanded(flex: share(fit.anotherWidth(labels)), child: another)
        else
          another,
        SizedBox(width: gap),
        Expanded(flex: share(fit.saveWidth(labels)), child: save),
      ],
    );
  }
}

EdgeInsets appFormContentPadding(BuildContext context) {
  final horizontal = MediaQuery.sizeOf(context).width < 360 ? 12.0 : 18.0;
  return EdgeInsets.fromLTRB(horizontal, 10, horizontal, 18);
}
