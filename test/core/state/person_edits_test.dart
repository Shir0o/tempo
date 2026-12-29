import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/export/csv_export_engine.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/core/state/person_edits.dart';
import 'package:tempo/core/state/suggestion_feedback.dart';
import 'package:tempo/core/state/suggestion_impressions.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late TempoDatabase db;
  late DayRecorder recorder;
  late Directory exports;
  final now = DateTime.utc(2026, 11, 4, 20).millisecondsSinceEpoch;
  const hour = 3600000;

  setUp(() async {
    db = await TempoDatabase.openInMemory();
    exports = await Directory.systemTemp.createTemp('tempo_person_');
    await db.insertActivity(
      const Activity(
        id: 'read',
        name: 'Reading',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    await db.insertTag(
      const Tag(
        id: 'contact',
        name: 'Contact',
        isContact: true,
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    recorder = DayRecorder(
      database: db,
      nowUtcMs: () => now,
      autoSplitAtMidnight: false,
      csvExportEngine: CsvExportEngine(
        database: db,
        exportDirectory: exports,
        debounceDuration: Duration.zero,
      ),
    );
  });

  tearDown(() async {
    recorder.dispose();
    await db.close();
    await exports.delete(recursive: true);
  });

  /// Records an hour apart, except r0, which is two years older.
  Future<void> insert(List<String> comments) async {
    for (final (i, comment) in comments.indexed) {
      final start = i == 0 ? now - 730 * 24 * hour : now - (20 - i) * hour;
      await db.insertRecord(
        Record(
          id: 'r$i',
          activityId: 'read',
          startedAtEpochMs: start,
          endedAtEpochMs: start + hour,
          comment: comment,
          timezoneId: 'UTC',
          tagIds: const ['contact'],
          createdAtEpochMs: 0,
          updatedAtEpochMs: 0,
        ),
      );
    }
  }

  Future<List<String>> comments() async => [
    for (final r in await db.getRecords(orderBy: 'started_at_epoch_ms ASC'))
      r.comment,
  ];

  test('renames in every Record, the change log and the CSV export', () async {
    await insert(['John 1 w/ Sam', 'Sam called', 'w/ Samuel', 'w/ Lee, Sam']);
    final seq = await db.highestChangeSeq();
    final ticks = recorder.recordsRevision.value;

    final rename = await recorder.renamePerson('Sam', 'Noah');

    expect(rename.comments.keys, unorderedEquals(['r0', 'r3']));
    expect(await comments(), [
      'John 1 w/ Noah',
      'Sam called',
      'w/ Samuel',
      'w/ Lee, Noah',
    ]);
    final changed = await db.getRecordById('r0');
    expect(changed!.tagIds, ['contact']);
    expect(changed.updatedAtEpochMs, now);
    expect(await db.changesAfter(seq), hasLength(2));
    expect(recorder.recordsRevision.value, greaterThan(ticks));
    final csv = await exports
        .list(recursive: true)
        .where((f) => f is File && f.path.endsWith('.csv'))
        .cast<File>()
        .first;
    final text = await csv.readAsString();
    expect(text, contains('w/ Lee, Noah'));
    expect(text, isNot(contains('John 1 w/ Sam')));
  });

  test('undo puts back what was not edited since', () async {
    await insert(['w/ Sam', 'w/ Sam, Samuel', 'w/ Samuel']);
    final rename = await recorder.renamePerson('Sam', 'Samuel');
    expect(await comments(), ['w/ Samuel', 'w/ Samuel', 'w/ Samuel']);
    await recorder.annotate('r0', comment: 'Tea w/ Samuel', tagIds: []);

    await recorder.undoRenamePerson(rename);

    expect(await comments(), ['Tea w/ Samuel', 'w/ Sam, Samuel', 'w/ Samuel']);
  });

  test('learned suggestions follow the new name', () async {
    await insert(['John 1 w/ Sam, Lee']);
    final oldKey = SuggestionFeedback.comboKey('read', ['Sam', 'Lee']);
    final newKey = SuggestionFeedback.comboKey('read', ['Noah', 'Lee']);
    await SuggestionFeedbackStore.record(
      database: db,
      activityId: 'read',
      vote: SuggestionVote.logged,
      nowEpochMs: now,
      timezoneId: 'UTC',
      people: ['Sam', 'Lee'],
      recordId: 'r0',
      comment: 'John 1 w/ Sam, Lee',
    );
    await SuggestionImpressions.recordLabel(
      db,
      shown: ['read', oldKey],
      nowEpochMs: now,
    );

    final rename = await recorder.renamePerson('Sam', 'Noah');

    final feedback = (await SuggestionFeedbackStore.load(db)).single;
    expect(feedback.people, ['Noah', 'Lee']);
    expect(feedback.comment, 'John 1 w/ Noah, Lee');
    // Still read as kept exactly as suggested.
    final resolved = await SuggestionFeedbackStore.loadResolved(db);
    expect(resolved.votes.last.vote, SuggestionVote.good);
    final ignored = await SuggestionImpressions.load(db, nowEpochMs: now);
    expect(ignored.keys, unorderedEquals(['read', newKey]));

    await recorder.undoRenamePerson(rename);
    expect((await SuggestionFeedbackStore.load(db)).single.people, [
      'Sam',
      'Lee',
    ]);
  });

  group('hidden People', () {
    test(
      'hide and come back, ignoring case, without touching Records',
      () async {
        await insert(['w/ Sam']);
        final ticks = recorder.recordsRevision.value;
        await recorder.setPersonHidden('Sam', hidden: true);
        await recorder.setPersonHidden('Ana', hidden: true);
        expect(await HiddenPeople.load(db), ['Ana', 'Sam']);
        expect(await comments(), ['w/ Sam']);
        expect(recorder.recordsRevision.value, greaterThan(ticks));

        await recorder.setPersonHidden('sam', hidden: false);
        expect(await HiddenPeople.loadKeys(db), {'ana'});
      },
    );

    test('a hidden Person stays hidden under a new name', () async {
      await insert(['w/ Sam']);
      await recorder.setPersonHidden('Sam', hidden: true);
      await recorder.renamePerson('Sam', 'Noah');
      expect(await HiddenPeople.load(db), ['Noah']);
    });

    test('a shown Person never vanishes by joining another', () async {
      await insert(['w/ Sam', 'w/ Noah']);
      await recorder.setPersonHidden('Noah', hidden: true);
      await recorder.renamePerson('Sam', 'Noah');
      expect(await HiddenPeople.load(db), isEmpty);

      await db.insertRecord(leeRecord);
      await recorder.setPersonHidden('Lee', hidden: true);
      await recorder.renamePerson('Lee', 'Noah');
      expect(await HiddenPeople.load(db), isEmpty);
    });
  });
}

const leeRecord = Record(
  id: 'lee',
  activityId: 'read',
  startedAtEpochMs: 0,
  endedAtEpochMs: 3600000,
  comment: 'w/ Lee',
  timezoneId: 'UTC',
  createdAtEpochMs: 0,
  updatedAtEpochMs: 0,
);
