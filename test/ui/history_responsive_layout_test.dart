import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/ui/activity_icon.dart';
import 'package:tempo/ui/history/activity_picker_sheet.dart';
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

  void useNarrowLargeText(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
  }

  testWidgets('History gutter keeps its timestamp on one line at 320 @ 1.6x', (
    tester,
  ) async {
    useNarrowLargeText(tester);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 288,
            child: HistoryTimelineRow(
              time: '11:49',
              block: SizedBox(height: 48),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final time = find.text('11:49');
    expect(time, findsOneWidget);
    final text = tester.widget<Text>(time);
    expect(text.maxLines, 1);
    expect(text.softWrap, isFalse);
    final paragraph = tester.renderObject<RenderParagraph>(time);
    expect(paragraph.maxLines, 1);
    expect(paragraph.softWrap, isFalse);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      find.ancestor(
        of: time,
        matching: find.byWidgetPredicate(
          (widget) => widget is SizedBox && widget.width == 48,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('open Lap block stacks Untracked and live timer at 320 @ 1.6x', (
    tester,
  ) async {
    useNarrowLargeText(tester);
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    final now = DateTime.utc(2026, 1, 1, 12).millisecondsSinceEpoch;
    await db.setLap(
      Lap(
        startedAtEpochMs:
            now -
            const Duration(hours: 1, minutes: 2, seconds: 3).inMilliseconds,
        startedTimezoneId: 'UTC',
      ),
    );
    final recorder = DayRecorder(
      database: db,
      nowUtcMs: () => now,
      getTimezoneId: () => 'UTC',
      autoSplitAtMidnight: false,
    );
    await recorder.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: HistoryTimelineRow(
              time: '11:49',
              block: HistoryOpenLapBlock(dayRecorder: recorder, since: '11:49'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    final untracked = find.text('Untracked');
    final duration = find.text('01:02:03');
    expect(untracked, findsOneWidget);
    expect(duration, findsOneWidget);
    final untrackedText = tester.widget<Text>(untracked);
    expect(untrackedText.maxLines, 1);
    expect(untrackedText.overflow, TextOverflow.ellipsis);

    final blockRect = tester.getRect(find.byType(HistoryOpenLapBlock));
    final untrackedRect = tester.getRect(untracked);
    final durationRect = tester.getRect(duration);
    expect(durationRect.top, greaterThanOrEqualTo(untrackedRect.bottom));
    expect(untrackedRect.left, greaterThanOrEqualTo(blockRect.left));
    expect(untrackedRect.right, lessThanOrEqualTo(blockRect.right));
    expect(durationRect.right, lessThanOrEqualTo(blockRect.right));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    recorder.dispose();
    await db.close();
  });

  Future<void> expectSideBySideEdgeSteppers(
    WidgetTester tester, {
    required Size size,
    required double textScale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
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
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final start = now - const Duration(hours: 2).inMilliseconds;
    final end = start + const Duration(hours: 1).inMilliseconds;
    await db.insertRecord(
      Record(
        id: 'r0',
        activityId: 'a0',
        startedAtEpochMs: start,
        endedAtEpochMs: end,
        timezoneId: 'UTC',
        endTimezoneId: 'UTC',
        createdAtEpochMs: start,
        updatedAtEpochMs: start,
      ),
    );
    final recorder = DayRecorder(database: db, autoSplitAtMidnight: false);
    await recorder.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: HistoryView(database: db, dayRecorder: recorder),
      ),
    );
    await tester.pumpAndSettle();

    final recordBlock = find.byType(HistoryRecordBlock).first;
    await tester.ensureVisible(recordBlock);
    // The block can be taller than the remaining viewport on a narrow
    // screen, so tap near its visible top edge.
    final recordRect = tester.getRect(recordBlock);
    await tester.tapAt(Offset(recordRect.center.dx, recordRect.top + 12));
    await tester.pumpAndSettle();

    expect(find.byType(EdgeTimesCard), findsOneWidget);
    expect(find.byType(EdgeStepper), findsNWidgets(2));
    expect(find.text('Merge next'), findsNothing);

    // Start and End sit side by side on one line, End on the right.
    Offset center(String label) =>
        tester.getCenter(find.bySemanticsLabel(label));
    expect(
      center('End 5 minutes earlier').dy,
      closeTo(center('Start 5 minutes earlier').dy, 0.5),
    );
    expect(
      center('End 5 minutes later').dy,
      closeTo(center('Start 5 minutes later').dy, 0.5),
    );
    expect(
      center('End 5 minutes earlier').dx,
      greaterThan(center('Start 5 minutes later').dx),
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data != null &&
            RegExp(r'^\d{2}:\d{2}$').hasMatch(widget.data!) &&
            widget.style?.fontSize == 28,
      ),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    recorder.dispose();
    await db.close();
  }

  testWidgets('Record edit sheet puts Start beside End on a phone', (
    tester,
  ) async {
    await expectSideBySideEdgeSteppers(
      tester,
      size: const Size(412, 915),
      textScale: 1.0,
    );
  });

  testWidgets('Record edit sheet puts Start beside End at 320 @ 1.3x', (
    tester,
  ) async {
    await expectSideBySideEdgeSteppers(
      tester,
      size: const Size(320, 568),
      textScale: 1.3,
    );
  });

  testWidgets('Record edit sheet puts Start beside End at 390 @ 1.0x', (
    tester,
  ) async {
    await expectSideBySideEdgeSteppers(
      tester,
      size: const Size(390, 844),
      textScale: 1.0,
    );
  });

  testWidgets('Untrack on the latest Record says it joins the open Lap', (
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
        name: 'Coding',
        colorHex: '#2196F3',
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    final now = DateTime.utc(2026, 1, 1, 12).millisecondsSinceEpoch;
    final start = now - const Duration(hours: 2).inMilliseconds;
    final end = start + const Duration(hours: 1).inMilliseconds;
    await db.insertRecord(
      Record(
        id: 'r0',
        activityId: 'a0',
        startedAtEpochMs: start,
        endedAtEpochMs: end,
        timezoneId: 'UTC',
        endTimezoneId: 'UTC',
        createdAtEpochMs: start,
        updatedAtEpochMs: start,
      ),
    );
    await db.setLap(Lap(startedAtEpochMs: end, startedTimezoneId: 'UTC'));
    final recorder = DayRecorder(
      database: db,
      nowUtcMs: () => now,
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
    await tester.tap(find.byType(HistoryRecordBlock).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Untrack'));
    await tester.tap(find.text('Untrack'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This is your latest Record, so it joins the open Lap. '
        'The Lap will read Untracked since 10:00.',
      ),
      findsOneWidget,
    );
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.byType(ActivityIcon)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Coding')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('10:00–11:00')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    recorder.dispose();
    await db.close();
  });

  testWidgets('Around tiles break names only between words at 320 @ 1.6x', (
    tester,
  ) async {
    useNarrowLargeText(tester);
    const names = ['Morning Time', 'Grooming', 'Coordination'];
    final suggestions = [
      for (final (i, name) in names.indexed)
        Activity(
          id: 'a$i',
          name: name,
          colorHex: '#B39DDB',
          createdAtEpochMs: 0,
          updatedAtEpochMs: 0,
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showActivityPicker(
                context,
                activities: suggestions,
                categories: const [],
                suggestions: suggestions,
                currentId: null,
                subtitle: '07:50–08:15',
                aroundLabel: 'Around 07:50',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    for (final name in names) {
      // The tile comes before the list row with the same name.
      final text = find.text(name).first;
      final paragraph = tester.renderObject<RenderParagraph>(text);
      expect(paragraph.didExceedMaxLines, isFalse, reason: name);
      final lineTops = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: name.length),
          )
          .map((box) => box.top)
          .toSet();
      expect(
        lineTops.length,
        lessThanOrEqualTo(name.split(' ').length),
        reason: name,
      );
      final tile = find.ancestor(of: text, matching: find.byType(InkWell));
      expect(
        tester.getRect(text).bottom,
        lessThanOrEqualTo(tester.getRect(tile.first).bottom),
        reason: name,
      );
    }
  });
}
