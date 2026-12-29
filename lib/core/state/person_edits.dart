import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../data/database/tempo_database.dart';
import '../../data/models/models.dart';
import '../../data/models/sync_change.dart';
import 'people_index.dart';
import 'suggestion_feedback.dart';
import 'suggestion_impressions.dart';

/// People the user asked not to be suggested, kept as a JSON list of names in
/// the `settings` table under [storageKey]. It travels in the SQLite database
/// backup; like other settings it is not in the CSV export.
class HiddenPeople {
  const HiddenPeople._();

  static const String storageKey = 'hidden_people';

  /// The hidden names, A to Z. Unreadable data reads as none.
  static Future<List<String>> load(TempoDatabase database) async =>
      _decode(await database.getSetting(storageKey));

  /// The hidden names in lower case, as the suggestion code matches them.
  static Future<Set<String>> loadKeys(TempoDatabase database) async => {
    for (final name in await load(database)) name.toLowerCase(),
  };

  static Future<void> set(
    TempoDatabase database,
    String name, {
    required bool hidden,
  }) => database.db.transaction((txn) async {
    final names = _decode(await database.getSetting(storageKey, executor: txn));
    await database.setSetting(
      storageKey,
      _encode([..._without(names, name), if (hidden) name]),
      executor: txn,
    );
  });

  /// [stored] after renaming [from] to [to]. A new name takes over whether
  /// [from] was hidden; joining a Person who has Records ([joins]) hides the
  /// result only when both were hidden, so a name still in use never vanishes.
  static String _renamed(
    String? stored,
    String from,
    String to, {
    required bool joins,
  }) {
    final names = _decode(stored);
    final fromHidden = _has(names, from);
    final hidden = fromHidden && (!joins || _has(names, to));
    return _encode([..._without(_without(names, from), to), if (hidden) to]);
  }

  static bool _has(List<String> names, String name) =>
      names.any((n) => n.toLowerCase() == name.toLowerCase());

  static List<String> _without(List<String> names, String name) => [
    for (final n in names)
      if (n.toLowerCase() != name.toLowerCase()) n,
  ];

  static String _encode(List<String> names) => jsonEncode(
    names..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())),
  );

  static List<String> _decode(String? stored) {
    if (stored == null || stored.isEmpty) return [];
    try {
      final decoded = jsonDecode(stored);
      return decoded is List ? decoded.whereType<String>().toList() : [];
    } on FormatException {
      return [];
    }
  }
}

/// What renaming a Person changed, enough to take it back.
class PersonRename {
  final String from;
  final String to;

  /// Each changed Record's comment, by Record id.
  final Map<String, ({String before, String after})> comments;

  /// Each changed setting (hidden People, learned suggestions), by key.
  final Map<String, ({String before, String after})> settings;

  const PersonRename({
    required this.from,
    required this.to,
    this.comments = const {},
    this.settings = const {},
  });
}

/// The comments of all Records that name someone, oldest first.
Future<List<String>> commentsWithPeople(TempoDatabase database) async {
  final rows = await database.db.query(
    'records',
    columns: ['comment'],
    where: "comment != ''",
    orderBy: 'ended_at_epoch_ms ASC',
  );
  return [
    for (final row in rows)
      if (peopleIn(row['comment'] as String).isNotEmpty)
        row['comment'] as String,
  ];
}

/// Writes the Person [from] as [to] in the comment of every Record that names
/// them (see [renamePerson]), and in the hidden People and what suggestions
/// learned, which are keyed by name. Every row and its sync change commit in
/// one transaction.
Future<PersonRename> applyPersonRename(
  TempoDatabase database, {
  required String from,
  required String to,
  required int atEpochMs,
}) => database.db.transaction((txn) async {
  final comments = <String, ({String before, String after})>{};
  var joins = false;
  final rows = await txn.query(
    'records',
    columns: ['id', 'comment'],
    where: "comment != ''",
  );
  for (final row in rows) {
    final before = row['comment'] as String;
    joins =
        joins ||
        peopleIn(before).any((n) => n.toLowerCase() == to.toLowerCase());
    final after = renamePerson(before, from, to);
    if (after != before) {
      comments[row['id'] as String] = (before: before, after: after);
    }
  }
  await _writeComments(database, txn, {
    for (final MapEntry(key: id, value: change) in comments.entries)
      id: change.after,
  }, atEpochMs);

  final settings = <String, ({String before, String after})>{};
  Future<void> rewrite(String key, String Function(String) change) async {
    final before = await database.getSetting(key, executor: txn);
    if (before == null || before.isEmpty) return;
    final after = change(before);
    if (after == before) return;
    settings[key] = (before: before, after: after);
    await database.setSetting(key, after, executor: txn);
  }

  await rewrite(
    HiddenPeople.storageKey,
    (stored) => HiddenPeople._renamed(stored, from, to, joins: joins),
  );
  await rewrite(
    SuggestionFeedbackStore.storageKey,
    (stored) => SuggestionFeedbackStore.renamedPerson(stored, from, to),
  );
  await rewrite(
    SuggestionImpressions.storageKey,
    (stored) => SuggestionImpressions.renamedPerson(stored, from, to),
  );
  return PersonRename(
    from: from,
    to: to,
    comments: comments,
    settings: settings,
  );
});

/// Puts back every comment and setting [rename] changed that still reads as it
/// left it; anything edited since is kept.
Future<void> revertPersonRename(
  TempoDatabase database,
  PersonRename rename, {
  required int atEpochMs,
}) => database.db.transaction((txn) async {
  final restored = <String, String>{};
  for (final MapEntry(key: id, value: change) in rename.comments.entries) {
    final rows = await txn.query(
      'records',
      columns: ['comment'],
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isNotEmpty && rows.first['comment'] == change.after) {
      restored[id] = change.before;
    }
  }
  await _writeComments(database, txn, restored, atEpochMs);
  for (final MapEntry(:key, value: change) in rename.settings.entries) {
    if (await database.getSetting(key, executor: txn) == change.after) {
      await database.setSetting(key, change.before, executor: txn);
    }
  }
});

Future<void> _writeComments(
  TempoDatabase database,
  DatabaseExecutor txn,
  Map<String, String> commentById,
  int atEpochMs,
) async {
  for (final MapEntry(key: id, value: comment) in commentById.entries) {
    await txn.update(
      'records',
      {'comment': comment, 'updated_at_epoch_ms': atEpochMs},
      where: 'id = ?',
      whereArgs: [id],
    );
    final row = await txn.query('records', where: 'id = ?', whereArgs: [id]);
    final tags = await txn.query(
      'record_tags',
      columns: ['tag_id'],
      where: 'record_id = ?',
      whereArgs: [id],
    );
    await database.appendChange(
      SyncChange.recordUpsert(
        Record.fromMap(
          row.single,
          tagIds: [for (final tag in tags) tag['tag_id'] as String],
        ),
        atEpochMs: atEpochMs,
      ),
      executor: txn,
    );
  }
}
