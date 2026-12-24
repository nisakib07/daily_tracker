import 'package:intl/intl.dart';

import '../models/money_models.dart';

/// How each person is shown in lists and pickers: their name, plus a detail
/// when someone else has the same name, so two "Rahim"s don't look
/// identical. The detail is the phone number, else the start of the note,
/// else the day they were added; if that still doesn't tell them apart, a
/// number in the order they were added.
///
/// Returns person id -> label. People with a unique name get just the name.
Map<String, String> personLabels(Iterable<Person> people) {
  final byName = <String, List<Person>>{};
  for (final person in people) {
    byName.putIfAbsent(_nameKey(person.name), () => []).add(person);
  }

  final labels = <String, String>{};
  for (final group in byName.values) {
    if (group.length == 1) {
      final person = group.single;
      labels[person.id] = person.name.trim();
      continue;
    }

    final ordered = [...group]
      ..sort((a, b) {
        final byDate = a.createdAt.compareTo(b.createdAt);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
    final details = {for (final person in ordered) person.id: _detail(person)};
    final detailCounts = <String, int>{};
    for (final detail in details.values) {
      detailCounts[detail] = (detailCounts[detail] ?? 0) + 1;
    }
    for (var index = 0; index < ordered.length; index++) {
      final person = ordered[index];
      final detail = details[person.id]!;
      final unique = detailCounts[detail] == 1;
      labels[person.id] = unique
          ? '${person.name.trim()} · $detail'
          : '${person.name.trim()} (${index + 1})';
    }
  }
  return labels;
}

/// The label of [person] among [people]; their plain name if they aren't
/// in [people].
String personLabel(Iterable<Person> people, Person person) =>
    personLabels(people)[person.id] ?? person.name;

/// Whether someone other than [exceptId] is already called [name], ignoring
/// case and spaces around it.
bool personNameTaken(
  Iterable<Person> people,
  String name, {
  String? exceptId,
}) {
  final key = _nameKey(name);
  if (key.isEmpty) return false;
  return people.any(
    (person) => person.id != exceptId && _nameKey(person.name) == key,
  );
}

String _nameKey(String name) =>
    name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String _detail(Person person) {
  final phone = person.phone?.trim() ?? '';
  if (phone.isNotEmpty) return phone;
  final note = (person.note ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
  if (note.isNotEmpty) {
    return note.length <= 24 ? note : '${note.substring(0, 23)}…';
  }
  return 'added ${DateFormat('d MMM yyyy').format(person.createdAt.toLocal())}';
}
