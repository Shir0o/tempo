import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/core/state/record_commands.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/activity.dart';
import 'package:tempo/ui/tempo_app.dart';

/// A Record written outside the visible screen — a note added from Today's
/// snackbar, or a watch intent — must reach History without a manual refresh.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  /// The store and its recorder, torn down even when the test fails: the
  /// in-memory database is shared per process, so a leaked handle would show
  /// its rows to the next test.
  Future<(TempoDatabase, DayRecorder)> openStore() async {
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    for (final activity in const [
      Activity(
        id: 'act-code',
        name: 'Coding',
        colorHex: '#2196F3',
        isPinned: true,
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
      Activity(
        id: 'act-read',
        name: 'Reading',
        colorHex: '#4CAF50',
        isPinned: true,
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    ]) {
      await db.insertActivity(activity);
    }
    final dayRecorder = DayRecorder(database: db, autoSplitAtMidnight: false);
    await dayRecorder.initialize();
    addTearDown(() async {
      dayRecorder.dispose();
      await db.close();
    });
    return (db, dayRecorder);
  }

  Future<void> pumpApp(
    WidgetTester tester,
    TempoDatabase db,
    DayRecorder dayRecorder,
  ) async {
    await tester.pumpWidget(
      TempoApp(
        dayRecorder: dayRecorder,
        database: db,
        commands: PhoneRecordCommands(dayRecorder: dayRecorder),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> openHistory(WidgetTester tester) async {
    await tester.tap(find.text('History'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('a note written on Today shows in History without a refresh', (
    tester,
  ) async {
    final (db, dayRecorder) = await openStore();
    await pumpApp(tester, db, dayRecorder);

    // Today labels, then the snackbar's "Add note" annotates the Record it
    // closed; neither moves the open Lap again.
    final record = await dayRecorder.label('act-read');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await dayRecorder.annotate(
      record.id,
      comment: 'pharmacy run',
      tagIds: const [],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await openHistory(tester);

    expect(find.textContaining('pharmacy run'), findsOneWidget);
  });

  testWidgets('a note written while History is on screen appears in place', (
    tester,
  ) async {
    final (db, dayRecorder) = await openStore();
    await pumpApp(tester, db, dayRecorder);

    final record = await dayRecorder.label('act-read');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await openHistory(tester);
    expect(find.textContaining('pharmacy run'), findsNothing);

    await dayRecorder.annotate(
      record.id,
      comment: 'pharmacy run',
      tagIds: const [],
    );
    await tester.pump();

    // The rows already on screen stay while the Record is re-read.
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('pharmacy run'), findsOneWidget);

    // A write that closes the Lap (a watch label) keeps the rows on screen too.
    await dayRecorder.label('act-code');
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('pharmacy run'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Coding'), findsWidgets);
  });

  testWidgets('the note also reaches the record sheet opened afterwards', (
    tester,
  ) async {
    final (db, dayRecorder) = await openStore();
    await pumpApp(tester, db, dayRecorder);

    final record = await dayRecorder.label('act-read');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await dayRecorder.annotate(
      record.id,
      comment: 'pharmacy run',
      tagIds: const [],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await openHistory(tester);

    await tester.tap(find.textContaining('Reading').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('pharmacy run'), findsWidgets);
  });
}
