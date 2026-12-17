import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/core/time/timezone_id.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';

const int hourMs = 3600000;
const String zone = 'America/Los_Angeles';

int at(int hour, [int minute = 0]) => epochMsFromWallClock(
  DateTime.utc(2026, 6, 1, hour, minute),
  zone,
  referenceEpochMs: DateTime.utc(2026, 6, 1, 12).millisecondsSinceEpoch,
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late TempoDatabase db;
  late DayRecorder recorder;
  late int nowUtc;
  late int idCounter;

  const commute = Activity(
    id: 'act-commute',
    name: 'Commute',
    colorHex: '#5C6BC0',
    createdAtEpochMs: 0,
    updatedAtEpochMs: 0,
  );
  const lunch = Activity(
    id: 'act-lunch',
    name: 'Lunch',
    colorHex: '#FFB300',
    createdAtEpochMs: 0,
    updatedAtEpochMs: 0,
  );
  const travelTag = Tag(
    id: 'tag-travel',
    name: 'Travel',
    createdAtEpochMs: 0,
    updatedAtEpochMs: 0,
  );

  /// Commute 11:30–13:30 with a note and a tag, then an open Lap from 13:30.
  late Record host;

  setUp(() async {
    db = await TempoDatabase.openInMemory(factory: databaseFactoryFfi);
    await db.insertActivity(commute);
    await db.insertActivity(lunch);
    await db.insertTag(travelTag);

    idCounter = 0;
    nowUtc = at(11, 30);
    recorder = DayRecorder(
      database: db,
      nowUtcMs: () => nowUtc,
      generateId: () => 'rec-${++idCounter}',
      getTimezoneId: () => zone,
    );
    await recorder.initialize();
    nowUtc = at(13, 30);
    host = await recorder.label(
      commute.id,
      comment: 'w/ Sam',
      tags: [travelTag.id],
    );
    // Past the Undo grace window, so only the test that wants Undo has it.
    nowUtc = at(15);
  });

  tearDown(() async {
    recorder.dispose();
    await db.close();
  });

  Future<List<Record>> records() =>
      db.getRecords(orderBy: 'started_at_epoch_ms ASC');

  test(
    'puts an Activity in the middle, splitting the host around it',
    () async {
      final inner = await recorder.insertInside(
        host.id,
        activityId: lunch.id,
        startEpochMs: at(12),
        endEpochMs: at(13),
      );

      final all = await records();
      expect(all, hasLength(3));
      expect(all[0].endedAtEpochMs, all[1].startedAtEpochMs);
      expect(all[1].endedAtEpochMs, all[2].startedAtEpochMs);

      expect(all[0].id, host.id);
      expect(all[0].startedAtEpochMs, at(11, 30));
      expect(all[0].endedAtEpochMs, at(12));
      expect(all[1].id, inner.id);
      expect(all[1].startedAtEpochMs, at(12));
      expect(all[1].endedAtEpochMs, at(13));
      expect(all[2].id, isNot(host.id));
      expect(all[2].id, isNot(inner.id));
      expect(all[2].startedAtEpochMs, at(13));
      expect(all[2].endedAtEpochMs, at(13, 30));

      expect(all[0].activityId, commute.id);
      expect(all[1].activityId, lunch.id);
      expect(all[2].activityId, commute.id);
      for (final outer in [all[0], all[2]]) {
        expect(outer.comment, 'w/ Sam');
        expect(outer.tagIds, [travelTag.id]);
      }
      expect(all[1].comment, '');
      expect(all[1].tagIds, isEmpty);
      expect(
        all[0].durationMs + all[1].durationMs + all[2].durationMs,
        2 * hourMs,
      );
      for (final record in all) {
        expect(record.timezoneId, zone);
        expect(record.endTimezoneId, zone);
      }
    },
  );

  test('a range touching the host start leaves one outer piece', () async {
    final inner = await recorder.insertInside(
      host.id,
      activityId: lunch.id,
      startEpochMs: at(11, 30),
      endEpochMs: at(12),
    );

    final all = await records();
    expect(all, hasLength(2));
    expect(all[0].id, inner.id);
    expect(all[0].activityId, lunch.id);
    expect(all[0].comment, '');
    expect(all[0].endedAtEpochMs, at(12));
    expect(all[1].id, host.id);
    expect(all[1].activityId, commute.id);
    expect(all[1].startedAtEpochMs, at(12));
    expect(all[1].endedAtEpochMs, at(13, 30));
    expect(all[1].comment, 'w/ Sam');
    expect(all[1].tagIds, [travelTag.id]);
  });

  test('a range touching the host end leaves one outer piece', () async {
    final inner = await recorder.insertInside(
      host.id,
      activityId: lunch.id,
      startEpochMs: at(13),
      endEpochMs: at(13, 30),
    );

    final all = await records();
    expect(all, hasLength(2));
    expect(all[0].id, host.id);
    expect(all[0].activityId, commute.id);
    expect(all[0].endedAtEpochMs, at(13));
    expect(all[0].comment, 'w/ Sam');
    expect(all[0].tagIds, [travelTag.id]);
    expect(all[1].id, inner.id);
    expect(all[1].activityId, lunch.id);
    expect(all[1].startedAtEpochMs, at(13));
    expect(all[1].endedAtEpochMs, at(13, 30));
  });

  test('refuses a range that is not strictly a part of the host', () async {
    final before = await db.getRecordById(host.id);
    Future<void> expectRefused(int start, int end) => expectLater(
      recorder.insertInside(
        host.id,
        activityId: lunch.id,
        startEpochMs: start,
        endEpochMs: end,
      ),
      throwsA(isA<RecordEditRefused>()),
    );

    await expectRefused(at(12), at(12)); // empty
    await expectRefused(at(13), at(12)); // backwards
    await expectRefused(at(11), at(12)); // starts before the host
    await expectRefused(at(13), at(14)); // ends after the host
    await expectRefused(at(11, 30), at(13, 30)); // the whole host

    final all = await records();
    expect(all, hasLength(1));
    expect(all.single, equals(before));
  });

  test('works inside an Untracked Record', () async {
    final untracked = await recorder.relabel(host.id, null);

    await recorder.insertInside(
      untracked.id,
      activityId: lunch.id,
      startEpochMs: at(12),
      endEpochMs: at(13),
    );

    final all = await records();
    expect(all, hasLength(3));
    expect(all[0].activityId, isNull);
    expect(all[1].activityId, lunch.id);
    expect(all[2].activityId, isNull);
  });

  test('Undo restores the host and removes the new pieces', () async {
    nowUtc = at(13, 30);
    await recorder.insertInside(
      host.id,
      activityId: lunch.id,
      startEpochMs: at(12),
      endEpochMs: at(13),
    );
    nowUtc += 1000;

    expect(await recorder.undoLast(), isTrue);

    final all = await records();
    expect(all, hasLength(1));
    expect(all.single.id, host.id);
    expect(all.single.startedAtEpochMs, at(11, 30));
    expect(all.single.endedAtEpochMs, at(13, 30));
    expect(all.single.activityId, commute.id);
    expect(all.single.comment, 'w/ Sam');
    expect(all.single.tagIds, [travelTag.id]);
  });
}
