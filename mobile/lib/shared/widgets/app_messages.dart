import 'package:material_ui/material_ui.dart';

/// Shows [message] in a snack bar at the bottom of the screen, in place of
/// any message already there.
///
/// ScaffoldMessenger queues snack bars, so a second message used to wait
/// until the first had timed out, and three in a row took over ten seconds
/// to read. Now the newest message is shown right away and older ones,
/// showing or waiting, are dropped. An [action] (Undo, Retry) is shown on
/// the message as usual; it goes too if a newer message replaces it.
void showAppMessage(
  BuildContext context,
  String message, {
  SnackBarAction? action,
}) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(message), action: action));
}
