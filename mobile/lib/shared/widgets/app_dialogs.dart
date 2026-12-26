import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

Future<bool> showAppDestructiveConfirmation({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  IconData icon = Icons.delete_outline,
}) async {
  final danger = context.palette.danger;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(icon, color: danger),
      title: Text(title, textAlign: TextAlign.center),
      content: Text(message, textAlign: TextAlign.center),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          icon: Icon(icon),
          label: Text(confirmLabel),
        ),
      ],
    ),
  );

  return confirmed ?? false;
}

/// Asks before a step that matters but can be undone, such as closing an
/// investment. Returns true to go ahead.
Future<bool> showAppConfirmation({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  required IconData icon,
  Color? color,
}) async {
  // Cyan unless the caller picks the accent.
  final fill = color ?? context.palette.cyan;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(icon, color: fill),
      title: Text(title, textAlign: TextAlign.center),
      content: Text(message, textAlign: TextAlign.center),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: fill,
            foregroundColor: _labelOn(fill),
          ),
          onPressed: () => Navigator.of(context).pop(true),
          icon: Icon(icon),
          label: Text(confirmLabel),
        ),
      ],
    ),
  );

  return confirmed ?? false;
}

/// Dark ink or white on [fill], whichever contrasts more.
Color _labelOn(Color fill) {
  const ink = Color(0xFF04231A);
  final luminance = fill.computeLuminance();
  final onInk = (luminance + 0.05) / (ink.computeLuminance() + 0.05);
  final onWhite = 1.05 / (luminance + 0.05);
  return onInk >= onWhite ? ink : Colors.white;
}
