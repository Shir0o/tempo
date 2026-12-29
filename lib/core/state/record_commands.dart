import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../data/models/models.dart';
import '../../data/models/sync_change.dart';
import '../time/timezone_id.dart';
import 'day_recorder.dart';
import 'person_edits.dart';

/// The one interface every UI write path uses.
///
/// Every command runs locally through [DayRecorder] and returns the Record it
/// wrote.
abstract class RecordCommands {
  Future<Record?> label(
    String activityId, {
    String comment = '',
    List<String> tags = const [],
  });

  Future<Record?> split();

  /// Extends the most recent labelled Record over the open Lap, keeping its
  /// note and tags, or labels the Lap as a new Record like it when the two
  /// don't meet. See [DayRecorder.continueLast].
  Future<Record?> continueLast();

  Future<Record?> relabel(String recordId, String? activityId);

  Future<Record?> annotate(
    String recordId, {
    required String comment,
    required List<String> tagIds,
  });

  /// Moves a Record's Edges, and may change the zone each Edge is shown and
  /// exported in. See [DayRecorder.adjustEdges].
  Future<Record?> adjustEdges(
    String recordId, {
    int? startEpochMs,
    int? endEpochMs,
    String? startTimezoneId,
    String? endTimezoneId,
  });

  /// Untracks a Record: the latest one folds back into the open Lap, any
  /// other becomes an Untracked Record in place. See [DayRecorder.delete].
  Future<Record?> clear(String recordId);

  /// Reverses the most recent label or split on the phone, or the Record
  /// [recordId] on a replica. Returns whether anything was undone.
  Future<bool> undo({String? recordId});

  Future<Record?> merge(String leftRecordId, String rightRecordId);

  Future<Record?> splitRecord(String recordId, int atEpochMs);

  /// Puts [activityId] inside [hostRecordId] from [startEpochMs] to
  /// [endEpochMs], splitting the host around it. See [DayRecorder.insertInside].
  Future<Record?> insertInside(
    String hostRecordId, {
    required String activityId,
    required int startEpochMs,
    required int endEpochMs,
  });

  /// Renames a Person in every Record that names them. See
  /// [DayRecorder.renamePerson].
  Future<PersonRename> renamePerson(String from, String to);

  /// Takes back a [renamePerson].
  Future<void> undoRenamePerson(PersonRename rename);

  /// Stops suggesting a Person, or suggests them again. Records keep the name.
  Future<void> setPersonHidden(String name, {required bool hidden});
}

/// The phone's implementation: every command runs locally through
/// [DayRecorder], in the same transaction as its change row.
class PhoneRecordCommands implements RecordCommands {
  final DayRecorder dayRecorder;
  final int Function() _nowUtcMs;
  final FutureOr<String> Function() _getTimezoneId;
  final String Function() _generateIntentId;

  PhoneRecordCommands({
    required this.dayRecorder,
    int Function()? nowUtcMs,
    FutureOr<String> Function()? getTimezoneId,
    String Function()? generateIntentId,
  }) : _nowUtcMs =
           nowUtcMs ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch),
       _getTimezoneId = getTimezoneId ?? localTimezoneId,
       _generateIntentId = generateIntentId ?? (() => const Uuid().v4());

  @override
  Future<Record?> label(
    String activityId, {
    String comment = '',
    List<String> tags = const [],
  }) => dayRecorder.label(activityId, comment: comment, tags: tags);

  @override
  Future<Record?> split() => dayRecorder.split();

  @override
  Future<Record?> continueLast() => dayRecorder.continueLast();

  @override
  Future<Record?> relabel(String recordId, String? activityId) =>
      dayRecorder.relabel(recordId, activityId);

  @override
  Future<Record?> annotate(
    String recordId, {
    required String comment,
    required List<String> tagIds,
  }) => dayRecorder.annotate(recordId, comment: comment, tagIds: tagIds);

  @override
  Future<Record?> adjustEdges(
    String recordId, {
    int? startEpochMs,
    int? endEpochMs,
    String? startTimezoneId,
    String? endTimezoneId,
  }) => dayRecorder.adjustEdges(
    recordId,
    startEpochMs: startEpochMs,
    endEpochMs: endEpochMs,
    startTimezoneId: startTimezoneId,
    endTimezoneId: endTimezoneId,
  );

  @override
  Future<Record?> clear(String recordId) => dayRecorder.delete(recordId);

  @override
  Future<bool> undo({String? recordId}) async {
    if (recordId == null) return dayRecorder.undoLast();
    // Undoing a Record by id is the same compensating command the Mac's undo
    // intent becomes, so it runs through the one guarded path.
    final lap = dayRecorder.lap;
    final result = await dayRecorder.applyIntent(
      SyncIntent.undoRecord(
        intentId: _generateIntentId(),
        tappedAtEpochMs: _nowUtcMs(),
        tappedAtZoneId: await _getTimezoneId(),
        expectedLapStartEpochMs: lap?.startedAtEpochMs ?? 0,
        recordId: recordId,
      ),
    );
    return result.isApplied;
  }

  @override
  Future<Record?> merge(String leftRecordId, String rightRecordId) =>
      dayRecorder.merge(leftRecordId, rightRecordId);

  @override
  Future<Record?> splitRecord(String recordId, int atEpochMs) =>
      dayRecorder.splitRecord(recordId, atEpochMs);
  @override
  Future<Record?> insertInside(
    String hostRecordId, {
    required String activityId,
    required int startEpochMs,
    required int endEpochMs,
  }) => dayRecorder.insertInside(
    hostRecordId,
    activityId: activityId,
    startEpochMs: startEpochMs,
    endEpochMs: endEpochMs,
  );

  @override
  Future<PersonRename> renamePerson(String from, String to) =>
      dayRecorder.renamePerson(from, to);

  @override
  Future<void> undoRenamePerson(PersonRename rename) =>
      dayRecorder.undoRenamePerson(rename);

  @override
  Future<void> setPersonHidden(String name, {required bool hidden}) =>
      dayRecorder.setPersonHidden(name, hidden: hidden);
}
