import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../core/state/activity_suggestions.dart';
import '../../core/state/auto_advance.dart';
import '../../core/state/day_recorder.dart';
import '../../core/state/note_suggestions.dart';
import '../../core/state/people_index.dart';
import '../../core/state/record_commands.dart';
import '../../data/database/tempo_database.dart';
import '../../data/models/models.dart';
import '../core/time/timezone_id.dart';
import 'activity_icon.dart';
import 'helpers/ui_helpers.dart';
import 'history/activity_picker_sheet.dart';
import 'history/history_widgets.dart';
import 'history/zone_picker_sheet.dart';
import 'note_sheet.dart';
import 'theme/tempo_theme.dart';

/// History: each Day as a header card with its 00–24 strip, then a timeline
/// of its Records in lived-zone times. Tapping a Record opens the edit sheet;
/// tapping an Untracked Record labels it.
class HistoryView extends StatefulWidget {
  final TempoDatabase database;

  /// The phone's always-running Lap.
  final DayRecorder? dayRecorder;

  /// Every mutation goes through this seam. Defaults to [PhoneRecordCommands].
  final RecordCommands? commands;

  const HistoryView({
    super.key,
    required this.database,
    this.dayRecorder,
    this.commands,
  });

  @override
  State<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<HistoryView> {
  late final RecordCommands _commands = widget.commands ?? _phoneCommands();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _dayKeys = {};
  List<String> _renderedDateKeys = [];
  String _searchQuery = '';

  bool _isLoading = true;
  List<Record> _records = [];
  Map<String, Activity> _activitiesMap = {};
  Map<String, Tag> _tagsMap = {};
  List<Category> _categories = const [];

  RecordCommands _phoneCommands() {
    final recorder = widget.dayRecorder;
    if (recorder == null) {
      throw StateError('HistoryView needs commands or a DayRecorder.');
    }
    return PhoneRecordCommands(dayRecorder: recorder);
  }

  Lap? get _lap => widget.dayRecorder?.lap;

  int get _elapsedMs =>
      _lap?.elapsedMs(DateTime.now().toUtc().millisecondsSinceEpoch) ?? 0;

  @override
  void initState() {
    super.initState();
    _loadData();
    widget.dayRecorder?.lapListenable.addListener(_onLapChanged);
    widget.dayRecorder?.recordsRevision.addListener(_onRecordsChanged);
  }

  @override
  void dispose() {
    widget.dayRecorder?.lapListenable.removeListener(_onLapChanged);
    widget.dayRecorder?.recordsRevision.removeListener(_onRecordsChanged);
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// A new Lap means a Record was closed somewhere else; show it, keeping the
  /// rows already on screen until the new ones land.
  void _onLapChanged() {
    if (mounted) _loadData(showSpinner: false);
  }

  /// A Record was written or edited without the Lap moving — a note from the
  /// snackbar, a relabel, a watch intent. The rows are stale even though the
  /// Lap is not, and the ones already on screen stay while the new ones load.
  void _onRecordsChanged() {
    if (mounted) _loadData(showSpinner: false);
  }

  /// Bumped by each load; a load that finishes after a newer one began read
  /// older rows and is dropped.
  int _loadGeneration = 0;

  Future<void> _loadData({bool showSpinner = true}) async {
    final generation = ++_loadGeneration;
    if (showSpinner && !_isLoading && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final records = await widget.database.getRecords(
        orderBy: 'started_at_epoch_ms DESC',
        limit: 1000,
      );
      final activities = await widget.database.getAllActivities(
        includeArchived: true,
      );
      final tags = await widget.database.getAllTags();
      final categories = await widget.database.getCategories();

      if (mounted && generation == _loadGeneration) {
        setState(() {
          _records = records;
          _activitiesMap = {for (final a in activities) a.id: a};
          _tagsMap = {for (final t in tags) t.id: t};
          _categories = categories;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _isLoading = false);
      }
    }
  }

  static String _dayKey(String timezoneId, int epochMs) =>
      DateFormat('yyyy-MM-dd').format(wallClockAt(timezoneId, epochMs));

  /// Groups records by the local date in the zone each record started in.
  Map<String, List<Record>> _groupRecordsByDate([List<Record>? source]) {
    final Map<String, List<Record>> grouped = {};
    for (final r in source ?? _records) {
      (grouped[_dayKey(r.timezoneId, r.startedAtEpochMs)] ??= []).add(r);
    }
    return grouped;
  }

  bool _matchesSearch(Record record, String query) {
    final activity = record.isUntracked
        ? null
        : _activitiesMap[record.activityId];
    final tags = [for (final id in record.tagIds) ?_tagsMap[id]?.name];
    final haystack = [
      record.isUntracked ? 'untracked' : (activity?.name ?? ''),
      record.comment,
      ...tags,
    ].join(' ').toLowerCase();
    return query
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .every(haystack.contains);
  }

  /// Activities offered for labeling: pinned first, then by name.
  List<Activity> _chooserActivities() {
    return _activitiesMap.values
        .where((activity) => !activity.isArchived)
        .toList()
      ..sort((a, b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
        return a.name.compareTo(b.name);
      });
  }

  Future<void> _openLabelUntrackedDialog(Record record) async {
    final activity = await _pickActivity(record, offerCorrections: true);
    if (activity == null) return;
    await _applyEdit(() => _commands.relabel(record.id, activity.id));
  }

  /// The Activity chooser. Returns null when the sheet is dismissed.
  /// [offerCorrections] adds a way into the full edit sheet, so an Untracked
  /// Record can still be split or resized.
  Future<Activity?> _pickActivity(
    Record record, {
    bool offerCorrections = false,
  }) async {
    final activities = _chooserActivities();
    final timeRange = UiHelpers.formatZonedTimeRange(record);

    return showModalBottomSheet<Activity>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'What was it?',
                      style: TempoText.title.copyWith(
                        color: TempoColors.ink,
                        fontSize: 22,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Untracked · $timeRange',
                      style: TempoText.label.copyWith(
                        color: TempoColors.inkMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  children: [
                    for (final activity in activities)
                      ListTile(
                        minTileHeight: 52,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(TempoRadii.row),
                        ),
                        leading: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: UiHelpers.parseHexColor(activity.colorHex),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                        title: Text(
                          activity.name,
                          style: TempoText.body.copyWith(
                            color: TempoColors.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onTap: () => Navigator.of(ctx).pop(activity),
                      ),
                  ],
                ),
              ),
              if (offerCorrections)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: TempoColors.ink,
                      minimumSize: const Size(0, 48),
                      textStyle: TempoText.label,
                    ),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _openEditRecordDialog(record);
                    },
                    child: const Text('Split or adjust this time'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// Runs a correction, then reloads. Refusals are shown in plain language.
  Future<bool> _applyEdit(Future<Object?> Function() action) async {
    try {
      await action();
      // Keep the timeline on screen while the edited rows reload; swapping in
      // a spinner drops the ListView and resets the scroll position to the top.
      if (mounted) await _loadData(showSpinner: false);
      return true;
    } on RecordEditRefused catch (error) {
      _showEditMessage(error.message);
      return false;
    } on ArgumentError catch (error) {
      _showEditMessage(
        error.message?.toString() ?? 'That edit is not possible.',
      );
      return false;
    }
  }

  void _showEditMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// "Add inside": puts another Activity in the middle of [record], splitting
  /// it around the chosen window. Applies at once on confirm.
  Future<void> _openAddInsideSheet(Record record) async {
    const stepMs = 5 * 60 * 1000;
    final hostStart = record.startedAtEpochMs;
    final hostEnd = record.endedAtEpochMs;
    final zone = record.timezoneId;
    final hostName = _recordName(record);
    final hostColor = record.isUntracked
        ? TempoColors.track
        : UiHelpers.parseHexColor(_activitiesMap[record.activityId]?.colorHex);
    final choices = _chooserActivities()
        .where((a) => a.id != record.activityId)
        .toList();

    // Middle third of the host, on 5-minute marks, strictly inside it.
    int round5(int ms) => (ms / stepMs).round() * stepMs;
    final third = (hostEnd - hostStart) ~/ 3;
    var fromMs = round5(hostStart + third);
    var toMs = round5(hostEnd - third);
    if (fromMs <= hostStart || toMs >= hostEnd || fromMs >= toMs) {
      fromMs = hostStart + third;
      toMs = hostEnd - third;
    }
    Activity? chosen;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            String clock(int ms) =>
                DateFormat('HH:mm').format(wallClockAt(zone, ms));

            Future<void> pickTime(bool isFrom) async {
              final current = isFrom ? fromMs : toMs;
              final wall = wallClockAt(zone, current);
              final time = await showTimePicker(
                context: ctx,
                initialTime: TimeOfDay.fromDateTime(wall),
              );
              if (time == null) return;
              final ms = epochMsFromWallClock(
                DateTime.utc(
                  wall.year,
                  wall.month,
                  wall.day,
                  time.hour,
                  time.minute,
                ),
                zone,
                referenceEpochMs: current,
              );
              final ok = isFrom
                  ? ms >= hostStart && ms < toMs
                  : ms > fromMs && ms <= hostEnd;
              if (!ok) {
                _showEditMessage('Pick a time inside $hostName.');
                return;
              }
              setModalState(() => isFrom ? fromMs = ms : toMs = ms);
            }

            Widget segment(int ms, Color color) {
              final fg =
                  ThemeData.estimateBrightnessForColor(color) == Brightness.dark
                  ? Colors.white
                  : TempoColors.ink;
              return Expanded(
                flex: math.max(1, ms ~/ 1000),
                child: Container(
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(TempoRadii.row),
                  ),
                  child: Text(
                    UiHelpers.formatDurationHuman(ms),
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: TempoText.label.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              );
            }

            final before = fromMs - hostStart;
            final after = hostEnd - toMs;
            final innerColor = chosen == null
                ? TempoColors.track
                : UiHelpers.parseHexColor(chosen!.colorHex);
            final zoneFrom = zoneAbbreviationAt(zone, fromMs);
            final zoneTo = zoneAbbreviationAt(zone, toMs);

            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'What was inside?',
                      style: TempoText.title.copyWith(
                        color: TempoColors.ink,
                        fontSize: 22,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Inside $hostName · '
                      '${UiHelpers.formatZonedTimeRange(record)}',
                      style: TempoText.label.copyWith(
                        color: TempoColors.inkMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        if (before > 0) ...[
                          segment(before, hostColor),
                          const SizedBox(width: 2),
                        ],
                        segment(toMs - fromMs, innerColor),
                        if (after > 0) ...[
                          const SizedBox(width: 2),
                          segment(after, hostColor),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                    const SheetOverline('Activity'),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final activity in choices)
                          SheetChip(
                            label: activity.name,
                            swatch: UiHelpers.parseHexColor(activity.colorHex),
                            selected: activity.id == chosen?.id,
                            onTap: () => setModalState(() => chosen = activity),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    EdgeTimesCard(
                      sideBySide: true,
                      children: [
                        EdgeStepper(
                          half: true,
                          edgeName: 'From',
                          zone: zoneFrom,
                          time: clock(fromMs),
                          onEarlier: fromMs - stepMs >= hostStart
                              ? () => setModalState(() => fromMs -= stepMs)
                              : null,
                          onLater: fromMs + stepMs < toMs
                              ? () => setModalState(() => fromMs += stepMs)
                              : null,
                          onPickTime: () => pickTime(true),
                        ),
                        EdgeStepper(
                          half: true,
                          edgeName: 'To',
                          zone: zoneTo,
                          time: clock(toMs),
                          onEarlier: toMs - stepMs > fromMs
                              ? () => setModalState(() => toMs -= stepMs)
                              : null,
                          onLater: toMs + stepMs <= hostEnd
                              ? () => setModalState(() => toMs += stepMs)
                              : null,
                          onPickTime: () => pickTime(false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      record.isUntracked
                          ? 'The time on either side stays Untracked.'
                          : 'Both $hostName pieces keep their note and tags.',
                      style: TempoText.label.copyWith(
                        color: TempoColors.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: SheetOutlineButton(
                            label: 'Cancel',
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            onPressed: chosen == null
                                ? null
                                : () {
                                    final activityId = chosen!.id;
                                    final from = fromMs;
                                    final to = toMs;
                                    Navigator.of(ctx).pop();
                                    _applyEdit(
                                      () => _commands.insertInside(
                                        record.id,
                                        activityId: activityId,
                                        startEpochMs: from,
                                        endEpochMs: to,
                                      ),
                                    );
                                  },
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              backgroundColor: TempoColors.ink,
                              foregroundColor: Colors.white,
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(
                                fontFamily: tempoFontFamily,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            child: Text(
                              chosen == null ? 'Add' : 'Add ${chosen!.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _recordName(Record record) =>
      _activitiesMap[record.activityId]?.name ?? 'Untracked';

  /// Asks for a tag name and returns that tag, creating it unless one in
  /// [existing] already has the name (any case).
  Future<Tag?> _createTag(BuildContext context, List<Tag> existing) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NewTagDialog(),
    );
    if (name == null) return null;
    for (final tag in existing) {
      if (tag.name.toLowerCase() == name.toLowerCase()) return tag;
    }
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final tag = Tag(
      id: const Uuid().v4(),
      name: name,
      createdAtEpochMs: now,
      updatedAtEpochMs: now,
    );
    await widget.database.insertTag(tag);
    // insertTag may adopt the Contact flag for a tag named "Contact".
    final saved = await widget.database.getTagById(tag.id) ?? tag;
    if (mounted) setState(() => _tagsMap[saved.id] = saved);
    return saved;
  }

  /// The edit sheet. Start, end, Activity, note and tags are staged and
  /// applied on Save; Split, Add inside and Untrack apply at once.
  Future<void> _openEditRecordDialog(Record record) async {
    final commentController = TextEditingController(text: record.comment);
    final startClock = wallClockAt(record.timezoneId, record.startedAtEpochMs);
    final stepMs = const Duration(minutes: 5).inMilliseconds;

    var pendingStartMs = record.startedAtEpochMs;
    var pendingEndMs = record.endedAtEpochMs;
    var pendingStartZone = record.timezoneId;
    var pendingEndZone = record.endTimezoneId;
    var pendingActivityId = record.activityId;
    List<String> selectedTagIds = List.from(record.tagIds);

    final allTags = _tagsMap.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final contactId = contactTagId(allTags);
    final savedReading = splitComment(record.comment).reading;
    final people = rankPeople(
      _records,
      nowEpochMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      activityId: record.activityId,
    );
    final activities = _chooserActivities();
    final current = _activitiesMap[record.activityId];
    if (current != null && current.isArchived) activities.insert(0, current);
    // A few Activities usually started around this Record's time of day, so
    // the common relabel is one tap; the rest wait behind the picker.
    final aroundIds = activitiesAroundTime(
      _records.where((r) => r.id != record.id),
      atEpochMs: record.startedAtEpochMs,
      timezoneId: record.timezoneId,
      nowEpochMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      allowed: {for (final a in activities) a.id},
    );
    final around = [for (final id in aroundIds) _activitiesMap[id]!];
    final aroundLabel = 'Around ${DateFormat('HH:mm').format(startClock)}';

    /// Asks for a wall-clock time in [zone] on the date of [currentMs] and
    /// returns its instant, or null when dismissed. A time that falls on the
    /// wrong side of the other edge is read as the neighbouring Day, so
    /// "22:00 → 02:00" works without a date field.
    Future<int?> pickInstant(
      BuildContext context,
      String zone,
      int currentMs, {
      required bool isEndEdge,
    }) async {
      final clock = wallClockAt(zone, currentMs);
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(clock),
      );
      if (time == null) return null;
      var wall = DateTime.utc(
        clock.year,
        clock.month,
        clock.day,
        time.hour,
        time.minute,
      );
      var instant = epochMsFromWallClock(
        wall,
        zone,
        referenceEpochMs: currentMs,
      );
      if (isEndEdge && instant <= pendingStartMs) {
        wall = wall.add(const Duration(days: 1));
      } else if (!isEndEdge && instant >= pendingEndMs) {
        wall = wall.subtract(const Duration(days: 1));
      } else {
        return instant;
      }
      instant = epochMsFromWallClock(wall, zone, referenceEpochMs: currentMs);
      return instant;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        // Every correction closes the sheet first, then applies and reports.
        Future<void> closeThenApply(Future<Object?> Function() action) async {
          if (ctx.mounted) Navigator.of(ctx).pop();
          await _applyEdit(action);
        }

        Future<void> save() async {
          final comment = commentController.text.trim();
          final tagIds = List<String>.of(selectedTagIds);
          final activityId = pendingActivityId;
          final startMs = pendingStartMs;
          final endMs = pendingEndMs;
          final startZone = pendingStartZone;
          final endZone = pendingEndZone;
          if (ctx.mounted) Navigator.of(ctx).pop();

          // Note and tags go through the commands seam so the CSV export
          // follows the same write.
          if (!await _applyEdit(
            () =>
                _commands.annotate(record.id, comment: comment, tagIds: tagIds),
          )) {
            return;
          }
          if (activityId != null && activityId != record.activityId) {
            final ok = await _applyEdit(
              () => _commands.relabel(record.id, activityId),
            );
            if (!ok) return;
          }
          // Both edges move together. Only this Record changes; time it gives
          // up becomes Untracked and time it takes must already be Untracked.
          // A changed zone rides along: it relabels the clock, not the time.
          final startChanged = startMs != record.startedAtEpochMs;
          final endChanged = endMs != record.endedAtEpochMs;
          final startZoneChanged = startZone != record.timezoneId;
          final endZoneChanged = endZone != record.endTimezoneId;
          if (startChanged ||
              endChanged ||
              startZoneChanged ||
              endZoneChanged) {
            await _applyEdit(
              () => _commands.adjustEdges(
                record.id,
                startEpochMs: startChanged ? startMs : null,
                endEpochMs: endChanged ? endMs : null,
                startTimezoneId: startZoneChanged ? startZone : null,
                endTimezoneId: endZoneChanged ? endZone : null,
              ),
            );
          }
        }

        Future<void> split(BuildContext context) async {
          final time = await showTimePicker(
            context: context,
            initialTime: TimeOfDay.fromDateTime(
              startClock.add(Duration(milliseconds: record.elapsedMs ~/ 2)),
            ),
          );
          if (time == null) return;
          final instant = epochMsFromWallClock(
            DateTime.utc(
              startClock.year,
              startClock.month,
              startClock.day,
              time.hour,
              time.minute,
            ),
            record.timezoneId,
            referenceEpochMs: record.startedAtEpochMs,
          );
          await closeThenApply(() => _commands.splitRecord(record.id, instant));
        }

        Future<void> untrack(BuildContext context) async {
          // The latest Record folds into the open Lap instead.
          final joinsLap = widget.dayRecorder?.foldsIntoLap(record) ?? false;
          final activity = _activitiesMap[record.activityId];
          final endClock = wallClockAt(
            record.endTimezoneId,
            record.endedAtEpochMs,
          );
          final confirm = await showDialog<bool>(
            context: context,
            builder: (dCtx) => AlertDialog(
              title: const Text('Make this time Untracked?'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Which Record this is, by its Activity and times.
                  if (activity != null) ...[
                    Row(
                      children: [
                        ActivityIcon(activity, size: 28),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            activity.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TempoText.body.copyWith(
                              fontWeight: FontWeight.w700,
                              color: TempoColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${DateFormat('HH:mm').format(startClock)}–'
                          '${DateFormat('HH:mm').format(endClock)}',
                          style: TempoText.label.copyWith(
                            color: TempoColors.inkMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  Text(
                    joinsLap
                        ? 'This is your latest Record, so it joins the open '
                              'Lap. The Lap will read Untracked since '
                              '${DateFormat('HH:mm').format(startClock)}.'
                        : 'The time stays in your day, but it will need a '
                              'label again.',
                  ),
                ],
              ),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: TempoColors.ink),
                  onPressed: () => Navigator.of(dCtx).pop(false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: TempoColors.ink,
                    textStyle: TempoText.label.copyWith(fontSize: 14),
                  ),
                  onPressed: () => Navigator.of(dCtx).pop(true),
                  child: const Text('Make Untracked'),
                ),
              ],
            ),
          );

          if (confirm == true) {
            await closeThenApply(() => _commands.clear(record.id));
          }
        }

        return StatefulBuilder(
          builder: (context, setModalState) {
            final pendingActivity = _activitiesMap[pendingActivityId];
            final isUntracked = pendingActivityId == null;
            final name = pendingActivity?.name ?? 'Untracked';
            final dateLabel = DateFormat('EEE d MMM')
                .format(wallClockAt(pendingStartZone, pendingStartMs));
            final pendingDurationMs = math.max(
              0,
              pendingEndMs - pendingStartMs,
            );
            final durationStr = UiHelpers.formatDurationHuman(
              pendingDurationMs,
            );
            final durationDeltaMs = pendingDurationMs - record.elapsedMs;
            final startTime = DateFormat('HH:mm')
                .format(wallClockAt(pendingStartZone, pendingStartMs));
            final endTime = DateFormat('HH:mm')
                .format(wallClockAt(pendingEndZone, pendingEndMs));
            final startZoneLabel = zoneAbbreviationAt(
              pendingStartZone,
              pendingStartMs,
            );
            final endZoneLabel = zoneAbbreviationAt(
              pendingEndZone,
              pendingEndMs,
            );
            final startWall = wallClockAt(pendingStartZone, pendingStartMs);
            final endWall = wallClockAt(pendingEndZone, pendingEndMs);
            final spansDays =
                startWall.year != endWall.year ||
                startWall.month != endWall.month ||
                startWall.day != endWall.day;
            final startDayLabel = spansDays
                ? DateFormat('EEE d MMM').format(startWall)
                : null;
            final endDayLabel = spansDays
                ? DateFormat('EEE d MMM').format(endWall)
                : null;
            final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;

            // Zones offered first: this device's, then the ones in History,
            // newest first, so a trip's zone is one tap away.
            final recentZones = <String>{
              for (final r in _records) ...[r.timezoneId, r.endTimezoneId],
            };
            Future<String?> pickZone(String edge, String zone, int atMs) {
              return showZonePicker(
                context,
                edgeName: edge,
                atEpochMs: atMs,
                currentZone: zone,
                deviceZone: localTimezoneId(),
                recent: recentZones,
              );
            }

            // The staged Activity, the Record's own when it differs, then the
            // suggestions: at most four chips before "All".
            final rowActivities = <Activity>[
              ?pendingActivity,
              if (current != null && current.id != pendingActivityId) current,
              ...around.where(
                (a) => a.id != pendingActivityId && a.id != current?.id,
              ),
            ].take(4).toList();

            Future<void> pickActivity() async {
              final picked = await showActivityPicker(
                context,
                activities: activities,
                categories: _categories,
                suggestions: around,
                currentId: pendingActivityId,
                subtitle: '$startTime–$endTime · now $name',
                aroundLabel: aroundLabel,
              );
              if (picked == null) return;
              setModalState(() => pendingActivityId = picked.id);
            }

            SheetChip tagChip(Tag tag, StateSetter refresh) => SheetChip(
              label: tag.name,
              height: 32,
              selected: selectedTagIds.contains(tag.id),
              onTap: () => refresh(() {
                if (selectedTagIds.contains(tag.id)) {
                  selectedTagIds.remove(tag.id);
                } else {
                  selectedTagIds.add(tag.id);
                }
              }),
            );

            // Tags live in the same store as the Records, so the picker uses
            // the existing set.
            SheetChip newTagChip(BuildContext context, StateSetter refresh) =>
                SheetChip(
                  label: '+ New tag',
                  height: 32,
                  selected: false,
                  onTap: () async {
                    final tag = await _createTag(context, allTags);
                    if (tag == null) return;
                    refresh(() {
                      if (!allTags.any((t) => t.id == tag.id)) {
                        allTags.add(tag);
                      }
                      if (!selectedTagIds.contains(tag.id)) {
                        selectedTagIds.add(tag.id);
                      }
                    });
                  },
                );

            // Every Tag, for the ones past the sheet's two rows. Choices are
            // staged with the rest and applied on Save.
            Future<void> pickTags() async {
              await showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (pickerContext) => StatefulBuilder(
                  builder: (pickerContext, setPickerState) => SafeArea(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Tags',
                            style: TempoText.title.copyWith(
                              color: TempoColors.ink,
                              fontSize: 22,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            children: [
                              for (final tag in allTags)
                                tagChip(tag, setPickerState),
                              if (widget.dayRecorder != null)
                                newTagChip(pickerContext, setPickerState),
                            ],
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: () => Navigator.of(pickerContext).pop(),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(56),
                              backgroundColor: TempoColors.ink,
                              foregroundColor: Colors.white,
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(
                                fontFamily: tempoFontFamily,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
              setModalState(() {});
            }

            final startStepper = EdgeStepper(
              half: true,
              edgeName: 'Start',
              zone: startZoneLabel,
              day: startDayLabel,
              time: startTime,
              onPickZone: () async {
                final zone = await pickZone(
                  'Start',
                  pendingStartZone,
                  pendingStartMs,
                );
                if (zone == null) return;
                setModalState(() => pendingStartZone = zone);
              },
              onEarlier: () => setModalState(() => pendingStartMs -= stepMs),
              onLater: pendingStartMs + stepMs < pendingEndMs
                  ? () => setModalState(() => pendingStartMs += stepMs)
                  : null,
              onPickTime: () async {
                final ms = await pickInstant(
                  context,
                  pendingStartZone,
                  pendingStartMs,
                  isEndEdge: false,
                );
                if (ms == null) return;
                setModalState(() => pendingStartMs = ms);
              },
            );
            final endStepper = EdgeStepper(
              half: true,
              edgeName: 'End',
              zone: endZoneLabel,
              day: endDayLabel,
              time: endTime,
              onPickZone: () async {
                final zone = await pickZone(
                  'End',
                  pendingEndZone,
                  pendingEndMs,
                );
                if (zone == null) return;
                setModalState(() => pendingEndZone = zone);
              },
              onEarlier: pendingEndMs - stepMs > pendingStartMs
                  ? () => setModalState(() => pendingEndMs -= stepMs)
                  : null,
              onLater: pendingEndMs + stepMs <= nowMs
                  ? () => setModalState(() => pendingEndMs += stepMs)
                  : null,
              onPickTime: () async {
                final ms = await pickInstant(
                  context,
                  pendingEndZone,
                  pendingEndMs,
                  isEndEdge: true,
                );
                if (ms == null) return;
                setModalState(() => pendingEndMs = ms);
              },
            );

            // The Day, then the live length, so moving an edge needs no
            // arithmetic.
            final dateLine = Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  dateLabel,
                  style: TempoText.label.copyWith(
                    color: TempoColors.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                DurationReadout(
                  duration: durationStr,
                  deltaMs: durationDeltaMs,
                ),
              ],
            );

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header, with Change opening the Activity picker.
                      Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              container: true,
                              liveRegion: true,
                              label: '$name, $dateLabel, $durationStr',
                              excludeSemantics: true,
                              child: Row(
                                children: [
                                  if (isUntracked)
                                    Container(
                                      width: 40,
                                      height: 40,
                                      clipBehavior: Clip.antiAlias,
                                      decoration: BoxDecoration(
                                        color: TempoColors.track,
                                        borderRadius: BorderRadius.circular(13),
                                        border: Border.all(
                                          color: TempoColors.ink,
                                          width: 2,
                                        ),
                                      ),
                                      child: const CustomPaint(
                                        painter: HatchPainter(
                                          color: historyHatch,
                                          spacing: 6,
                                        ),
                                      ),
                                    )
                                  else
                                    ActivityIcon(
                                      pendingActivity!,
                                      size: 40,
                                      bordered: true,
                                    ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontFamily: tempoFontFamily,
                                            fontSize: 24,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -0.9,
                                            height: 1.05,
                                            color: TempoColors.ink,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        dateLine,
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SheetOutlineButton(
                            label: 'Change',
                            onPressed: pickActivity,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Edge steppers, Start beside End: each moves one edge
                      // of this Record. Time it gives up becomes Untracked;
                      // it only grows into time that is already Untracked.
                      EdgeTimesCard(
                        sideBySide: true,
                        children: [startStepper, endStepper],
                      ),
                      const SizedBox(height: 12),

                      // Note and tags
                      const SheetOverline('Note'),
                      const SizedBox(height: 2),
                      PeopleChips(
                        comment: commentController,
                        suggestions: people,
                        maxRows: 2,
                        // AutoAdvance from the Records before this one,
                        // unless the Record already has a reading.
                        suggestReading: savedReading.isNotEmpty
                            ? null
                            : (first) => pendingActivityId == null
                                  ? null
                                  : suggestedReading(
                                      _records,
                                      activityId: pendingActivityId!,
                                      firstPerson: first,
                                      beforeEpochMs: record.startedAtEpochMs,
                                    ),
                        onPeopleChanged: (names) => setModalState(
                          () => selectedTagIds = tagIdsWithContact(
                            selectedTagIds,
                            contactId,
                            hasPeople: names.isNotEmpty,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        controller: commentController,
                        cursorColor: TempoColors.ink,
                        style: TempoText.body.copyWith(color: TempoColors.ink),
                        decoration: InputDecoration(
                          hintText: 'Add a note',
                          hintStyle: TempoText.body.copyWith(
                            color: TempoColors.inkFaint,
                          ),
                          filled: true,
                          fillColor: TempoColors.paper,
                          contentPadding: const EdgeInsets.all(14),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(TempoRadii.row),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      if (allTags.isNotEmpty || widget.dayRecorder != null) ...[
                        const SizedBox(height: 12),
                        const SheetOverline('Tags'),
                        const SizedBox(height: 2),
                        // Two rows at most; the rest wait behind "+N more".
                        CappedChipWrap(
                          chips: [
                            for (final tag in allTags)
                              tagChip(tag, setModalState),
                          ],
                          trailing: widget.dayRecorder != null
                              ? newTagChip(context, setModalState)
                              : null,
                          more: (hidden) => SheetChip(
                            label: '+$hidden more',
                            height: 32,
                            selected: false,
                            onTap: pickTags,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      // Activity: the current one, a few usually started
                      // around this time, and the full picker behind "All".
                      const SheetOverline('Activity'),
                      const SizedBox(height: 2),
                      // Wraps like Note and Tags, so no name is cut off at
                      // the sheet's edge.
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final activity in rowActivities)
                            SheetChip(
                              label: activity.name,
                              leading: ActivityIcon(activity, size: 20),
                              selected: activity.id == pendingActivityId,
                              onTap: () => setModalState(
                                () => pendingActivityId = activity.id,
                              ),
                            ),
                          SheetChip(
                            label: 'All ${activities.length}',
                            selected: false,
                            onTap: pickActivity,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Split, add inside and untrack apply at once.
                      Row(
                        children: [
                          Expanded(
                            child: SheetOutlineButton(
                              label: 'Split…',
                              onPressed: () => split(context),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: SheetOutlineButton(
                              label: 'Add inside…',
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _openAddInsideSheet(record);
                              },
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: SheetOutlineButton(
                              label: 'Untrack',
                              onPressed: record.isUntracked
                                  ? null
                                  : () => untrack(context),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      FilledButton(
                        onPressed: save,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                          backgroundColor: TempoColors.ink,
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                          textStyle: const TextStyle(
                            fontFamily: tempoFontFamily,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TempoColors.background,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadData,
          color: Colors.white,
          backgroundColor: TempoColors.surface,
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(
                    color: TempoColors.textMuted,
                  ),
                )
              : _records.isEmpty
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
                  children: [
                    _buildScreenTitle(),
                    const SizedBox(height: 48),
                    Center(
                      child: Text(
                        'Nothing recorded yet.',
                        style: TempoText.body.copyWith(
                          color: TempoColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                )
              : _buildGroupedRecordsList(),
        ),
      ),
    );
  }

  Widget _buildScreenTitle() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'History',
              style: TempoText.screenTitle.copyWith(color: Colors.white),
            ),
          ),
          TextButton.icon(
            key: const ValueKey('history-jump-to-date'),
            onPressed: _pickHistoryDate,
            icon: const Icon(Icons.calendar_month_outlined, size: 18),
            label: const Text('Jump to date'),
            style: TextButton.styleFrom(
              foregroundColor: TempoColors.accent,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              textStyle: TempoText.label.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
      child: TextField(
        key: const ValueKey('history-search-field'),
        controller: _searchController,
        onChanged: (value) => setState(() => _searchQuery = value),
        textInputAction: TextInputAction.search,
        style: TempoText.body.copyWith(color: Colors.white),
        cursorColor: TempoColors.accent,
        decoration: InputDecoration(
          hintText: 'Search activity, note, or tag',
          hintStyle: TempoText.body.copyWith(color: TempoColors.textMuted),
          prefixIcon: const Icon(Icons.search, color: TempoColors.textMuted),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : IconButton(
                  key: const ValueKey('history-search-clear'),
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                  icon: const Icon(
                    Icons.close,
                    color: TempoColors.textMuted,
                    size: 20,
                  ),
                ),
          filled: true,
          fillColor: TempoColors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: TempoColors.line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: TempoColors.line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: TempoColors.accent, width: 1),
          ),
        ),
      ),
    );
  }

  Future<void> _pickHistoryDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Jump to date',
    );
    if (!mounted || date == null) return;

    if (_searchQuery.isNotEmpty) {
      _searchController.clear();
      setState(() => _searchQuery = '');
      await WidgetsBinding.instance.endOfFrame;
    }

    final key = DateFormat('yyyy-MM-dd').format(date);
    final index = _renderedDateKeys.indexOf(key);
    if (index < 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'No records on ${DateFormat('MMM d, yyyy').format(date)}',
            ),
          ),
        );
      }
      return;
    }
    await _jumpToDateKey(key, index);
  }

  Future<void> _jumpToDateKey(String key, int targetIndex) async {
    final targetContext = _dayKeys[key]?.currentContext;
    if (targetContext != null) {
      await Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      );
      return;
    }
    if (!_scrollController.hasClients || _renderedDateKeys.isEmpty) return;

    final position = _scrollController.position;
    final fraction = targetIndex / _renderedDateKeys.length;
    final estimate = (position.maxScrollExtent * fraction).clamp(
      0.0,
      position.maxScrollExtent,
    );
    await _scrollController.animateTo(
      estimate,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;

    for (var attempt = 0; attempt < 6; attempt++) {
      final targetCtx = _dayKeys[key]?.currentContext;
      if (targetCtx != null && targetCtx.mounted) {
        await Scrollable.ensureVisible(
          targetCtx,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: 0.08,
        );
        return;
      }

      String? nearestKey;
      int? nearestIndex;
      double? nearestTop;
      var totalHeight = 0.0;
      var heightCount = 0;
      for (final entry in _dayKeys.entries) {
        final index = _renderedDateKeys.indexOf(entry.key);
        final dayContext = entry.value.currentContext;
        if (index < 0 || dayContext == null || !dayContext.mounted) continue;
        final box = dayContext.findRenderObject();
        if (box is! RenderBox || !box.hasSize) continue;
        totalHeight += box.size.height;
        heightCount++;
        final top = box.localToGlobal(Offset.zero).dy;
        if (nearestIndex == null ||
            (index - targetIndex).abs() < (nearestIndex - targetIndex).abs()) {
          nearestKey = entry.key;
          nearestIndex = index;
          nearestTop = top;
        }
      }
      if (nearestIndex == null ||
          nearestTop == null ||
          nearestKey == null ||
          heightCount == 0) {
        return;
      }

      final averageHeight = totalHeight / heightCount;
      final targetTop =
          nearestTop + (targetIndex - nearestIndex) * averageHeight;
      final delta = targetTop - 96;
      final next = (position.pixels + delta).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if ((next - position.pixels).abs() < 1) return;
      await _scrollController.animateTo(
        next,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
      );
      if (!mounted) return;
    }
  }

  Widget _buildGroupedRecordsList() {
    final query = _searchQuery.trim().toLowerCase();
    final visibleRecords = query.isEmpty
        ? _records
        : _records.where((record) => _matchesSearch(record, query)).toList();
    var grouped = _groupRecordsByDate(visibleRecords);
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final todayKey = _dayKey(localTimezoneId(), nowMs);

    final lap = query.isEmpty ? _lap : null;
    String? lapKey;
    if (lap != null) {
      lapKey = _dayKey(
        lap.startTimezoneOr(localTimezoneId()),
        lap.startedAtEpochMs,
      );
      if (!grouped.containsKey(lapKey)) {
        grouped = {lapKey: <Record>[], ...grouped};
      }
    }
    final dateKeys = grouped.keys.toList();
    _renderedDateKeys = dateKeys;
    _dayKeys.removeWhere((key, _) => !dateKeys.contains(key));

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      itemCount: dateKeys.isEmpty ? 2 : dateKeys.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_buildScreenTitle(), _buildSearchBar()],
          );
        }
        if (dateKeys.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(top: 48),
            child: Center(
              child: Text(
                'No records match “${_searchQuery.trim()}”.',
                style: TempoText.body.copyWith(color: TempoColors.textMuted),
              ),
            ),
          );
        }
        final dateKey = dateKeys[index - 1];
        return KeyedSubtree(
          key: _dayKeys.putIfAbsent(dateKey, () => GlobalKey()),
          child: _buildDay(
            // Day sections run newest first; inside a Day the rows run newest
            // first too, with the open Lap above them.
            grouped[dateKey]!.reversed.toList(),
            isToday: dateKey == todayKey,
            lap: dateKey == lapKey ? lap : null,
            nowMs: nowMs,
          ),
        );
      },
    );
  }

  /// One Day: its header card and strip, then the timeline of its Records and,
  /// on the Day the open Lap belongs to, the Lap itself.
  Widget _buildDay(
    List<Record> records, {
    required bool isToday,
    required Lap? lap,
    required int nowMs,
  }) {
    final lapZone = lap?.startTimezoneOr(localTimezoneId());

    // The Day runs from local midnight in the zone it began in to local
    // midnight in the zone it ended in, so travel days are 21–27h long.
    final firstZone = records.isNotEmpty ? records.first.timezoneId : lapZone!;
    final firstMs = records.isNotEmpty
        ? records.first.startedAtEpochMs
        : lap!.startedAtEpochMs;
    final lastZone = lap != null ? lapZone! : records.last.endTimezoneId;
    final lastAnchorMs = lap != null
        ? lap.startedAtEpochMs
        : records.last.endedAtEpochMs - 1;
    final lastEndMs = records.isNotEmpty ? records.last.endedAtEpochMs : 0;

    final firstWall = wallClockAt(firstZone, firstMs);
    final dayStartMs = math.min(
      epochMsFromWallClock(
        DateTime.utc(firstWall.year, firstWall.month, firstWall.day),
        firstZone,
        referenceEpochMs: firstMs,
      ),
      firstMs,
    );
    final dayEndMs = math.max(
      nextLocalMidnightUtcMs(lastZone, lastAnchorMs),
      lastEndMs,
    );
    final dayLengthMs = dayEndMs - dayStartMs;
    final dayLength = UiHelpers.formatDurationHuman(dayLengthMs);

    final title = DateFormat('EEE d MMM').format(firstWall);
    final zoneRoute = firstZone == lastZone
        ? ''
        : ' · ${zoneAbbreviationAt(firstZone, dayStartMs)}'
              ' → ${zoneAbbreviationAt(lastZone, dayEndMs - 1)}';
    final meta = isToday
        ? 'Today · $dayLength$zoneRoute'
        : '$dayLength$zoneRoute';

    final lapSince = lap == null
        ? null
        : DateFormat('HH:mm')
              .format(wallClockAt(lapZone!, lap.startedAtEpochMs));

    final spans = _buildSpans(
      records,
      dayStartMs: dayStartMs,
      dayLengthMs: dayLengthMs,
      lap: lap,
      lapSince: lapSince,
      lapColor: isToday ? TempoColors.ink : Colors.white,
      nowMs: nowMs,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HistoryDayCard(
            title: title,
            meta: meta,
            isLive: isToday,
            spans: spans,
            semanticsLabel:
                '$title${isToday ? ', today' : ''}, a $dayLength day'
                '$zoneRoute, ${records.length} records',
          ),
          const SizedBox(height: 10),
          // The open-Lap block needs the phone's live ticker; without a
          // DayRecorder the Lap is shown in the strip above instead.
          if (lap != null && widget.dayRecorder != null)
            HistoryTimelineRow(
              time: lapSince!,
              block: HistoryOpenLapBlock(
                dayRecorder: widget.dayRecorder!,
                since: lapSince,
              ),
            ),
          for (final record in records.reversed)
            HistoryTimelineRow(
              time: DateFormat(
                'HH:mm',
              ).format(wallClockAt(record.timezoneId, record.startedAtEpochMs)),
              block: _buildRecordBlock(record),
            ),
        ],
      ),
    );
  }

  List<DayStripSpan> _buildSpans(
    List<Record> records, {
    required int dayStartMs,
    required int dayLengthMs,
    required Lap? lap,
    required String? lapSince,
    required Color lapColor,
    required int nowMs,
  }) {
    if (dayLengthMs <= 0) return const [];
    double fraction(int epochMs) =>
        ((epochMs - dayStartMs) / dayLengthMs).clamp(0.0, 1.0);

    final spans = <DayStripSpan>[];
    for (final r in records) {
      final start = fraction(r.startedAtEpochMs);
      final end = math.max(fraction(r.endedAtEpochMs), start);
      final activity = r.isUntracked ? null : _activitiesMap[r.activityId];
      final zoneNote = r.crossesTimezones
          ? ', zone changed ${zoneAbbreviationAt(r.timezoneId, r.startedAtEpochMs)}'
                ' to ${zoneAbbreviationAt(r.endTimezoneId, r.endedAtEpochMs)}'
          : '';
      spans.add(
        DayStripSpan(
          start: start,
          end: end,
          color: r.isUntracked
              ? TempoColors.track
              : UiHelpers.parseHexColor(activity?.colorHex),
          hatched: r.isUntracked,
          semanticsLabel:
              '${_recordName(r)}, ${UiHelpers.formatZonedTimeRange(r)}'
              '$zoneNote, ${UiHelpers.formatDurationHuman(r.elapsedMs)}',
          marksZoneChange: r.crossesTimezones,
        ),
      );
    }

    if (lap != null) {
      final start = fraction(lap.startedAtEpochMs);
      spans.add(
        DayStripSpan(
          start: start,
          end: math.max(fraction(nowMs), start),
          color: lapColor,
          hatched: false,
          semanticsLabel:
              'Untracked since $lapSince, '
              '${UiHelpers.formatDurationHuman(_elapsedMs)}',
        ),
      );
    }
    return spans;
  }

  Widget _buildRecordBlock(Record record) {
    final timeRange = UiHelpers.formatZonedTimeRange(record);
    final durationStr = UiHelpers.formatDurationHuman(record.elapsedMs);
    final zonedRange = record.crossesTimezones ? timeRange : null;
    final noteLabel = record.comment.isEmpty ? '' : ', ${record.comment}';
    // The gutter already shows the start; show the end beside the duration.
    final endLabel = record.crossesTimezones
        ? null
        : 'until ${DateFormat('HH:mm').format(wallClockAt(record.endTimezoneId, record.endedAtEpochMs))}';

    if (record.isUntracked) {
      return HistoryUntrackedBlock(
        duration: durationStr,
        endLabel: endLabel,
        zonedRange: zonedRange,
        note: record.comment,
        semanticsLabel:
            'Untracked, $timeRange, $durationStr$noteLabel. What was it?',
        onTap: () => _openLabelUntrackedDialog(record),
      );
    }

    final activity = _activitiesMap[record.activityId];
    final name = _recordName(record);
    final tags = [for (final id in record.tagIds) ?_tagsMap[id]];
    final tagsLabel = tags.isEmpty
        ? ''
        : ', tags ${tags.map((t) => t.name).join(', ')}';
    return HistoryRecordBlock(
      name: name,
      color: UiHelpers.parseHexColor(activity?.colorHex),
      icon: ActivityIcon.has(activity)
          ? ActivityIcon.glyph(activity!, size: 16)
          : null,
      duration: durationStr,
      endLabel: endLabel,
      zonedRange: zonedRange,
      note: record.comment,
      tags: tags,
      semanticsLabel:
          '$name, $timeRange, $durationStr$noteLabel$tagsLabel. Edit',
      onTap: () => _openEditRecordDialog(record),
    );
  }
}

/// Asks for a new tag's name.
class _NewTagDialog extends StatefulWidget {
  const _NewTagDialog();

  @override
  State<_NewTagDialog> createState() => _NewTagDialogState();
}

class _NewTagDialogState extends State<_NewTagDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New tag'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        onSubmitted: (_) => _submit(),
        cursorColor: TempoColors.ink,
        style: TempoText.body.copyWith(color: TempoColors.ink),
        decoration: InputDecoration(
          hintText: 'e.g. Travel',
          hintStyle: TempoText.body.copyWith(color: TempoColors.inkFaint),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: TempoColors.ink),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: TempoColors.ink),
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}
