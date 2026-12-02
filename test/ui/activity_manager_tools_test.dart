import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/ui/activity_manager_view.dart';

Activity _activity(String id, String name, {String iconName = 'schedule'}) =>
    Activity(
      id: id,
      name: name,
      colorHex: '#9AA5C8',
      iconName: iconName,
      createdAtEpochMs: 0,
      updatedAtEpochMs: 0,
    );

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    // Real metrics, so the 320px @ 1.6x layout is measured against the font
    // the app actually ships rather than the square test font.
    final loader = FontLoader('SpaceGrotesk')
      ..addFont(
        rootBundle.load('assets/fonts/SpaceGrotesk-VariableFont_wght.ttf'),
      );
    await loader.load();
  });

  testWidgets('archive can move records into another activity first', (
    tester,
  ) async {
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    await db.insertActivity(_activity('old', 'Old', iconName: '\u{1F4D6}'));
    await db.insertActivity(_activity('new', 'New', iconName: '\u{1F4DA}'));
    await db.insertRecord(
      Record(
        id: 'rec-1',
        activityId: 'old',
        startedAtEpochMs: 1000,
        endedAtEpochMs: 2000,
        comment: 'A note',
        timezoneId: 'UTC',
        createdAtEpochMs: 1000,
        updatedAtEpochMs: 1000,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(home: ActivityManagerView(database: db)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Old').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();

    expect(find.text('Archive Old?'), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('New')),
    );
    await tester.pumpAndSettle();

    final old = await db.getActivityById('old');
    expect(old!.isArchived, isTrue);
    expect(await db.getRecords(activityId: 'old'), isEmpty);
    final moved = await db.getRecords(activityId: 'new');
    expect(moved, hasLength(1));
    expect(moved.single.id, 'rec-1');
    expect(moved.single.comment, 'A note');

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });

  Future<TempoDatabase> dbWithRecord() async {
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    await db.insertActivity(_activity('old', 'Reading', iconName: '\u{1F4D6}'));
    await db.insertRecord(
      Record(
        id: 'rec-1',
        activityId: 'old',
        startedAtEpochMs: 1000,
        endedAtEpochMs: 2000,
        timezoneId: 'UTC',
        createdAtEpochMs: 1000,
        updatedAtEpochMs: 1000,
      ),
    );
    return db;
  }

  Future<void> renameTo(WidgetTester tester, String name) async {
    await tester.tap(find.text('Reading').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), name);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  testWidgets('rename asks how far it reaches, Everywhere first', (
    tester,
  ) async {
    final db = await dbWithRecord();
    await tester.pumpWidget(
      MaterialApp(home: ActivityManagerView(database: db)),
    );
    await tester.pumpAndSettle();

    await renameTo(tester, 'Bible reading');
    expect(find.text('Rename to Bible reading?'), findsOneWidget);
    expect(find.text('Everywhere'), findsOneWidget);
    expect(find.text('From now on only'), findsOneWidget);

    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    final renamed = await db.getActivityById('old');
    expect(renamed!.name, 'Bible reading');
    expect(renamed.isArchived, isFalse);
    expect((await db.getRecordById('rec-1'))!.activityId, 'old');

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });

  testWidgets('rename from now on only keeps past entries on the old name', (
    tester,
  ) async {
    final db = await dbWithRecord();
    await tester.pumpWidget(
      MaterialApp(home: ActivityManagerView(database: db)),
    );
    await tester.pumpAndSettle();

    await renameTo(tester, 'Study');
    await tester.tap(find.text('From now on only'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    final old = await db.getActivityById('old');
    expect(old!.name, 'Reading');
    expect(old.isArchived, isTrue);
    expect((await db.getRecordById('rec-1'))!.activityId, 'old');
    final active = await db.getAllActivities();
    expect(active.map((a) => a.name), ['Study']);

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });

  testWidgets('renaming onto an existing name offers to merge', (tester) async {
    final db = await dbWithRecord();
    await db.insertActivity(_activity('cur', 'Bible', iconName: '\u{1F4DA}'));
    await tester.pumpWidget(
      MaterialApp(home: ActivityManagerView(database: db)),
    );
    await tester.pumpAndSettle();

    await renameTo(tester, 'bible');
    expect(find.text('Merge into Bible?'), findsOneWidget);
    await tester.tap(find.text('Merge'));
    await tester.pumpAndSettle();

    expect((await db.getActivityById('old'))!.isArchived, isTrue);
    expect((await db.getRecordById('rec-1'))!.activityId, 'cur');

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });

  testWidgets('emoji tools are visible and de-duplicate shared icons', (
    tester,
  ) async {
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    await db.insertActivity(_activity('a', 'Sleep', iconName: '\u{1F634}'));
    await db.insertActivity(_activity('b', 'Nap', iconName: '\u{1F634}'));
    await db.insertActivity(_activity('c', 'Coffee', iconName: '\u{2615}'));

    await tester.pumpWidget(
      MaterialApp(home: ActivityManagerView(database: db)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Auto-assign emoji'), findsOneWidget);
    expect(find.text('De-duplicate emoji'), findsOneWidget);
    expect(find.text('1 to change'), findsOneWidget);

    await tester.tap(find.text('De-duplicate emoji'));
    await tester.pumpAndSettle();

    final activities = await db.getAllActivities();
    final icons = activities.map((activity) => activity.iconName).toList();
    expect(icons.toSet(), hasLength(icons.length));
    expect(find.text('All unique'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });

  testWidgets('holds 320x568 at 1.6x text scale without squeezing labels', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    // Short names keep the neighbouring activity grid out of the way; these are
    // the rows under test, not the tiles.
    await db.insertActivity(_activity('a', 'Za', iconName: ''));
    await db.insertActivity(_activity('b', 'Qi', iconName: ''));
    await db.insertActivity(_activity('c', 'Xu', iconName: ''));
    await db.insertActivity(_activity('d', 'Rr', iconName: '\u{1F634}'));
    await db.insertActivity(_activity('e', 'Vv', iconName: '\u{1F634}'));

    await tester.pumpWidget(
      MaterialApp(home: ActivityManagerView(database: db)),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    // Measurement uses the style Text actually renders with: the DefaultTextStyle
    // it inherits from the theme merged with its own style.
    TextStyle effectiveStyle(Finder finder) =>
        DefaultTextStyle.of(tester.element(finder)).style
            .merge(tester.widget<Text>(finder).style);

    // The emoji tool row stacks label over detail, so the label keeps the full
    // column width instead of being squeezed by the detail text.
    final label = find.text('Auto-assign emoji');
    expect(label, findsOneWidget);
    final labelBox = tester.renderObject<RenderBox>(label);
    final labelLineHeight = (TextPainter(
      text: TextSpan(text: 'Auto-assign emoji', style: effectiveStyle(label)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(tester.element(label)),
    )..layout()).height;
    expect(labelBox.size.width, greaterThanOrEqualTo(140));
    expect(labelBox.size.height, lessThanOrEqualTo(labelLineHeight * 2));

    // The header title stays on one line, scaled down rather than wrapped.
    final title = find.text('Activities');
    final titleBox = tester.renderObject<RenderBox>(title);
    final titleLineHeight = (TextPainter(
      text: TextSpan(text: 'Activities', style: effectiveStyle(title)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(tester.element(title)),
    )..layout()).height;
    expect(titleBox.size.height, lessThanOrEqualTo(titleLineHeight));

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
  });
}
