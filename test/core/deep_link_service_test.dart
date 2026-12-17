import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tempo/core/state/day_recorder.dart';
import 'package:tempo/core/state/record_commands.dart';
import 'package:tempo/data/database/tempo_database.dart';
import 'package:tempo/data/models/models.dart';
import 'package:tempo/core/deep_link_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DeepLinkService', () {
    late TempoDatabase db;
    late DayRecorder dayRecorder;
    late DeepLinkService deepLinkService;
    late int mockTime;
    late int idCounter;
    late List<String> errors;

    setUp(() async {
      db = await TempoDatabase.openInMemory();
      mockTime = 1000000000;
      idCounter = 0;
      errors = [];

      await db.insertActivity(
        const Activity(
          id: 'act-coding',
          name: 'Coding',
          colorHex: '#4CAF50',
          createdAtEpochMs: 1000000000,
          updatedAtEpochMs: 1000000000,
        ),
      );

      await db.insertActivity(
        const Activity(
          id: 'act-workout',
          name: 'Workout',
          colorHex: '#FF5722',
          createdAtEpochMs: 1000000000,
          updatedAtEpochMs: 1000000000,
        ),
      );

      await db.insertTag(
        const Tag(
          id: 'tag-deep',
          name: 'DeepWork',
          createdAtEpochMs: 1000000000,
          updatedAtEpochMs: 1000000000,
        ),
      );

      await db.setSetting(DeepLinkService.automationSetting, 'true');

      dayRecorder = DayRecorder(
        database: db,
        nowUtcMs: () => mockTime,
        generateId: () => 'rec-${++idCounter}',
        getTimezoneId: () => 'America/Los_Angeles',
      );
      await dayRecorder.initialize();

      deepLinkService = DeepLinkService(
        commands: PhoneRecordCommands(dayRecorder: dayRecorder),
        database: db,
        nowUtcMs: () => mockTime,
        generateId: () => 'gen-${++idCounter}',
        onError: errors.add,
      );
    });

    tearDown(() async {
      dayRecorder.dispose();
      await db.close();
    });

    group('tempo://start', () {
      test('labels the open Lap with the Activity, comment and tags', () async {
        mockTime += 60000;

        final success = await deepLinkService.handleUrl(
          'tempo://start?activity=Coding&comment=Review%20PR%20w/%20Alice&tags=DeepWork',
        );

        expect(success, isTrue);
        final records = await db.getRecords();
        expect(records.length, equals(1));
        expect(records.first.activityId, equals('act-coding'));
        expect(records.first.comment, equals('Review PR w/ Alice'));
        expect(records.first.tagIds, contains('tag-deep'));
        expect(records.first.startedAtEpochMs, equals(1000000000));
        expect(records.first.endedAtEpochMs, equals(1000060000));
        expect(dayRecorder.lap!.startedAtEpochMs, equals(1000060000));
      });

      test('creates new tags when they do not exist', () async {
        final success = await deepLinkService.handleUrl(
          'tempo://start?activity=Coding&comment=Fingerpicking&tags=Music,Hobby',
        );

        expect(success, isTrue);
        final records = await db.getRecords();
        expect(records.length, equals(1));

        final activity = await db.getActivityById(records.first.activityId!);
        expect(activity, isNotNull);
        expect(activity!.name, equals('Coding'));

        final tags = await db.getAllTags();
        expect(tags.any((t) => t.name == 'Music'), isTrue);
        expect(tags.any((t) => t.name == 'Hobby'), isTrue);
        expect(records.first.tagIds.length, equals(2));
      });

      test('refuses an unknown Activity without changing the Lap', () async {
        mockTime += 60000;
        final activitiesBefore = await db.getAllActivities(
          includeArchived: true,
        );

        final lapStart = dayRecorder.lap!.startedAtEpochMs;
        final recordsBefore = await db.getRecords();

        final success = await deepLinkService.handleUrl(
          'tempo://start?activity=Guitar%20Practice',
        );

        expect(success, isFalse);
        expect(deepLinkService.lastError, contains('Guitar Practice'));
        expect(errors.single, contains('Guitar Practice'));
        expect(await db.getRecords(), hasLength(recordsBefore.length));
        expect(dayRecorder.lap!.startedAtEpochMs, equals(lapStart));
        expect(
          await db.getAllActivities(includeArchived: true),
          hasLength(activitiesBefore.length),
        );
      });

      test('refuses deep links when external automation is off', () async {
        await db.setSetting(DeepLinkService.automationSetting, 'false');
        mockTime += 60000;
        final lapStart = dayRecorder.lap!.startedAtEpochMs;

        final start = await deepLinkService.handleUrl(
          'tempo://start?activity=Coding',
        );
        final split = await deepLinkService.handleUrl('tempo://split');

        expect(start, isFalse);
        expect(split, isFalse);
        expect(deepLinkService.lastError, contains('automation'));
        expect(await db.getRecords(), isEmpty);
        expect(dayRecorder.lap!.startedAtEpochMs, equals(lapStart));
      });

      test(
        'refusal log carries a stable code, not the raw identifier',
        () async {
          final logs = <String>[];
          final previous = debugPrint;
          debugPrint = (message, {wrapWidth}) {
            if (message != null) logs.add(message);
          };
          addTearDown(() => debugPrint = previous);

          final success = await deepLinkService.handleUrl(
            'tempo://start?activity=Guitar%20Practice',
          );

          expect(success, isFalse);
          final joined = logs.join('\n');
          expect(joined, contains('unknown_activity'));
          expect(joined, isNot(contains('Guitar')));
        },
      );

      test('supports activity UUID lookup directly', () async {
        final success = await deepLinkService.handleUrl(
          'tempo://start?activity=act-workout&comment=Chest%20Day',
        );

        expect(success, isTrue);
        final records = await db.getRecords();
        expect(records.first.activityId, equals('act-workout'));
        expect(records.first.comment, equals('Chest Day'));
      });

      test(
        'supports timetracker:// scheme for backwards compatibility',
        () async {
          final success = await deepLinkService.handleUrl(
            'timetracker://start?activity=Coding',
          );

          expect(success, isTrue);
          final records = await db.getRecords();
          expect(records.first.activityId, equals('act-coding'));
        },
      );

      test('closes the previous Lap when a second start arrives', () async {
        await deepLinkService.handleUrl(
          'tempo://start?activity=Coding&comment=Initial',
        );

        mockTime += 60000; // 1 minute later

        final switched = await deepLinkService.handleUrl(
          'tempo://start?activity=Workout&comment=Gym',
        );

        expect(switched, isTrue);
        expect(dayRecorder.lap!.startedAtEpochMs, equals(1000060000));

        final records = await db.getRecords();
        expect(records.length, equals(2));
        final coding = records.firstWhere((r) => r.activityId == 'act-coding');
        expect(coding.comment, equals('Initial'));
        expect(coding.durationMs, equals(0));
        final workout = records.firstWhere(
          (r) => r.activityId == 'act-workout',
        );
        expect(workout.comment, equals('Gym'));
        expect(workout.durationMs, equals(60000));
      });

      test(
        'returns false when activity parameter is missing or empty',
        () async {
          expect(await deepLinkService.handleUrl('tempo://start'), isFalse);
          expect(
            await deepLinkService.handleUrl('tempo://start?activity='),
            isFalse,
          );
          expect(
            await deepLinkService.handleUrl('tempo://start?activity=%20'),
            isFalse,
          );
          expect(await db.getRecords(), isEmpty);
        },
      );
    });

    group('tempo://split', () {
      test('splits the open Lap into an Untracked Record', () async {
        await deepLinkService.handleUrl('tempo://start?activity=Coding');
        mockTime += 120000;

        final success = await deepLinkService.handleUrl('tempo://split');

        expect(success, isTrue);

        final records = await db.getRecords();
        expect(records.length, equals(2));
        final split = records.firstWhere(
          (r) => r.startedAtEpochMs == 1000000000,
        );
        expect(split.activityId, isNull);
        expect(split.durationMs, equals(120000));
        expect(dayRecorder.lap!.startedAtEpochMs, equals(1000120000));
      });

      test('splits with no previous Record without error', () async {
        final success = await deepLinkService.handleUrl('tempo://split');
        expect(success, isTrue);
        final records = await db.getRecords();
        expect(records.length, equals(1));
        expect(records.single.activityId, isNull);
        expect(dayRecorder.lap!.startedAtEpochMs, equals(1000000000));
      });
    });

    group('Edge cases and URI variations', () {
      test('rejects unsupported URL schemes', () async {
        expect(
          await deepLinkService.handleUrl('http://start?activity=Coding'),
          isFalse,
        );
        expect(await deepLinkService.handleUrl('https://split'), isFalse);
        expect(
          await deepLinkService.handleUrl('file:///path/to/tempo'),
          isFalse,
        );
      });

      test('rejects empty or malformed strings gracefully', () async {
        expect(await deepLinkService.handleUrl(''), isFalse);
        expect(await deepLinkService.handleUrl('   '), isFalse);
        expect(await deepLinkService.handleUrl(':::malformed:::'), isFalse);
      });

      test(
        'handles path-based action syntax tempo:///start?activity=Coding',
        () async {
          final success = await deepLinkService.handleUrl(
            'tempo:///start?activity=Coding',
          );
          expect(success, isTrue);
          expect((await db.getRecords()).length, equals(1));
        },
      );

      test('decodes Unicode and emoji in parameters', () async {
        await db.insertActivity(
          const Activity(
            id: 'act-research',
            name: 'Research 🚀',
            colorHex: '#4CAF50',
            createdAtEpochMs: 1000000000,
            updatedAtEpochMs: 1000000000,
          ),
        );

        final success = await deepLinkService.handleUrl(
          'tempo://start?activity=Research%20%F0%9F%9A%80&comment=%E2%9C%A8%20Testing',
        );

        expect(success, isTrue);
        final records = await db.getRecords();
        final act = await db.getActivityById(records.first.activityId!);
        expect(act?.name, equals('Research 🚀'));
        expect(records.first.comment, equals('✨ Testing'));
      });
    });
  });
}
