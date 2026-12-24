String toSupabaseTimestamp(DateTime value) {
  return value.toUtc().toIso8601String();
}

DateTime parseLocalDateTime(Object? value) {
  return parseNullableLocalDateTime(value) ??
      DateTime.fromMillisecondsSinceEpoch(0);
}

DateTime? parseNullableLocalDateTime(Object? value) {
  if (value == null) return null;
  final parsed = value is DateTime
      ? value
      : DateTime.tryParse(value.toString());
  if (parsed == null) return null;
  return parsed.isUtc ? parsed.toLocal() : parsed;
}

/// [value]'s calendar day in local time, at midnight.
DateTime dateOnly(DateTime value) {
  final local = value.isUtc ? value.toLocal() : value;
  return DateTime(local.year, local.month, local.day);
}

/// A calendar day as Postgres `date` columns take it ("2026-12-05"). Only
/// the local year, month and day count; there's no time or time zone to
/// shift it, so a day never moves when it's read back on another phone.
String toSupabaseDate(DateTime value) {
  final day = dateOnly(value);
  final year = day.year.toString().padLeft(4, '0');
  final month = day.month.toString().padLeft(2, '0');
  final date = day.day.toString().padLeft(2, '0');
  return '$year-$month-$date';
}

/// Reads a `date` column ("2026-12-05") as that local calendar day. A full
/// timestamp is read as its local day. Null when missing or unreadable.
DateTime? parseSupabaseDate(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return dateOnly(value);
  final text = value.toString().trim();
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
  if (match != null) {
    return DateTime(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }
  final parsed = parseNullableLocalDateTime(text);
  return parsed == null ? null : dateOnly(parsed);
}

/// The earliest date the app offers when picking a transaction date or
/// browsing history. It used to be 2020, which hid older history.
final earliestPickableDate = DateTime(2000);

/// First and last dates for a date picker starting at [initial]: from
/// [earliestPickableDate] to today, widened to include [initial] itself. A
/// record already dated outside that range (imported, or entered on the
/// website) would otherwise make the picker fail when edited. Future dates
/// aren't offered: an entry dated ahead would change today's balance
/// before the money moves.
({DateTime first, DateTime last}) pickableDateRange(
  DateTime initial, {
  DateTime? now,
}) {
  DateTime dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);
  final day = dateOnly(initial);
  final today = dateOnly(now ?? DateTime.now());
  return (
    first: day.isBefore(earliestPickableDate) ? day : earliestPickableDate,
    last: day.isAfter(today) ? day : today,
  );
}
