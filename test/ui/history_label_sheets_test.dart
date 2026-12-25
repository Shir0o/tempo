import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/ui/history/history_widgets.dart';
import 'package:tempo/ui/history_view.dart';

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final loader = FontLoader('SpaceGrotesk')
      ..addFont(
        rootBundle.load('assets/fonts/SpaceGrotesk-VariableFont_wght.ttf'),
      );
    await loader.load();
  });

  final day = DateTime.now().toUtc().subtract(const Duration(days: 1));
  int at(int hour, [int minute = 0]) => DateTime.utc(
    day.year,
    day.month,
    day.day,
    hour,
    minute,
  ).millisecondsSinceEpoch;

  /// One closed Record 13:00–15:00, of Errands or Untracked.
  Future<(TempoDatabase, DayRecorder)> open(
    WidgetTester tester, {
    required String? activityId,
    Size size = const Size(427, 952),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    for (final (name, color) in [
      ('Errands', '#FFB27A'),
      ('Lunch', '#FFC94A'),
      ('Music', '#9C27B0'),
      ('Walk', '#5EE6D0'),
    ]) {
      await db.insertActivity(
        Activity(
          id: name,
          name: name,
          colorHex: color,
          createdAtEpochMs: 0,
          updatedAtEpochMs: 0,
        ),
      );
    }
    await db.insertRecord(
      Record(
        id: 'host',
        activityId: activityId,
        startedAtEpochMs: at(13),
        endedAtEpochMs: at(15),
        timezoneId: 'UTC',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    final recorder = DayRecorder(
      database: db,
      getTimezoneId: () => 'UTC',
      autoSplitAtMidnight: false,
    );
    await recorder.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: HistoryView(database: db, dayRecorder: recorder),
      ),
    );
    await tester.pumpAndSettle();
    return (db, recorder);
  }

  Future<void> close(
    WidgetTester tester,
    (TempoDatabase, DayRecorder) opened,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    opened.$2.dispose();
    await opened.$1.close();
  }

  Future<void> openAddInside(WidgetTester tester) async {
    await tester.tap(find.text('Errands').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add inside…'));
    await tester.tap(find.text('Add inside…'));
    await tester.pumpAndSettle();
  }

  testWidgets('Add inside puts the time first and names whose it is', (
    tester,
  ) async {
    final opened = await open(tester, activityId: 'Errands');
    await openAddInside(tester);

    expect(find.text('Add inside Errands'), findsOneWidget);
    expect(find.text('When was it?'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.byType(InsideTimeCard)).dy,
      lessThan(tester.getTopLeft(find.text('What was it?').last).dy),
    );
    final disabled = find.widgetWithText(FilledButton, 'Pick an Activity');
    expect(tester.widget<FilledButton>(disabled).onPressed, isNull);

    // Search, pick: the search clears and the time card takes the name.
    await tester.enterText(find.byType(TextField).last, 'lun');
    await tester.pumpAndSettle();
    expect(find.text('Walk'), findsNothing);
    await tester.tap(find.text('Lunch'));
    await tester.pumpAndSettle();
    expect(find.text('Walk'), findsOneWidget);
    expect(find.text('When was Lunch?'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('From 5 minutes later'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Lunch'));
    await tester.pumpAndSettle();

    final records = await opened.$1.getRecords()
      ..sort((a, b) => a.startedAtEpochMs.compareTo(b.startedAtEpochMs));
    expect(
      [
        for (final r in records)
          (r.activityId, r.startedAtEpochMs, r.endedAtEpochMs),
      ],
      [
        ('Errands', at(13), at(13, 45)),
        ('Lunch', at(13, 45), at(14, 20)),
        ('Errands', at(14, 20), at(15)),
      ],
    );
    await close(tester, opened);
  });

  testWidgets('Untracked labels in one tap from the tiles', (tester) async {
    final opened = await open(tester, activityId: null);
    await tester.tap(find.text('What was it?'));
    await tester.pumpAndSettle();
    expect(find.text('Split or adjust'), findsOneWidget);

    await tester.tap(find.text('Walk'));
    await tester.pumpAndSettle();
    expect((await opened.$1.getRecords()).single.activityId, 'Walk');
    await close(tester, opened);
  });

  testWidgets('Split or adjust opens the edit sheet', (tester) async {
    final opened = await open(tester, activityId: null);
    await tester.tap(find.text('What was it?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Split or adjust'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);
    await close(tester, opened);
  });

  testWidgets('both sheets fit 320 wide at 1.6x text', (tester) async {
    const size = Size(320, 700);
    var opened = await open(
      tester,
      activityId: 'Errands',
      size: size,
      textScale: 1.6,
    );
    await openAddInside(tester);
    expect(find.text('Add inside Errands'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester, opened);

    opened = await open(tester, activityId: null, size: size, textScale: 1.6);
    await tester.tap(find.text('What was it?'));
    await tester.pumpAndSettle();
    expect(find.text('Split or adjust'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester, opened);
  });
}
