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

  testWidgets('the edit sheet keeps Tags to two rows behind "+N more"', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    await db.insertActivity(
      const Activity(
        id: 'a0',
        name: 'Errands',
        colorHex: '#FFB27A',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    const letters = 'ABCDEFGHIJKLMNOPQRST';
    for (final letter in letters.split('')) {
      await db.insertTag(
        Tag(
          id: 't$letter',
          name: 'Tag $letter',
          createdAtEpochMs: 0,
          updatedAtEpochMs: 0,
        ),
      );
    }
    final recorder = DayRecorder(database: db, autoSplitAtMidnight: false);
    await recorder.initialize();
    final record = await recorder.label('a0');
    // The last Tag by name, so it sits past the two rows.
    await recorder.annotate(record.id, comment: '', tagIds: ['tT']);

    await tester.pumpWidget(
      MaterialApp(
        home: HistoryView(database: db, dayRecorder: recorder),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Errands').first);
    await tester.pumpAndSettle();

    Finder inSheet(String text) => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text(text),
    );
    final more = find.textContaining(RegExp(r'^\+\d+ more$'));
    expect(more, findsOneWidget);
    // A selected Tag always shows; unselected ones past the cap wait.
    expect(inSheet('Tag T'), findsOneWidget);
    expect(inSheet('Tag S'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    await tester.tap(find.text('Tag S'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Picked in the picker, so it now shows in the sheet too.
    expect(inSheet('Tag S'), findsOneWidget);
    // Staged, not yet on the Record.
    expect((await db.getRecords()).single.tagIds, ['tT']);

    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      (await db.getRecords()).single.tagIds,
      unorderedEquals(['tT', 'tS']),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    recorder.dispose();
    await db.close();
  });
}
