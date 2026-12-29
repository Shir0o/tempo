/// Which earlier Records feed AutoAdvance and RecurringNote suggestions
/// (see CONTEXT.md). Pure and deterministic: callers load the Records and
/// show the results.
///
/// A MidnightSplit half carries the same note as the Record after it, so it is
/// skipped: one meeting counts once.
library;

import '../../data/models/models.dart';
import '../time/timezone_id.dart';
import 'auto_advance.dart';
import 'people_index.dart';

/// A note to offer for one Activity: the full comment (reading, People and
/// any free text) and the People it names.
class RecurringNote {
  final String activityId;
  final String comment;
  final List<String> people;

  const RecurringNote({
    required this.activityId,
    required this.comment,
    required this.people,
  });

  RecurringNote withPersonRenamed(String from, String to) => RecurringNote(
    activityId: activityId,
    comment: renamePerson(comment, from, to),
    people: renamedPeople(people, from, to),
  );
}

/// The AutoAdvance reading for a new Record of [activityId], from the Records
/// that started before [beforeEpochMs]. The key is the Activity plus the
/// reading group of [firstPerson] (any case): every Record of the Activity
/// that names someone in that group, whoever came and in whatever order they
/// were named. With no Person, the Activity's Records that name no one.
///
/// When [note] is given, only Records in the same reading stream are used:
/// two same-named events with different trailing notes or Bible books do not
/// feed each other's next reading. Null when nothing matches or the latest
/// reading has no number.
String? suggestedReading(
  Iterable<Record> records, {
  required String activityId,
  String? firstPerson,
  String? note,
  required int beforeEpochMs,
}) {
  final earlier = [
    for (final r in records)
      if (_counts(r) &&
          r.activityId == activityId &&
          r.startedAtEpochMs < beforeEpochMs &&
          (note == null || _sameNoteStream(r.comment, note)))
        r,
  ];
  final groups = _readingGroups(earlier);
  final group = firstPerson == null
      ? null
      : groups[_groupKey(activityId, firstPerson)];
  bool inGroup(String person) => groups[_groupKey(activityId, person)] == group;
  bool matches(Record r) {
    if (firstPerson == null) return _firstPerson(r.comment) == null;
    return group != null && peopleIn(r.comment).any(inGroup);
  }

  return autoAdvance(_latestFirst(earlier.where(matches).toList()));
}

/// [comment] with its reading (the text before the NameMarker) set to [next]
/// when that reading is empty or still the [previous] suggestion. A reading
/// the user typed is returned unchanged. With no [next], an untouched
/// suggestion is removed.
String withSuggestedReading(
  String comment, {
  required String? previous,
  required String? next,
}) {
  final reading = splitComment(comment).reading;
  if (reading.isNotEmpty && reading != previous) return comment;
  return _withReading(comment, next ?? '');
}

/// The RecurringNote for the moment [targetEpochMs], read in [targetZoneId]:
/// a note for the same Activity that started on the same weekday within an
/// hour of the target's time of day, on at least 2 of the last 4 such
/// weekdays before the target's date. Each Record's weekday and hour are read
/// in its own start zone.
///
/// A note is the same when it names the same People; one that names no one
/// is the same when its text matches apart from its numbers. With
/// [activityId] null, any Activity may match; the note seen on the most days
/// wins, then the most recent. The latest matching note is offered with its
/// reading moved on by AutoAdvance (keyed on its first Person), or as written
/// when it has no number.
///
/// People in [hidden] (lower case) are left out of the note, and a note that
/// names only them does not count.
RecurringNote? recurringNote(
  Iterable<Record> records, {
  String? activityId,
  Set<String> hidden = const {},
  required int targetEpochMs,
  required String targetZoneId,
}) {
  final target = wallClockAt(targetZoneId, targetEpochMs);
  final targetMinutes = target.hour * 60 + target.minute;
  final weekdays = {
    for (var week = 1; week <= 4; week++)
      DateTime.utc(target.year, target.month, target.day - 7 * week),
  };

  final days = <String, Set<DateTime>>{};
  final latest = <String, Record>{};
  for (final r in records) {
    if (!_counts(r)) continue;
    if (activityId != null && r.activityId != activityId) continue;
    if (_namesOnlyHidden(r.comment, hidden)) continue;
    final wall = wallClockAt(r.timezoneId, r.startedAtEpochMs);
    final date = DateTime.utc(wall.year, wall.month, wall.day);
    if (!weekdays.contains(date)) continue;
    if ((wall.hour * 60 + wall.minute - targetMinutes).abs() > 60) continue;
    final key = '${r.activityId}\n${_noteKey(r.comment)}';
    (days[key] ??= {}).add(date);
    final seen = latest[key];
    if (seen == null || r.startedAtEpochMs > seen.startedAtEpochMs) {
      latest[key] = r;
    }
  }

  String? best;
  for (final key in days.keys) {
    if (days[key]!.length < 2) continue;
    if (best == null) {
      best = key;
      continue;
    }
    final byDays = days[key]!.length.compareTo(days[best]!.length);
    final byRecency = latest[key]!.startedAtEpochMs.compareTo(
      latest[best]!.startedAtEpochMs,
    );
    if (byDays > 0 || (byDays == 0 && byRecency > 0)) best = key;
  }
  if (best == null) return null;

  final note = latest[best]!;
  final people = peopleIn(note.comment);
  final String? reading;
  if (people.isNotEmpty) {
    reading = suggestedReading(
      records,
      activityId: note.activityId!,
      firstPerson: people.first,
      note: note.comment,
      beforeEpochMs: targetEpochMs,
    );
  } else {
    final noteKey = _noteKey(note.comment);
    reading = autoAdvance(
      _latestFirst([
        for (final r in records)
          if (_counts(r) &&
              r.activityId == note.activityId &&
              r.startedAtEpochMs < targetEpochMs &&
              _noteKey(r.comment) == noteKey)
            r,
      ]),
    );
  }
  return _withoutHidden(
    RecurringNote(
      activityId: note.activityId!,
      comment: reading == null
          ? note.comment.trim()
          : _withReading(note.comment, reading),
      people: people,
    ),
    hidden,
  );
}

/// Up to [limit] combo suggestions for the Today row: the RecurringNote of
/// any Activity first, then the latest Records of [activityIds] that name
/// People, one per Activity, reading group and stream (see [suggestedReading]),
/// with the People of the group's latest Record and its trailing note kept.
/// A combo offers its People and, when AutoAdvance finds one, the next reading.
/// People in [hidden] (lower case) are left out, and so is a combo that names
/// only them.
List<RecurringNote> comboSuggestions(
  Iterable<Record> records, {
  required List<String> activityIds,
  required int targetEpochMs,
  required String targetZoneId,
  Set<String> hidden = const {},
  int limit = 2,
}) {
  final result = <RecurringNote>[];
  final seen = <String>{};
  final groups = _readingGroups([
    for (final r in records)
      if (_counts(r) && r.startedAtEpochMs < targetEpochMs) r,
  ]);
  // One combo per reading group and stream, so a group whose attendance or
  // name order changes still shows once, while two same-named events with
  // different notes or books stay separate.
  String comboKey(String activityId, String comment, List<String> people) {
    final base = people.isEmpty
        ? '$activityId\n'
        : groups[_groupKey(activityId, people.first)] ??
              _groupKey(activityId, people.first);
    final stream = _streamOf(comment);
    return '$base\n${stream.extra}\n${stream.book}';
  }

  final recurring = recurringNote(
    records,
    targetEpochMs: targetEpochMs,
    targetZoneId: targetZoneId,
    hidden: hidden,
  );
  if (recurring != null) {
    result.add(recurring);
    seen.add(
      comboKey(recurring.activityId, recurring.comment, recurring.people),
    );
  }

  final candidates = _latestFirstRecords([
    for (final r in records)
      if (_counts(r) &&
          r.startedAtEpochMs < targetEpochMs &&
          activityIds.contains(r.activityId))
        r,
  ]);
  for (final r in candidates) {
    if (result.length >= limit) break;
    final people = peopleIn(r.comment);
    if (people.isEmpty ||
        _namesOnlyHidden(r.comment, hidden) ||
        !seen.add(comboKey(r.activityId!, r.comment, people))) {
      continue;
    }
    final reading = suggestedReading(
      records,
      activityId: r.activityId!,
      firstPerson: people.first,
      note: r.comment,
      beforeEpochMs: targetEpochMs,
    );
    result.add(
      _withoutHidden(
        RecurringNote(
          activityId: r.activityId!,
          comment: withPeople(_withReading(r.comment, reading ?? ''), people),
          people: people,
        ),
        hidden,
      ),
    );
  }
  return result.take(limit).toList();
}

bool _counts(Record r) =>
    r.activityId != null && !r.isMidnightSplit && r.comment.trim().isNotEmpty;

bool _namesOnlyHidden(String comment, Set<String> hidden) {
  if (hidden.isEmpty) return false;
  final people = peopleIn(comment);
  return people.isNotEmpty &&
      people.every((person) => hidden.contains(person.toLowerCase()));
}

RecurringNote _withoutHidden(RecurringNote note, Set<String> hidden) {
  final shown = [
    for (final person in note.people)
      if (!hidden.contains(person.toLowerCase())) person,
  ];
  if (shown.length == note.people.length) return note;
  return RecurringNote(
    activityId: note.activityId,
    comment: withPeople(note.comment, shown),
    people: shown,
  );
}

/// The key of [person] (any case) on [activityId]'s Records.
String _groupKey(String activityId, String person) =>
    '$activityId\n${person.toLowerCase()}';

/// The reading group of each Person on each Activity in [records], keyed by
/// [_groupKey]: People named on the same Record share a group, and so does
/// anyone named with any of them. A group that meets with different People
/// each time, or names them in another order, stays one group.
Map<String, String> _readingGroups(Iterable<Record> records) {
  final parent = <String, String>{};
  String root(String key) {
    var r = key;
    while (parent[r] != r) {
      r = parent[r]!;
    }
    return parent[key] = r;
  }

  for (final r in records) {
    if (r.activityId == null) continue;
    String? first;
    for (final person in peopleIn(r.comment)) {
      final key = _groupKey(r.activityId!, person);
      parent.putIfAbsent(key, () => key);
      if (first == null) {
        first = root(key);
      } else {
        parent[root(key)] = first;
      }
    }
  }
  return {for (final key in parent.keys) key: root(key)};
}

String? _firstPerson(String comment) {
  final people = peopleIn(comment);
  return people.isEmpty ? null : people.first.toLowerCase();
}

/// What makes two notes "the same" for a RecurringNote: the whole note with
/// numbers blanked. Different books, plans or trailing words are different
/// notes even when they name the same People, so two same-named events with
/// separate Bible-reading streams never feed each other.
String _noteKey(String comment) {
  return comment
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\d+'), '#')
      .replaceAll(RegExp(r'\s+'), ' ');
}

/// The part of a note that separates two streams of the same Activity: the
/// trailing words (for example a plan name), or, when there are none, the
/// Bible book being read.
class _NoteStream {
  final String extra;
  final String book;

  const _NoteStream(this.extra, this.book);
}

String _normalizeStreamText(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

_NoteStream _streamOf(String comment) {
  final split = splitComment(comment);
  final extra = _normalizeStreamText(split.extra);
  final book = RegExp(
    r'^\s*((?:[1-3]\s*)?[\p{L}.]+)',
    unicode: true,
  ).firstMatch(split.reading);
  return _NoteStream(
    extra,
    book == null ? '' : _normalizeStreamText(book.group(1)!),
  );
}

/// Whether [candidate] belongs to the same stream as [target]. A note with
/// trailing words owns that stream; an otherwise unmarked record is generic
/// and may fill in, but only in the same Bible book. A note without trailing
/// words stays in its book, so two books read side by side do not cross.
bool _sameNoteStream(String candidate, String target) {
  final c = _streamOf(candidate);
  final t = _streamOf(target);
  if (t.extra.isNotEmpty) {
    if (c.extra == t.extra) return true;
    if (c.extra.isNotEmpty) return false;
    return t.book.isEmpty || c.book.isEmpty || c.book == t.book;
  }
  if (c.extra.isNotEmpty) return false;
  return t.book.isEmpty || c.book.isEmpty || c.book == t.book;
}

List<Record> _latestFirstRecords(List<Record> records) =>
    records..sort((a, b) => b.startedAtEpochMs.compareTo(a.startedAtEpochMs));

List<String> _latestFirst(List<Record> records) => [
  for (final r in _latestFirstRecords(records)) r.comment,
];

/// [comment] with the text before its NameMarker replaced by [reading].
String _withReading(String comment, String reading) {
  final trimmed = comment.trim();
  final rest = trimmed.substring(splitComment(comment).reading.length).trim();
  if (reading.isEmpty) return rest;
  if (rest.isEmpty) return reading;
  return '$reading $rest';
}
