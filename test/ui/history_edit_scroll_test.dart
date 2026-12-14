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

  testWidgets('saving an edit keeps the History scroll position', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    await db.insertActivity(
      const Activity(
        id: 'a0',
        name: 'Errands',
        colorHex: '#FF8FB8',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    final recorder = DayRecorder(database: db, autoSplitAtMidnight: false);
    await recorder.initialize();

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    for (var i = 0; i < 40; i++) {
      final start = now - i * 10 * 60 * 1000;
      await db.insertRecord(
        Record(
          id: 'r$i',
          activityId: 'a0',
          startedAtEpochMs: start,
          endedAtEpochMs: start + 5 * 60 * 1000,
          comment: 'entry $i',
          timezoneId: 'UTC',
          createdAtEpochMs: start,
          updatedAtEpochMs: start,
        ),
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        home: HistoryView(database: db, dayRecorder: recorder),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    final before = scrollable.position.pixels;
    expect(before, greaterThan(0));

    await tester.tap(find.text('Errands').hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, closeTo(before, 1));

    await tester.pumpWidget(const SizedBox.shrink());
    recorder.dispose();
    await db.close();
  });
}
