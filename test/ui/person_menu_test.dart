import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/core/state/person_edits.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/ui/dashboard_view.dart';
import 'package:tempo/ui/history/history_widgets.dart';
import 'package:tempo/ui/history_view.dart';
import 'package:tempo/ui/settings_view.dart';
import 'package:tempo/ui/theme/tempo_theme.dart';

/// Press and hold a name under With: rename that Person everywhere, or stop
/// suggesting them until Settings brings them back.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  late TempoDatabase db;
  late DayRecorder recorder;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Shows [view] over three Records, the latest naming Sam and Lee.
  Future<void> open(
    WidgetTester tester,
    Widget Function(TempoDatabase, DayRecorder) view,
  ) async {
    db = await TempoDatabase.openInMemory(factory: databaseFactoryFfiNoIsolate);
    await db.insertActivity(
      const Activity(
        id: 'read',
        name: 'Reading',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final (i, comment) in [
      'John 3 w/ Sam, Lee',
      'w/ Samuel',
      'John 2 w/ Sam',
    ].indexed) {
      await db.insertRecord(
        Record(
          id: 'r$i',
          activityId: 'read',
          startedAtEpochMs: now - (i * 2 + 1) * 1200000,
          endedAtEpochMs: now - (i * 2) * 1200000 - 60000,
          comment: comment,
          timezoneId: 'UTC',
          createdAtEpochMs: 0,
          updatedAtEpochMs: 0,
        ),
      );
    }
    recorder = DayRecorder(database: db, autoSplitAtMidnight: false);
    await recorder.initialize();
    tester.view.physicalSize = const Size(1281, 2856);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTempoTheme().copyWith(
          splashFactory: InkRipple.splashFactory,
        ),
        home: view(db, recorder),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    recorder.dispose();
    await db.close();
  }

  Finder chip(String name) =>
      find.byWidgetPredicate((w) => w is SheetChip && w.label == name);

  Future<void> choose(WidgetTester tester, String name, String action) async {
    await tester.longPress(chip(name));
    await settle(tester);
    await tester.tap(find.text(action));
    await settle(tester);
  }

  String note(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField).last).controller!.text;

  Widget history(TempoDatabase db, DayRecorder recorder) => Scaffold(
    body: HistoryView(database: db, dayRecorder: recorder),
  );

  Future<void> openEditSheet(WidgetTester tester) async {
    await tester.tap(find.text('John 3 w/ Sam, Lee').first);
    await settle(tester);
    expect(chip('Sam'), findsOneWidget);
  }

  Future<List<String>> comments() async => [
    for (final r in await db.getRecords(orderBy: 'started_at_epoch_ms DESC'))
      r.comment,
  ];

  testWidgets('Rename says what will change, applies, and undoes', (
    tester,
  ) async {
    await open(tester, history);
    await openEditSheet(tester);
    await choose(tester, 'Sam', 'Rename');
    expect(find.text('Changes 2 past entries.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'noah');
    await tester.pump();
    await tester.tap(find.text('Rename'));
    await settle(tester);
    expect(await comments(), [
      'John 3 w/ Noah, Lee',
      'w/ Samuel',
      'John 2 w/ Noah',
    ]);
    // The open note follows, so Save can't write the old name back.
    expect(note(tester), 'John 3 w/ Noah, Lee');
    expect(chip('Noah'), findsOneWidget);
    expect(chip('Sam'), findsNothing);
    expect(find.text('Renamed Sam to Noah in 2 past entries'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(await comments(), [
      'John 3 w/ Sam, Lee',
      'w/ Samuel',
      'John 2 w/ Sam',
    ]);
    expect(note(tester), 'John 3 w/ Sam, Lee');
    expect(chip('Sam'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Renaming to a known name says the two become one', (
    tester,
  ) async {
    await open(tester, history);
    await openEditSheet(tester);
    await choose(tester, 'Sam', 'Rename');
    await tester.enterText(find.byType(TextField).last, 'Samuel');
    await tester.pump();
    expect(
      find.text(
        'Changes 2 past entries. Samuel is already in 1 past entry, so the '
        'two become one person.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Merge'));
    await settle(tester);
    expect(await comments(), [
      'John 3 w/ Samuel, Lee',
      'w/ Samuel',
      'John 2 w/ Samuel',
    ]);
    expect(chip('Samuel'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Hide on Today drops the name and its note suggestion', (
    tester,
  ) async {
    await open(
      tester,
      (db, recorder) => DashboardView(database: db, dayRecorder: recorder),
    );
    expect(find.textContaining('w/ Sam, Lee'), findsWidgets);
    await tester.tap(find.text('Edit').first);
    await settle(tester);
    await choose(tester, 'Samuel', 'Hide');
    expect(chip('Samuel'), findsNothing);
    await choose(tester, 'Sam', 'Hide');
    // Named in this note, so it stays until it is tapped off.
    expect(chip('Sam'), findsOneWidget);
    expect(find.text('Sam is hidden. Settings has the list.'), findsOneWidget);
    expect(await HiddenPeople.load(db), ['Sam', 'Samuel']);
    expect(await comments(), [
      'John 3 w/ Sam, Lee',
      'w/ Samuel',
      'John 2 w/ Sam',
    ]);

    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.text('John 4 · w/ Lee'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Settings brings a hidden name back', (tester) async {
    await open(
      tester,
      (db, recorder) => SettingsView(database: db, dayRecorder: recorder),
    );
    await tester.runAsync(() => recorder.setPersonHidden('Sam', hidden: true));
    await settle(tester);
    expect(find.text('1 not suggested'), findsOneWidget);
    await tester.tap(find.text('Hidden names'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show again'));
    await settle(tester);
    expect(find.textContaining('No hidden names.'), findsOneWidget);
    expect(await HiddenPeople.load(db), isEmpty);
    await close(tester);
  });
}
