import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'preferences_sync.dart';

/// A user-defined quick-add shortcut for the expense entry form. Selecting
/// one fills the category, note (from [subCategory]), account, and
/// optionally the amount in a single tap - replacing the old hardcoded
/// breakfast/lunch/dinner list with something each user configures in
/// Settings.
class QuickAddShortcut {
  const QuickAddShortcut({
    required this.id,
    required this.category,
    required this.subCategory,
    required this.accountId,
    this.amount,
  });

  final String id;
  final String category;
  final String subCategory;
  final String accountId;
  final double? amount;

  /// Whether this shortcut files under [name], ignoring case and spaces the
  /// way the category list does.
  bool hasCategory(String name) =>
      category.trim().toLowerCase() == name.trim().toLowerCase();

  QuickAddShortcut withCategory(String name) {
    return QuickAddShortcut(
      id: id,
      category: name,
      subCategory: subCategory,
      accountId: accountId,
      amount: amount,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'category': category,
    'subCategory': subCategory,
    'accountId': accountId,
    if (amount != null) 'amount': amount,
  };

  static QuickAddShortcut? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final category = json['category'];
    final subCategory = json['subCategory'];
    final accountId = json['accountId'];
    if (id is! String || category is! String || subCategory is! String) {
      return null;
    }
    if (accountId is! String) return null;

    final amount = json['amount'];
    return QuickAddShortcut(
      id: id,
      category: category,
      subCategory: subCategory,
      accountId: accountId,
      amount: amount is num ? amount.toDouble() : null,
    );
  }
}

/// Quick-add shortcuts, kept on the phone and synced to the account by
/// [PreferencesSync].
///
/// When a category is renamed, [renameCategory] moves its shortcuts to the
/// new name. When one is removed, its shortcuts are kept as they are: the
/// entry form still files them under their own category, shown in its
/// dropdown, so nothing is quietly saved under another one, and Settings
/// marks them so they can be edited.
class QuickAddShortcutStore {
  static const key = 'dmt_quick_add_shortcuts';

  Future<List<QuickAddShortcut>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return const [];

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map(
            (item) =>
                QuickAddShortcut.fromJson(Map<String, dynamic>.from(item)),
          )
          .whereType<QuickAddShortcut>()
          .toList();
    } on FormatException {
      return const [];
    }
  }

  Future<void> add(QuickAddShortcut shortcut) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await load();
    final updated = [...current, shortcut];
    await prefs.setString(
      key,
      jsonEncode(updated.map((item) => item.toJson()).toList()),
    );
    await PreferencesSync.instance.localChanged();
  }

  Future<void> delete(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await load();
    final updated = current.where((item) => item.id != id).toList();
    await prefs.setString(
      key,
      jsonEncode(updated.map((item) => item.toJson()).toList()),
    );
    await PreferencesSync.instance.localChanged();
  }

  Future<void> update(QuickAddShortcut shortcut) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await load();
    final updated = [
      for (final item in current)
        if (item.id == shortcut.id) shortcut else item,
    ];
    await prefs.setString(
      key,
      jsonEncode(updated.map((item) => item.toJson()).toList()),
    );
    await PreferencesSync.instance.localChanged();
  }

  /// Moves the shortcuts filed under [from] to [to], after that category
  /// was renamed, so tapping one doesn't keep using the old name.
  Future<void> renameCategory(String from, String to) async {
    final renamed = to.trim();
    if (renamed.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final current = await load();
    if (!current.any((item) => item.hasCategory(from))) return;

    final updated = [
      for (final item in current)
        if (item.hasCategory(from)) item.withCategory(renamed) else item,
    ];
    await prefs.setString(
      key,
      jsonEncode(updated.map((item) => item.toJson()).toList()),
    );
    await PreferencesSync.instance.localChanged();
  }
}
