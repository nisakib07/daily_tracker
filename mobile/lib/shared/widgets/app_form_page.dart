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
  final discard = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.delete_outline, color: AppTheme.neonRose),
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
            backgroundColor: AppTheme.neonRose,
            foregroundColor: appFormLabelColor(AppTheme.neonRose),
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

  /// When given, a "Save and add another" button saves and keeps the form
  /// open for the next entry.
  final VoidCallback? onSaveAndAddAnother;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 360;
        return Container(
          padding: EdgeInsets.fromLTRB(
            compact ? 12 : 18,
            12,
            compact ? 12 : 18,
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
              if (onSaveAndAddAnother case final saveAndAddAnother?) ...[
                TextButton.icon(
                  key: const ValueKey('form-save-and-add-another'),
                  onPressed: isSaving || !canSave ? null : saveAndAddAnother,
                  style: TextButton.styleFrom(foregroundColor: accent),
                  icon: const Icon(Icons.playlist_add),
                  label: const Text(
                    'Save and add another',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 6),
              ],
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
                          ? Semantics(
                              label: 'Saving',
                              child: const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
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

EdgeInsets appFormContentPadding(BuildContext context) {
  final horizontal = MediaQuery.sizeOf(context).width < 360 ? 12.0 : 18.0;
  return EdgeInsets.fromLTRB(horizontal, 10, horizontal, 18);
}
