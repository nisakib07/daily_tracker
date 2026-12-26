import 'dart:convert';

import 'money_repository.dart';
import 'secure_cache_store.dart';

// The dashboard snapshot as this phone keeps it, inside the cache store's
// encryption: {"version": 1, "saved_at": ..., "fingerprint": ...,
// "snapshot": {...}}. The fingerprint was added later: a cache written
// before it has none and still loads (its first refresh writes it again),
// and an app from before it ignores it.

/// What [encodeStoredSnapshot] needs. It's copied to the isolate that
/// encodes it, so it holds only data.
class StoredSnapshotJob {
  const StoredSnapshotJob({
    required this.snapshot,
    required this.savedAt,
    required this.storedFingerprint,
  });

  final DashboardSnapshot snapshot;
  final DateTime? savedAt;

  /// The fingerprint of the snapshot already stored, when known. A snapshot
  /// with the same one isn't written again.
  final String? storedFingerprint;
}

/// A snapshot read back from the cache, with when it was saved and its
/// fingerprint (null for a cache from before fingerprints).
typedef StoredSnapshot = ({
  DashboardSnapshot snapshot,
  DateTime? savedAt,
  String? fingerprint,
});

/// The text to store for [job]'s snapshot, or none when it's the snapshot
/// already stored; the result is its fingerprint either way. Runs on a
/// background isolate (see [BackgroundCacheStore]).
CacheEncoding<String> encodeStoredSnapshot(StoredSnapshotJob job) {
  final snapshot = jsonEncode(job.snapshot.toJson());
  final fingerprint = snapshotFingerprint(snapshot);
  if (fingerprint == job.storedFingerprint) {
    return (text: null, result: fingerprint);
  }
  final savedAt = jsonEncode(job.savedAt?.toIso8601String());
  // The same JSON as encoding the envelope as a map, without encoding the
  // snapshot a second time.
  final text =
      '{"version":1,"saved_at":$savedAt,'
      '"fingerprint":"$fingerprint","snapshot":$snapshot}';
  return (text: text, result: fingerprint);
}

/// The snapshot in [text] as [encodeStoredSnapshot] (or an earlier version
/// of the app) stored it; null when it isn't one. Runs on a background
/// isolate like [encodeStoredSnapshot].
StoredSnapshot? decodeStoredSnapshot(String text) {
  if (text.isEmpty) return null;
  final envelope = jsonDecode(text);
  if (envelope is! Map) return null;
  if (envelope['version'] != 1 || envelope['snapshot'] is! Map) return null;

  final fingerprint = envelope['fingerprint'];
  return (
    snapshot: DashboardSnapshot.fromJson(
      Map<String, dynamic>.from(envelope['snapshot'] as Map),
    ),
    savedAt: DateTime.tryParse(envelope['saved_at']?.toString() ?? ''),
    fingerprint: fingerprint is String ? fingerprint : null,
  );
}

/// A short fingerprint of a snapshot's JSON, to tell whether it changed:
/// its length and two 32-bit FNV-1a style hashes with different
/// multipliers. Not a security measure.
String snapshotFingerprint(String json) {
  var first = 0x811c9dc5;
  var second = 0x050c5d1f;
  for (var index = 0; index < json.length; index++) {
    final unit = json.codeUnitAt(index);
    first = ((first ^ unit) * 0x01000193) & 0xffffffff;
    second = ((second ^ unit) * 0x5bd1e995) & 0xffffffff;
  }
  String hex(int value) => value.toRadixString(16).padLeft(8, '0');
  return '${json.length.toRadixString(16)}-${hex(first)}${hex(second)}';
}
