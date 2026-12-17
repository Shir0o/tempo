import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/core/state/record_commands.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/ui/dashboard_view.dart';

/// Stands in for [PhoneRecordCommands]: records every command instead of
/// writing a Record, so a widget test can see which seam the UI used.
class _RecordingCommands implements RecordCommands {
  final List<String> calls = [];

  @override
  Future<Record?> label(
    String activityId, {
    String comment = '',
    List<String> tags = const [],
  }) async {
    calls.add('label:$activityId');
    return null;
  }

  @override
  Future<Record?> split() async {
    calls.add('split');
    return null;
  }

  @override
  Future<Record?> continueLast() async {
    calls.add('continueLast');
    return null;
  }

  @override
  Future<Record?> relabel(String recordId, String? activityId) async {
    calls.add('relabel:$recordId:$activityId');
    return null;
  }

  @override
  Future<Record?> annotate(
    String recordId, {
    required String comment,
    required List<String> tagIds,
  }) async {
    calls.add('annotate:$recordId');
    return null;
  }

  @override
  Future<Record?> adjustEdges(
    String recordId, {
    int? startEpochMs,
    int? endEpochMs,
    String? startTimezoneId,
    String? endTimezoneId,
  }) async {
    calls.add('adjustEdges:$recordId');
    return null;
  }

  @override
  Future<Record?> clear(String recordId) async {
    calls.add('clear:$recordId');
    return null;
  }

  @override
  Future<bool> undo({String? recordId}) async {
    calls.add('undo:${recordId ?? '-'}');
    return true;
  }

  @override
  Future<Record?> merge(String leftRecordId, String rightRecordId) async {
    calls.add('merge:$leftRecordId:$rightRecordId');
    return null;
  }

  @override
  Future<Record?> splitRecord(String recordId, int atEpochMs) async {
    calls.add('splitRecord:$recordId');
    return null;
  }

  @override
  Future<Record?> insertInside(
    String hostRecordId, {
    required String activityId,
    required int startEpochMs,
    required int endEpochMs,
  }) async {
    calls.add('insertInside:$hostRecordId:$activityId');
    return null;
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  Future<(TempoDatabase, DayRecorder)> openStore() async {
    final db = await TempoDatabase.openInMemory(
      factory: databaseFactoryFfiNoIsolate,
    );
    await db.insertActivity(
      const Activity(
        id: 'act-code',
        name: 'Coding',
        colorHex: '#2196F3',
        isPinned: true,
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    await db.insertActivity(
      const Activity(
        id: 'act-read',
        name: 'Reading',
        colorHex: '#4CAF50',
        isPinned: true,
        createdAtEpochMs: 0,
        updatedAtEpochMs: 0,
      ),
    );
    final dayRecorder = DayRecorder(database: db, autoSplitAtMidnight: false);
    await dayRecorder.initialize();
    return (db, dayRecorder);
  }

  testWidgets('the Dashboard labels through RecordCommands, not DayRecorder', (
    tester,
  ) async {
    final (db, dayRecorder) = await openStore();
    final commands = _RecordingCommands();

    await tester.pumpWidget(
      MaterialApp(
        home: DashboardView(
          dayRecorder: dayRecorder,
          database: db,
          commands: commands,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byKey(const ValueKey('activity-block-act-code')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(commands.calls, contains('label:act-code'));
    // The UI went through the seam; the fake writes no Record.
    expect(await db.getRecords(), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    dayRecorder.dispose();
    await db.close();
  });

  testWidgets('Last logged adds a note to the latest Record from Today', (
    tester,
  ) async {
    final (db, dayRecorder) = await openStore();
    await dayRecorder.label('act-code');

    await tester.pumpWidget(
      MaterialApp(
        home: DashboardView(dayRecorder: dayRecorder, database: db),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('LAST LOGGED'), findsOneWidget);
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'pharmacy run');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final records = await db.getRecords(trackedOnly: true);
    expect(records.single.comment, 'pharmacy run');
    expect(find.text('Edit note'), findsOneWidget);
    expect(find.textContaining('pharmacy run'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    dayRecorder.dispose();
    await db.close();
  });
}
