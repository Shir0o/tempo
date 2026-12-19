import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/ui/history_view.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  testWidgets('History searches activities, notes, and tags', (tester) async {
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    await db.insertActivity(
      const Activity(
        id: 'a0',
        name: 'Coding',
        colorHex: '#2196F3',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    await db.insertActivity(
      const Activity(
        id: 'a1',
        name: 'Reading',
        colorHex: '#4CAF50',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    await db.insertTag(
      const Tag(
        id: 't1',
        name: 'Deep work',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final start = now - const Duration(hours: 3).inMilliseconds;
    await db.insertRecord(
      Record(
        id: 'r0',
        activityId: 'a0',
        startedAtEpochMs: start,
        endedAtEpochMs: start + const Duration(hours: 1).inMilliseconds,
        comment: 'Project alpha',
        timezoneId: 'UTC',
        endTimezoneId: 'UTC',
        createdAtEpochMs: start,
        updatedAtEpochMs: start,
        tagIds: const ['t1'],
      ),
    );
    final start2 = start - const Duration(days: 1).inMilliseconds;
    await db.insertRecord(
      Record(
        id: 'r1',
        activityId: 'a1',
        startedAtEpochMs: start2,
        endedAtEpochMs: start2 + const Duration(minutes: 30).inMilliseconds,
        comment: 'Evening chapter',
        timezoneId: 'UTC',
        endTimezoneId: 'UTC',
        createdAtEpochMs: start2,
        updatedAtEpochMs: start2,
      ),
    );
    final recorder = DayRecorder(database: db, autoSplitAtMidnight: false);
    await recorder.initialize();
    addTearDown(() async {
      recorder.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: HistoryView(database: db, dayRecorder: recorder),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Coding'), findsOneWidget);
    expect(find.text('Reading'), findsOneWidget);

    final field = find.byKey(const ValueKey('history-search-field'));
    await tester.enterText(field, 'project');
    await tester.pumpAndSettle();
    expect(find.text('Coding'), findsOneWidget);
    expect(find.text('Reading'), findsNothing);

    await tester.enterText(field, 'deep work');
    await tester.pumpAndSettle();
    expect(find.text('Coding'), findsOneWidget);
    expect(find.text('Reading'), findsNothing);

    await tester.enterText(field, 'reading');
    await tester.pumpAndSettle();
    expect(find.text('Coding'), findsNothing);
    expect(find.text('Reading'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-search-clear')));
    await tester.pumpAndSettle();
    expect(find.text('Coding'), findsOneWidget);
    expect(find.text('Reading'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-jump-to-date')));
    await tester.pumpAndSettle();
    expect(find.text('Jump to date'), findsWidgets);
  });
}
