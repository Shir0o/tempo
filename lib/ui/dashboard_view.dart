import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../core/speech/speech_input.dart';
import '../../core/state/activity_filter_controller.dart';
import '../../core/state/auto_advance.dart';
import '../../core/state/day_recorder.dart';
import '../../core/state/note_suggestions.dart';
import '../../core/state/people_index.dart';
import '../../core/state/person_edits.dart';
import '../../core/state/record_commands.dart';
import '../../core/state/suggestion_engine.dart';
import '../../core/state/suggestion_feedback.dart';
import '../../core/state/suggestion_impressions.dart';
import '../../core/state/suggestion_loader.dart';
import '../../core/state/today_order.dart';
import '../../core/time/timezone_id.dart';
import '../../data/database/tempo_database.dart';
import '../../data/models/models.dart';
import 'activity_filter_sheet.dart';
import 'activity_icon.dart';
import 'activity_manager_view.dart';
import 'helpers/activity_order.dart';
import 'helpers/suggestion_reason_text.dart';
import 'helpers/ui_helpers.dart';
import 'note_sheet.dart';
import 'person_editor.dart';
import 'theme/tempo_theme.dart';

/// Phone home screen, laid out as design D (Color Blocks): a hatched Lap panel
/// over a 00–24 strip of the Day, then a 3-column grid of Activity blocks.
/// Tapping a block labels the open Lap; an undo bar stays for three seconds.
class DashboardView extends StatefulWidget {
  /// The phone's always-running Lap.
  final DayRecorder? dayRecorder;
  final TempoDatabase database;

  /// Every mutation goes through this seam. Defaults to
  /// [PhoneRecordCommands] when a [DayRecorder] is supplied.
  final RecordCommands? commands;

  final VoidCallback? onNavigateToStats;
  final VoidCallback? onOpenHistory;

  /// The Today page's block order. Falls back to [TodayOrder.categories] when
  /// the app does not provide one (tests, previews).
  final ValueListenable<TodayOrder>? todayOrder;

  /// Bumped whenever activities or categories change elsewhere in the app, so
  /// this page can reload its catalog.
  final ValueListenable<int>? catalogRevision;

  /// Android-only filter capability. False in most tests.
  final bool showActivityFilter;

  /// The platform speech seam; null when speech is unavailable.
  final SpeechInput? speechInput;

  const DashboardView({
    super.key,
    this.dayRecorder,
    required this.database,
    this.commands,
    this.onNavigateToStats,
    this.onOpenHistory,
    this.todayOrder,
    this.catalogRevision,
    this.showActivityFilter = false,
    this.speechInput,
  });

  @override
  State<DashboardView> createState() => _DashboardViewState();
}

const Color _ink = TempoColors.ink;
const Color _inkFaint = TempoColors.inkFaint;
const Color _panel = TempoColors.panel;
const Color _track = TempoColors.track;
const Color _accent = TempoColors.accent;
const Color _background = TempoColors.background;
const Color _surface = TempoColors.surface;
const String _fontFamily = tempoFontFamily;

/// Fixed line height for suggestion chip text, so row heights can be
/// computed from the font size instead of the font's own metrics.
const double _chipLineHeight = 1.25;

/// The three-second window an undo bar offers, matching
/// [DayRecorder.defaultUndoGraceWindow].
const Duration _undoWindow = DayRecorder.defaultUndoGraceWindow;

class _UndoState {
  final String message;
  final DateTime deadline;

  /// The Record the label or split just closed.
  final Record record;

  const _UndoState({
    required this.message,
    required this.deadline,
    required this.record,
  });

  int get secondsLeft {
    final ms = deadline.difference(DateTime.now()).inMilliseconds;
    if (ms <= 0) return 0;
    return math.min(_undoWindow.inSeconds, (ms / 1000).ceil());
  }
}

/// The bar asking whether a suggestion the Lap was just labeled from was a
/// good one. No answer before [deadline] is no feedback.
class _FeedbackAsk {
  final Activity activity;

  /// The People of a note suggestion; null for an Activity suggestion.
  final List<String>? people;

  /// The moment the suggestion was for: the start of the Lap it labeled.
  final int? targetEpochMs;

  /// The Record the label made, and the save of what was suggested for it,
  /// which an answer waits for.
  final String recordId;
  final Future<void> logged;
  final DateTime deadline;

  const _FeedbackAsk({
    required this.activity,
    required this.people,
    required this.targetEpochMs,
    required this.recordId,
    required this.logged,
    required this.deadline,
  });

  bool get isOpen => DateTime.now().isBefore(deadline);
}

/// How long the "Good suggestion?" bar stays up.
const Duration _feedbackAskWindow = Duration(seconds: 8);

class _DashboardViewState extends State<DashboardView>
    with WidgetsBindingObserver {
  /// The seam this page writes through: the injected commands, or the phone's
  /// DayRecorder-backed implementation when none was supplied.
  late final RecordCommands _commands = widget.commands ?? _phoneCommands();

  /// The Lap read from the store when no DayRecorder exists (tests and
  /// previews).
  Lap? _storedLap;

  Timer? _liveTicker;
  List<Activity> _activities = [];
  Map<String, Activity> _activitiesById = {};
  List<Category> _categories = [];
  List<Record> _todayRecords = [];
  Map<String, int> _todayActivityDurations = {};

  /// Learned suggestions, pinned Activities left out; those have a row of
  /// their own.
  List<RankedSuggestion> _suggestions = [];

  /// Note history and Tag feedback from the last combo load, used to fill in
  /// a suggestion's usual Tags when it is tapped.
  List<Record> _noteRecords = const [];
  List<TagFeedback> _tagFeedback = const [];

  _FeedbackAsk? _feedbackAsk;

  /// Combo chips (Activity, People and note) ahead of [_suggestions].
  List<RecurringNote> _combos = [];
  String? _contactTagId;
  int _comboLoad = 0;
  int _loggedTodayMs = 0;
  Activity? _lastActivity;

  /// The latest tracked Record, when it ended today: shown under the Lap panel
  /// so it can be edited after the undo bar is gone.
  Record? _lastRecord;
  _UndoState? _undo;
  bool _isLoading = true;

  /// Bumped by each [_loadData]; a load that finishes after a newer one began
  /// read older rows and is dropped.
  int _loadGeneration = 0;

  ActivityFilterController? _filterController;
  bool _filterOpen = false;
  bool _pickingFromFilter = false;
  final FocusNode _filterFocusNode = FocusNode();
  bool _speechAvailable = false;

  int _dayStartMs = 0;
  int _dayEndMs = 0;

  RecordCommands _phoneCommands() {
    final recorder = widget.dayRecorder;
    if (recorder == null) {
      throw StateError('DashboardView needs commands or a DayRecorder.');
    }
    return PhoneRecordCommands(dayRecorder: recorder);
  }

  /// The open Lap: the phone's live notifier, or the last stored row.
  Lap? get _lap => widget.dayRecorder?.lap ?? _storedLap;

  int get _elapsedMs =>
      _lap?.elapsedMs(DateTime.now().toUtc().millisecondsSinceEpoch) ?? 0;

  String get _lapStartZoneId =>
      _lap?.startTimezoneOr(localTimezoneId()) ?? localTimezoneId();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startLiveTicker();
    _loadData();
    widget.dayRecorder?.lapListenable.addListener(_onLapChanged);
    widget.dayRecorder?.recordsRevision.addListener(_onRecordsChanged);
    widget.todayOrder?.addListener(_onOrderChanged);
    widget.catalogRevision?.addListener(_onCatalogChanged);
    widget.speechInput?.isAvailable().then((available) {
      if (mounted && available) setState(() => _speechAvailable = true);
    });
  }

  @override
  void dispose() {
    _liveTicker?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.dayRecorder?.lapListenable.removeListener(_onLapChanged);
    widget.dayRecorder?.recordsRevision.removeListener(_onRecordsChanged);
    widget.todayOrder?.removeListener(_onOrderChanged);
    widget.catalogRevision?.removeListener(_onCatalogChanged);
    _filterFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startLiveTicker();
      setState(() {});
    } else {
      _liveTicker?.cancel();
      _liveTicker = null;
    }
  }

  void _onLapChanged() {
    if (!mounted) return;
    if (_filterOpen && !_pickingFromFilter) {
      Navigator.of(context).maybePop();
    }
    setState(() {});
    // A label from the watch or the notification closes the Lap without going
    // through this view, so the last Activity and the suggestions it leads to
    // must be read again.
    _loadData();
  }

  /// A Record was written without the Lap moving, such as a late watch label
  /// of the span a MidnightSplit closed; the last Activity may have changed.
  void _onRecordsChanged() {
    if (mounted) _loadData();
  }

  /// The Today page's order changed in Settings; re-lay out the same catalog.
  void _onOrderChanged() {
    if (mounted) setState(() {});
  }

  /// Activities or categories changed elsewhere; reload them.
  void _onCatalogChanged() {
    if (mounted) _loadData();
  }

  /// Rebuilds once a second so the elapsed time and the undo countdown move.
  void _startLiveTicker() {
    _liveTicker?.cancel();
    _liveTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        if (_undo != null && _undo!.secondsLeft == 0) _undo = null;
        if (_feedbackAsk?.isOpen == false) _feedbackAsk = null;
      });
    });
  }

  Future<void> _loadData() async {
    final generation = ++_loadGeneration;
    try {
      final now = DateTime.now();
      final dayStart = DateTime(now.year, now.month, now.day);
      final dayEnd = DateTime(now.year, now.month, now.day + 1);
      final dayStartMs = dayStart.millisecondsSinceEpoch;
      final dayEndMs = dayEnd.millisecondsSinceEpoch;

      final activities = await widget.database.getAllActivities(
        includeArchived: false,
      );
      final archived = await widget.database.getAllActivities(
        includeArchived: true,
      );
      final categories = await widget.database.getCategories();

      // Bound the query to the last two days so the strip can also show a
      // record that began yesterday and crossed midnight into today.
      final candidates = await widget.database.getRecords(
        startedAfter: dayStartMs - const Duration(days: 2).inMilliseconds,
        startedBefore: dayEndMs,
        orderBy: 'started_at_epoch_ms ASC',
      );
      final todayRecords = candidates
          .where(
            (r) =>
                r.startedAtEpochMs < dayEndMs && r.endedAtEpochMs > dayStartMs,
          )
          .toList();

      final durations = <String, int>{};
      var loggedMs = 0;
      for (final r in todayRecords) {
        final start = math.max(r.startedAtEpochMs, dayStartMs);
        final end = math.min(r.endedAtEpochMs, dayEndMs);
        final ms = math.max(0, end - start);
        final activityId = r.activityId;
        if (activityId == null) continue;
        loggedMs += ms;
        durations[activityId] = (durations[activityId] ?? 0) + ms;
      }

      final last = await widget.database.getRecords(
        trackedOnly: true,
        limit: 1,
        orderBy: 'ended_at_epoch_ms DESC, rowid DESC',
      );
      final lastActivityId = last.isEmpty ? null : last.first.activityId;
      final activitiesById = {for (final a in archived) a.id: a};

      // A view without a DayRecorder reads the Lap from the store and must
      // never open one itself.
      final storedLap = widget.dayRecorder == null
          ? await widget.database.getLap()
          : null;

      // Rank for the moment being labeled: the open Lap's start.
      final lapStartMs =
          (widget.dayRecorder?.lap ?? storedLap)?.startedAtEpochMs;
      final suggested = await loadRankedSuggestions(
        database: widget.database,
        candidates: activities,
        nowEpochMs: now.millisecondsSinceEpoch,
        targetEpochMs: lapStartMs,
        timezoneId: localTimezoneId(),
        limit: 4,
        excludePinned: true,
      );

      if (mounted && generation == _loadGeneration) {
        setState(() {
          _activities = activities;
          _activitiesById = activitiesById;
          _categories = categories;
          _todayRecords = todayRecords;
          _todayActivityDurations = durations;
          _suggestions = suggested;
          _loggedTodayMs = loggedMs;
          _lastActivity = activitiesById[lastActivityId];
          _lastRecord =
              last.isNotEmpty && last.first.endedAtEpochMs > dayStartMs
              ? last.first
              : null;
          _storedLap = storedLap;
          _dayStartMs = dayStartMs;
          _dayEndMs = dayEndMs;
          _isLoading = false;
        });
        unawaited(
          _loadCombos(activities, [
            for (final activity in activities)
              if (activity.isPinned) activity,
            for (final suggestion in suggested) suggestion.activity,
          ]),
        );
        _filterController?.setCatalog(archived);
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Labels the Lap and returns the Record it closed, or null when it is
  /// waiting for the phone or failed. [picked] is the suggestion tapped, if
  /// any; the others on screen were passed over.
  Future<Record?> _labelActivity(
    Activity activity, {
    String comment = '',
    List<String> tagIds = const [],
    String? picked,
  }) async {
    final shown = _shownSuggestionKeys;
    try {
      final record = await _commands.label(
        activity.id,
        comment: comment,
        tags: tagIds,
      );
      await _loadData();
      if (record == null) {
        _showQueued('${activity.name} is waiting for the phone.');
        return null;
      }
      _showUndo('Logged ${activity.name} ${_rangeLabel(record)}', record);
      unawaited(
        _recordShown(shown, picked: picked, labeledActivityId: activity.id),
      );
      return record;
    } catch (e) {
      _showError('Failed to label the Lap: $e');
      return null;
    }
  }

  /// The suggestions on screen now, keyed as [SuggestionImpressions] counts
  /// them: an Activity by its id, a note suggestion by its combo key.
  List<String> get _shownSuggestionKeys => [
    for (final suggestion in _suggestions) suggestion.activity.id,
    for (final combo in _combos)
      SuggestionFeedback.comboKey(combo.activityId, combo.people),
  ];

  /// Counts the suggestions [shown] when a Lap was labeled: [picked] starts
  /// again, the rest were passed over. Only shapes later suggestions, so a
  /// failure is not worth interrupting for.
  Future<void> _recordShown(
    List<String> shown, {
    String? picked,
    String? labeledActivityId,
  }) async {
    try {
      await SuggestionImpressions.recordLabel(
        widget.database,
        shown: shown,
        picked: picked,
        labeledActivityId: labeledActivityId,
        nowEpochMs: DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  /// The Tags [activityId] usually carries, filled in only where a note is
  /// given: the note sheet and a note suggestion. Read from Records that
  /// started before [beforeEpochMs], the open Lap's start by default.
  List<String> _learnedTags(
    String activityId, {
    List<String> people = const [],
    Iterable<Record>? records,
    String? contactTag,
    int? beforeEpochMs,
  }) => suggestedTagIds(
    records ?? _noteRecords,
    activityId: activityId,
    people: people,
    contactTagId: contactTag ?? _contactTagId,
    feedback: _tagFeedback,
    beforeEpochMs:
        beforeEpochMs ??
        _lap?.startedAtEpochMs ??
        DateTime.now().millisecondsSinceEpoch,
  );

  /// Labels the Lap with [activity] picked by hand (a block, a pin or the
  /// filter). No Tags are filled in: those come with "Edit".
  Future<void> _labelManually(Activity activity) async {
    await _labelActivity(activity);
  }

  /// Labels the Lap from a suggestion (with the Tags it usually carries when
  /// it comes with a note), then remembers what was suggested so later edits
  /// count as feedback, and asks whether it was a good suggestion.
  ///
  /// When the user edited the note first, [savedComment] and [savedTagIds] are
  /// what is logged, and the difference from what was suggested counts like
  /// any later edit.
  Future<void> _labelFromSuggestion(
    Activity activity, {
    String comment = '',
    List<String>? people,
    String? savedComment,
    List<String>? savedTagIds,
  }) async {
    final targetMs = _lap?.startedAtEpochMs;
    // Tags are filled in only with a note: a note suggestion, or the note
    // sheet the user saved. A plain suggestion logs no Tags.
    final withNote = people != null || savedTagIds != null;
    final tagIds = withNote
        ? _learnedTags(activity.id, people: people ?? const [])
        : const <String>[];
    final record = await _labelActivity(
      activity,
      comment: savedComment ?? comment,
      tagIds: savedTagIds ?? tagIds,
      picked: people == null
          ? activity.id
          : SuggestionFeedback.comboKey(activity.id, people),
    );
    if (record == null) return;
    final logged = _recordFeedback(
      activity,
      SuggestionVote.logged,
      people: people,
      targetEpochMs: targetMs,
      recordId: record.id,
      comment: comment,
      tagIds: withNote ? tagIds : null,
    );
    unawaited(logged);
    if (!mounted) return;
    setState(
      () => _feedbackAsk = _FeedbackAsk(
        activity: activity,
        people: people,
        targetEpochMs: targetMs ?? record.startedAtEpochMs,
        recordId: record.id,
        logged: logged,
        deadline: DateTime.now().add(_feedbackAskWindow),
      ),
    );
  }

  Future<void> _labelSuggested(Activity activity) =>
      _labelFromSuggestion(activity);

  /// An answer on the "Good suggestion?" bar.
  Future<void> _answerFeedbackAsk(bool good) async {
    final ask = _feedbackAsk;
    if (ask == null) return;
    setState(() => _feedbackAsk = null);
    try {
      // Replaces anything rated for this Record before.
      await ask.logged;
      await SuggestionFeedbackStore.rate(
        widget.database,
        recordId: ask.recordId,
        vote: good ? SuggestionVote.good : SuggestionVote.notUseful,
        nowEpochMs: DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
    await _loadData();
  }

  /// Stores [vote] on [activity] for the moment being labeled. Feedback only
  /// shapes later suggestions, so a failure is not worth interrupting for.
  Future<void> _recordFeedback(
    Activity activity,
    SuggestionVote vote, {
    List<String>? people,
    int? targetEpochMs,
    String? recordId,
    String? comment,
    List<String>? tagIds,
  }) async {
    try {
      await SuggestionFeedbackStore.record(
        database: widget.database,
        activityId: activity.id,
        vote: vote,
        nowEpochMs: DateTime.now().millisecondsSinceEpoch,
        targetEpochMs: targetEpochMs ?? _lap?.startedAtEpochMs,
        timezoneId: localTimezoneId(),
        people: people,
        recordId: recordId,
        comment: comment,
        tagIds: tagIds,
      );
    } catch (_) {}
  }

  /// A note suggestion's reading and People, as its chip shows them.
  static String _comboDetail(RecurringNote combo) {
    final reading = splitComment(combo.comment).reading;
    return [
      if (reading.isNotEmpty) reading,
      if (combo.people.isNotEmpty) 'w/ ${combo.people.join(', ')}',
    ].join(' · ');
  }

  Future<void> _labelSameAsLast() async {
    final last = _lastActivity;
    if (last == null) {
      _showError('There is no earlier Record to repeat yet.');
      return;
    }
    final shown = _shownSuggestionKeys;
    try {
      final record = await _commands.label(last.id);
      await _loadData();
      if (record == null) {
        _showQueued('${last.name} is waiting for the phone.');
        return;
      }
      final name = _activitiesById[record.activityId]?.name ?? 'Record';
      _showUndo('Logged $name ${_rangeLabel(record)}', record);
      unawaited(_recordShown(shown, labeledActivityId: last.id));
    } catch (e) {
      _showError('Failed to label the Lap: $e');
    }
  }

  /// "Still" plus the Activity name: the last Record grows over the open Lap, keeping its
  /// note and tags.
  Future<void> _continueLast() async {
    final last = _lastActivity;
    if (last == null) {
      _showError('There is no earlier Record to continue yet.');
      return;
    }
    try {
      final record = await _commands.continueLast();
      await _loadData();
      if (record == null) {
        _showQueued('Still ${last.name} is waiting for the phone.');
        return;
      }
      final name = _activitiesById[record.activityId]?.name ?? 'Record';
      _showUndo('$name now ${_rangeLabel(record)}', record);
    } catch (e) {
      _showError('Failed to continue the last Record: $e');
    }
  }

  Future<void> _undoLast() async {
    try {
      final undone = await _commands.undo();
      if (!mounted) return;
      setState(() {
        _undo = null;
        // An undone label leaves no suggestion to ask about.
        if (undone) _feedbackAsk = null;
      });
      if (undone) {
        await _loadData();
      } else {
        _showError('That label can no longer be undone.');
      }
    } catch (e) {
      _showError('Failed to undo: $e');
    }
  }

  /// A proposal the phone has not answered yet; the undo bar would target the
  /// wrong Record, so this only states where the label went.
  void _showQueued(String message) {
    if (!mounted) return;
    setState(() => _undo = null);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showUndo(String message, Record? record) {
    if (record == null || !mounted) return;
    setState(() {
      _undo = _UndoState(
        message: message,
        deadline: DateTime.now().add(_undoWindow),
        record: record,
      );
    });
  }

  /// A year of tracked Records, latest first: where People, AutoAdvance
  /// readings and RecurringNotes are read from.
  Future<List<Record>> _noteHistory() {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    return widget.database.getRecords(
      trackedOnly: true,
      startedAfter: nowMs - const Duration(days: 365).inMilliseconds,
      orderBy: 'ended_at_epoch_ms DESC',
      limit: 2000,
    );
  }

  /// The Tags and the People to offer in the note sheet, People seen with
  /// [activityId] first, the Records they were read from, and the People not
  /// to suggest.
  Future<
    ({
      List<Tag> tags,
      List<String> people,
      List<Record> records,
      Set<String> hidden,
    })
  >
  _noteChoices(String? activityId) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final tags = await widget.database.getAllTags();
    final records = await _noteHistory();
    final hidden = await HiddenPeople.loadKeys(widget.database);
    return (
      tags: tags,
      people: rankPeople(
        records,
        nowEpochMs: nowMs,
        activityId: activityId,
        hidden: hidden,
      ),
      records: records,
      hidden: hidden,
    );
  }

  /// The comment the note sheet prefills for [activityId] at [targetEpochMs]
  /// (read in [zoneId]): the RecurringNote when one matches, else the
  /// AutoAdvance reading of the Activity with no Person.
  String _notePrefill(
    List<Record> records,
    String activityId,
    int targetEpochMs,
    String zoneId,
    Set<String> hidden,
  ) {
    return recurringNote(
          records,
          activityId: activityId,
          targetEpochMs: targetEpochMs,
          targetZoneId: zoneId,
          hidden: hidden,
        )?.comment ??
        suggestedReading(
          records,
          activityId: activityId,
          beforeEpochMs: targetEpochMs,
        ) ??
        '';
  }

  /// The combo chips, loaded after the page is drawn (like the note sheet's
  /// People) so the year of history they read never holds up the Lap panel
  /// or the grid. The moment matched is the open Lap's start, the time the
  /// Lap's Record will start at.
  Future<void> _loadCombos(
    List<Activity> activities,
    List<Activity> suggested,
  ) async {
    final load = ++_comboLoad;
    try {
      final tags = await widget.database.getAllTags();
      final active = {for (final a in activities) a.id};
      final records = [
        for (final r in await _noteHistory())
          if (active.contains(r.activityId)) r,
      ];
      final targetMs =
          _lap?.startedAtEpochMs ??
          DateTime.now().toUtc().millisecondsSinceEpoch;
      final feedback = await SuggestionFeedbackStore.loadResolved(
        widget.database,
      );
      final candidates = comboSuggestions(
        records,
        activityIds: [for (final a in suggested) a.id],
        targetEpochMs: targetMs,
        targetZoneId: _lapStartZoneId,
        hidden: await HiddenPeople.loadKeys(widget.database),
        limit: 4,
      );
      final net = ContextualSuggestionEngine.feedbackNet(
        feedback.votes,
        keyOf: (entry) => switch (entry.people) {
          final people? => SuggestionFeedback.comboKey(
            entry.activityId,
            people,
          ),
          null => null,
        },
        precedingActivityId: await SuggestionFeedbackStore.precedingActivityId(
          widget.database,
          targetMs,
        ),
        targetEpochMs: targetMs,
        timezoneId: _lapStartZoneId,
      );
      String keyOf(RecurringNote combo) =>
          SuggestionFeedback.comboKey(combo.activityId, combo.people);
      int netOf(RecurringNote combo) => net[keyOf(combo)] ?? 0;
      final ignored = await SuggestionImpressions.load(
        widget.database,
        nowEpochMs: DateTime.now().millisecondsSinceEpoch,
      );
      // Passed over again and again, a note slowly sinks below the others,
      // though never so far that this alone leaves it out.
      int rankOf(RecurringNote combo) =>
          netOf(combo) -
          SuggestionImpressions.comboPenaltyMicros(ignored[keyOf(combo)] ?? 0);
      // A note the user keeps rejecting here is left out; the rest keep their
      // order unless feedback sets them apart.
      final combos =
          [
            for (final combo in candidates)
              if (netOf(combo) > -_comboDropMicros) combo,
          ].indexed.toList()..sort((a, b) {
            final byRank = rankOf(b.$2).compareTo(rankOf(a.$2));
            return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
          });
      if (!mounted || load != _comboLoad) return;
      setState(() {
        _combos = [for (final (_, combo) in combos.take(2)) combo];
        _contactTagId = contactTagId(tags);
        _noteRecords = records;
        _tagFeedback = feedback.tags;
      });
    } catch (_) {
      // Combo chips are optional; the plain chips still show.
    }
  }

  /// A combo chip: labels the Lap with its Activity, note and People, and the
  /// Contact Tag when it names someone.
  Future<void> _labelCombo(Activity activity, RecurringNote combo) {
    return _labelFromSuggestion(
      activity,
      comment: combo.comment,
      people: combo.people,
    );
  }

  /// "Edit" on the undo bar and the Last logged row: Start, End, People,
  /// comment and Tags for the latest Record, saved through the annotate and
  /// adjustEdges commands. A Record labeled without Tags opens with the Tags
  /// its Activity usually carries; how they are edited here counts as Tag
  /// feedback.
  Future<void> _editLogged(Record record) async {
    setState(() => _undo = null);
    final activity = _activitiesById[record.activityId];
    try {
      final choices = await _noteChoices(record.activityId);
      if (!mounted) return;
      final activityId = record.activityId!;
      final previous = choices.records
          .where(
            (r) =>
                r.id != record.id &&
                r.endedAtEpochMs <= record.startedAtEpochMs,
          )
          .firstOrNull;
      final prefill = record.comment.isEmpty
          ? _notePrefill(
              choices.records,
              activityId,
              record.startedAtEpochMs,
              record.timezoneId,
              choices.hidden,
            )
          : '';
      final contactTag = contactTagId(choices.tags);
      final learned = record.tagIds.isEmpty
          ? _learnedTags(
              activityId,
              people: peopleIn(
                record.comment.isEmpty ? prefill : record.comment,
              ),
              records: choices.records,
              contactTag: contactTag,
              beforeEpochMs: record.startedAtEpochMs,
            )
          : const <String>[];
      final startTags = record.tagIds.isEmpty ? learned : record.tagIds;
      var records = choices.records;
      final note = await showNoteSheet(
        context,
        activityName: activity?.name ?? 'Record',
        activityColor: UiHelpers.parseHexColor(activity?.colorHex),
        times: activity == null
            ? null
            : NoteSheetTimes(
                activity: activity,
                record: record,
                previous: previous,
                previousName:
                    _activitiesById[previous?.activityId]?.name ??
                    'the Record before',
              ),
        tags: choices.tags,
        people: choices.people,
        initialComment: record.comment,
        initialTagIds: peopleIn(prefill).isEmpty
            ? startTags
            : tagIdsWithContact(startTags, contactTag, hasPeople: true),
        suggestedReading: prefill,
        suggestReading: (first) => suggestedReading(
          records,
          activityId: activityId,
          firstPerson: first,
          beforeEpochMs: record.startedAtEpochMs,
        ),
        personEditor: PersonEditor(
          database: widget.database,
          commands: _commands,
          onRenamed: (_, _) async => records = await _noteHistory(),
        ),
      );
      if (note == null) return;
      final saved = await _commands.annotate(
        record.id,
        comment: note.comment,
        tagIds: note.tagIds,
      );
      if (saved != null && activity != null && learned.isNotEmpty) {
        unawaited(
          _recordFeedback(
            activity,
            SuggestionVote.tagged,
            targetEpochMs: record.startedAtEpochMs,
            recordId: record.id,
            tagIds: learned,
          ),
        );
      }
      final startMs = note.startEpochMs;
      final endMs = note.endEpochMs;
      final startChanged =
          startMs != null && startMs != record.startedAtEpochMs;
      final endChanged = endMs != null && endMs != record.endedAtEpochMs;
      String? refused;
      if (startChanged || endChanged) {
        try {
          await _commands.adjustEdges(
            record.id,
            startEpochMs: startChanged ? startMs : null,
            endEpochMs: endChanged ? endMs : null,
          );
        } on RecordEditRefused catch (e) {
          refused = e.message;
        }
      }
      await _loadData();
      if (saved == null) _showQueued('The edit is waiting for the phone.');
      if (refused != null) _showError(refused);
    } catch (e) {
      _showError('Failed to save the edit: $e');
    }
  }

  /// Long-press on an Activity block: the note sheet before logging. Logging
  /// labels the Lap with the note and Tags in one command.
  ///
  /// From a suggestion's long-press ([fromSuggestion]), the label counts as
  /// logged from that suggestion, so its rating bar shows and what the user
  /// changed in the note counts. A note suggestion ([combo]) opens with its
  /// note.
  Future<void> _noteThenLabel(
    Activity activity, {
    bool fromSuggestion = false,
    RecurringNote? combo,
  }) async {
    final lap = _lap;
    final since = lap == null
        ? '--:--'
        : DateFormat('HH:mm')
              .format(wallClockAt(_lapStartZoneId, lap.startedAtEpochMs));
    try {
      final choices = await _noteChoices(activity.id);
      if (!mounted) return;
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final prefill =
          combo?.comment ??
          _notePrefill(
            choices.records,
            activity.id,
            lap?.startedAtEpochMs ?? nowMs,
            _lapStartZoneId,
            choices.hidden,
          );
      // The same Tags a tap would fill, for the People the note starts with.
      final learned = _learnedTags(
        activity.id,
        people: combo?.people ?? peopleIn(prefill),
        records: choices.records,
        contactTag: contactTagId(choices.tags),
      );
      var records = choices.records;
      final note = await showNoteSheet(
        context,
        activityName: activity.name,
        activityColor: UiHelpers.parseHexColor(activity.colorHex),
        subtitle: '$since–now · ${UiHelpers.formatDurationHuman(_elapsedMs)}',
        tags: choices.tags,
        people: choices.people,
        initialTagIds: learned,
        suggestedReading: prefill,
        suggestReading: (first) => suggestedReading(
          records,
          activityId: activity.id,
          firstPerson: first,
          beforeEpochMs: nowMs,
        ),
        personEditor: PersonEditor(
          database: widget.database,
          commands: _commands,
          onRenamed: (from, to) async {
            combo = combo?.withPersonRenamed(from, to);
            records = await _noteHistory();
          },
        ),
        confirmLabel: 'Log ${activity.name}',
      );
      if (note == null) return;
      if (fromSuggestion || combo != null) {
        await _labelFromSuggestion(
          activity,
          comment: combo?.comment ?? '',
          people: combo?.people,
          savedComment: note.comment,
          savedTagIds: note.tagIds,
        );
        return;
      }
      final record = await _labelActivity(
        activity,
        comment: note.comment,
        tagIds: note.tagIds,
      );
      if (record != null && learned.isNotEmpty) {
        unawaited(
          _recordFeedback(
            activity,
            SuggestionVote.tagged,
            targetEpochMs: lap?.startedAtEpochMs,
            recordId: record.id,
            tagIds: learned,
          ),
        );
      }
    } catch (e) {
      _showError('Failed to open the note: $e');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _rangeLabel(Record record) {
    final start = DateFormat('HH:mm')
        .format(wallClockAt(record.timezoneId, record.startedAtEpochMs));
    final end = DateFormat('HH:mm')
        .format(wallClockAt(record.endTimezoneId, record.endedAtEpochMs));
    return '$start–$end';
  }

  @override
  Widget build(BuildContext context) {
    final undo = _undo;
    return Scaffold(
      backgroundColor: _background,
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _loadData,
            color: _accent,
            backgroundColor: _surface,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _buildLapPanel()),
                if (_lastRecord case final record?)
                  SliverToBoxAdapter(child: _buildLastLoggedRow(record)),
                SliverToBoxAdapter(child: _buildGridHeading()),
                if (widget.showActivityFilter)
                  SliverToBoxAdapter(child: _buildSearchBar()),
                SliverToBoxAdapter(child: _buildSuggestedActivitiesRow()),
                _buildActivityGrid(),
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom:
                        32 +
                        (undo == null ? 0 : 72) +
                        (_feedbackAsk == null ? 0 : 72),
                  ),
                ),
              ],
            ),
          ),
          if ((undo != null && undo.secondsLeft > 0) || _feedbackAsk != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_feedbackAsk case final ask?) _buildFeedbackAskBar(ask),
                  if (_feedbackAsk != null &&
                      undo != null &&
                      undo.secondsLeft > 0)
                    const SizedBox(height: 8),
                  if (undo != null && undo.secondsLeft > 0) _buildUndoBar(undo),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- Lap panel

  Widget _buildLapPanel() {
    final now = DateTime.now();
    final lap = _lap;
    final elapsedMs = _elapsedMs;
    final since = lap == null
        ? '--:--'
        : DateFormat('HH:mm')
              .format(wallClockAt(_lapStartZoneId, lap.startedAtEpochMs));

    final topInset = MediaQuery.of(context).padding.top;
    final pinned = _pinnedActivities;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      child: Container(
        color: _panel,
        child: CustomPaint(
          painter: const HatchPainter(),
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, topInset + 14, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  decoration: const BoxDecoration(color: _panel),
                  child: _buildPanelHeader(now),
                ),
                const SizedBox(height: 18),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Untracked',
                    style: TextStyle(
                      fontFamily: _fontFamily,
                      color: _ink,
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.6,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(color: _panel),
                    child: Text(
                      'since $since',
                      style: const TextStyle(
                        fontFamily: _fontFamily,
                        color: _ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    UiHelpers.formatMonospaceDuration(elapsedMs),
                    maxLines: 1,
                    style: const TextStyle(
                      fontFamily: _fontFamily,
                      color: _ink,
                      fontSize: 58,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -2,
                      height: 1.05,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _buildDayStrip(),
                const SizedBox(height: 18),
                _buildPanelActions(),
                if (pinned.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _buildPinnedRow(pinned),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanelHeader(DateTime now) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                DateFormat('EEEE d MMMM').format(now),
                style: const TextStyle(
                  fontFamily: _fontFamily,
                  color: _ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.1,
                ),
              ),
              const SizedBox(height: 2),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${UiHelpers.formatDurationHuman(_loggedTodayMs)} logged',
                  style: const TextStyle(
                    fontFamily: _fontFamily,
                    color: _ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
        TextButton(
          onPressed: _openActivityManager,
          style: TextButton.styleFrom(
            foregroundColor: _ink,
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            textStyle: const TextStyle(
              fontFamily: _fontFamily,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.6,
            ),
          ),
          child: const Text('ACTIVITIES'),
        ),
      ],
    );
  }

  Widget _buildDayStrip() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final spans = _buildSpans();
        return Semantics(
          container: true,
          button: widget.onOpenHistory != null,
          label:
              'Today from midnight, ${_todayRecords.length} records. '
              'Tap to open the Day for editing.',
          child: GestureDetector(
            onTap: widget.onOpenHistory,
            behavior: HitTestBehavior.opaque,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 30,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: DayStripPainter(
                            spans: spans,
                            trackColor: _track,
                            markerColor: _ink,
                          ),
                        ),
                      ),
                      for (final span in spans)
                        Positioned(
                          left: (span.start * width).clamp(0, width),
                          width: math.max(
                            1.0,
                            ((span.end - span.start) * width).clamp(1.0, width),
                          ),
                          top: 0,
                          height: 30,
                          child: Semantics(
                            container: true,
                            label: span.semanticsLabel,
                            child: const SizedBox.expand(),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                _buildStripLabels(),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStripLabels() {
    return const Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text('00', style: _stripLabelStyle),
        Text('06', style: _stripLabelStyle),
        Text('12', style: _stripLabelStyle),
        Text('18', style: _stripLabelStyle),
        Text('24', style: _stripLabelStyle),
      ],
    );
  }

  Widget _buildPanelActions() {
    final last = _lastActivity;
    final lastColor = last == null
        ? _accent
        : UiHelpers.parseHexColor(last.colorHex);
    const textStyle = TextStyle(
      fontFamily: _fontFamily,
      fontSize: 14,
      fontWeight: FontWeight.w600,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );

    // Both repeat the last Activity: "Still" grows its Record, "again" starts a
    // new one.
    final still = FilledButton(
      onPressed: last == null ? null : _continueLast,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        backgroundColor: _ink,
        foregroundColor: _panel,
        disabledBackgroundColor: const Color(0x33121210),
        disabledForegroundColor: _inkFaint,
        shape: shape,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        textStyle: textStyle,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: lastColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              last == null ? 'Still' : 'Still ${last.name}',
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    final again = OutlinedButton(
      onPressed: last == null ? null : _labelSameAsLast,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 52),
        foregroundColor: _ink,
        side: const BorderSide(color: _ink, width: 1.2),
        shape: shape,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        textStyle: textStyle,
      ),
      child: Text(
        last == null ? 'Again' : '${last.name} again',
        maxLines: 2,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
      ),
    );

    final enlarged = MediaQuery.textScalerOf(context).scale(14) > 14 * 1.3;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 320 && !enlarged) {
          return Row(
            children: [
              Expanded(child: still),
              const SizedBox(width: 10),
              Expanded(child: again),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [still, const SizedBox(height: 10), again],
        );
      },
    );
  }

  List<DayStripSpan> _buildSpans() {
    final dayLength = _dayEndMs - _dayStartMs;
    if (dayLength <= 0) return const [];
    double fraction(int epochMs) =>
        ((epochMs - _dayStartMs) / dayLength).clamp(0.0, 1.0);

    final spans = <DayStripSpan>[];
    for (final r in _todayRecords) {
      final start = fraction(r.startedAtEpochMs);
      final end = math.max(fraction(r.endedAtEpochMs), start);
      final activity = _activitiesById[r.activityId];
      final label = activity?.name ?? 'Untracked';
      final timeRange =
          '${DateFormat('HH:mm').format(wallClockAt(r.timezoneId, r.startedAtEpochMs))}'
          ' to '
          '${DateFormat('HH:mm').format(wallClockAt(r.endTimezoneId, r.endedAtEpochMs))}';
      final zoneNote = r.crossesTimezones
          ? ', zone changed ${zoneAbbreviationAt(r.timezoneId, r.startedAtEpochMs)}'
                ' to ${zoneAbbreviationAt(r.endTimezoneId, r.endedAtEpochMs)}'
          : '';
      spans.add(
        DayStripSpan(
          start: start,
          end: end,
          color: activity == null
              ? _track
              : UiHelpers.parseHexColor(activity.colorHex),
          hatched: activity == null,
          semanticsLabel:
              '$label, $timeRange$zoneNote, '
              '${UiHelpers.formatDurationHuman(r.durationMs)}',
          marksZoneChange: r.crossesTimezones,
        ),
      );
    }

    final lap = _lap;
    if (lap != null) {
      final start = fraction(lap.startedAtEpochMs);
      final end = fraction(DateTime.now().toUtc().millisecondsSinceEpoch);
      spans.add(
        DayStripSpan(
          start: start,
          end: math.max(end, start),
          color: _ink,
          hatched: false,
          semanticsLabel:
              'Untracked since '
              '${DateFormat('HH:mm').format(wallClockAt(_lapStartZoneId, lap.startedAtEpochMs))}, '
              '${UiHelpers.formatDurationHuman(_elapsedMs)}',
        ),
      );
    }
    return spans;
  }

  // ------------------------------------------------------------- Grid section

  Widget _buildGridHeading() {
    final lap = _lap;
    final since = lap == null
        ? '--:--'
        : DateFormat('HH:mm')
              .format(wallClockAt(_lapStartZoneId, lap.startedAtEpochMs));

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 12, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'What was it?',
                  style: TextStyle(
                    fontFamily: _fontFamily,
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Text.rich(
                      TextSpan(
                        text: 'Tap to log ',
                        style: const TextStyle(color: Colors.white60),
                        children: [
                          TextSpan(
                            text: '$since → now',
                            style: const TextStyle(
                              color: _accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      style: const TextStyle(
                        fontFamily: _fontFamily,
                        fontSize: 12.5,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A full-width search bar under the heading: searching by name is often
  /// faster than scrolling the grid. The mic opens it already listening.
  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Material(
        color: _surface,
        shape: const StadiumBorder(side: BorderSide(color: TempoColors.line)),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                key: const ValueKey('activity-filter-button'),
                focusNode: _filterFocusNode,
                onTap: _openFilter,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      Icon(Icons.search, color: Colors.white70, size: 20),
                      SizedBox(width: 10),
                      Text(
                        'Search Activities',
                        style: TextStyle(
                          fontFamily: _fontFamily,
                          color: Colors.white60,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_speechAvailable)
              IconButton(
                key: const ValueKey('activity-filter-voice-button'),
                tooltip: 'Search by voice',
                onPressed: () => _openFilter(startWithVoice: true),
                icon: const Icon(Icons.mic_none, color: Colors.white70),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openFilter({bool startWithVoice = false}) async {
    final controller = ActivityFilterController();
    _filterController = controller;
    _filterOpen = true;
    final lap = _lap;
    final since = lap == null
        ? '--:--'
        : DateFormat('HH:mm')
              .format(wallClockAt(_lapStartZoneId, lap.startedAtEpochMs));
    final data = FilterSheetData(
      lapLabel:
          'Label $since → now · ${UiHelpers.formatDurationHuman(_elapsedMs)}',
      durations: _todayActivityDurations,
      categoryNames: {for (final c in _categories) c.id: c.name},
    );

    await showActivityFilterSheet(
      context: context,
      controller: controller,
      catalog: _activitiesById.values.toList(),
      speechInput: widget.speechInput,
      data: data,
      onPick: (activity) async {
        _pickingFromFilter = true;
        try {
          await _labelManually(activity);
        } finally {
          _pickingFromFilter = false;
        }
      },
      onManageActivities: _openActivityManager,
      startWithVoice: startWithVoice,
    );

    controller.dispose();
    _filterController = null;
    _filterOpen = false;
    if (mounted) _filterFocusNode.requestFocus();
  }

  /// Pinned Activities that are still active, in their own row in the Lap
  /// panel.
  List<Activity> get _pinnedActivities => [
    for (final activity in _activities)
      if (activity.isPinned && !activity.isArchived) activity,
  ];

  /// Suggestions in up to two parts: Activity-with-note combos under WITH
  /// NOTE, and learned Activities under SUGGESTED, each with why it came up.
  /// A part with nothing to offer is hidden. Pins sit in the Lap panel.
  Widget _buildSuggestedActivitiesRow() {
    final combos = [
      for (final combo in _combos)
        if (_activitiesById[combo.activityId] case final activity?)
          (activity, combo),
    ];
    if (combos.isEmpty && _suggestions.isEmpty) {
      return const SizedBox.shrink();
    }

    // Row heights follow the user's text size so two-line combo chips never
    // spill past their box: list padding + chip padding + the text lines.
    final scaler = MediaQuery.textScalerOf(context);
    final comboRowHeight =
        12 +
        16 +
        scaler.scale(13) * _chipLineHeight +
        scaler.scale(12) * _chipLineHeight +
        2;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (combos.isNotEmpty) ...[
          _buildSuggestionOverline('WITH NOTE'),
          _buildSuggestionRow(
            height: comboRowHeight,
            children: [
              for (final (index, (activity, combo)) in combos.indexed)
                _buildComboChip(index, activity, combo),
            ],
          ),
        ],
        if (_suggestions.isNotEmpty) ...[
          _buildSuggestionOverline('SUGGESTED'),
          _buildSuggestionGrid(),
        ],
      ],
    );
  }

  /// Learned suggestions two to a row, so each has room for its reason.
  Widget _buildSuggestionGrid() {
    final chips = [
      for (final suggestion in _suggestions) _buildSuggestedChip(suggestion),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      child: Column(
        children: [
          for (var i = 0; i < chips.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: chips[i]),
                const SizedBox(width: 8),
                Expanded(
                  child: i + 1 < chips.length
                      ? chips[i + 1]
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// The user's pinned Activities, set apart from what the app learned, under
  /// the Lap panel's buttons so they are in view without scrolling.
  Widget _buildPinnedRow(List<Activity> pinned) {
    return Row(
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(color: _panel),
          child: Text(
            'PINNED',
            style: TextStyle(
              fontFamily: _fontFamily,
              color: TempoColors.inkMuted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.88,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (index, activity) in pinned.indexed) ...[
                  if (index > 0) const SizedBox(width: 8),
                  _buildPinnedChip(activity),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPinnedChip(Activity activity) {
    return Semantics(
      button: true,
      label: 'Pinned: ${activity.name}. Tap to label untracked time.',
      child: ExcludeSemantics(
        child: Material(
          color: TempoColors.paper,
          shape: const StadiumBorder(side: BorderSide(color: _inkFaint)),
          child: InkWell(
            key: ValueKey('pinned-chip-${activity.id}'),
            customBorder: const StadiumBorder(),
            onTap: () => _labelManually(activity),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ActivityIcon(activity, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      activity.name,
                      style: const TextStyle(
                        fontFamily: _fontFamily,
                        color: _ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: _chipLineHeight,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestionOverline(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Text(
        text,
        style: const TextStyle(
          fontFamily: _fontFamily,
          color: TempoColors.textMuted,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.88,
        ),
      ),
    );
  }

  Widget _buildSuggestionRow({
    required double height,
    required List<Widget> children,
  }) {
    return SizedBox(
      height: height,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        scrollDirection: Axis.horizontal,
        itemCount: children.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, index) => children[index],
      ),
    );
  }

  Widget _buildSuggestedChip(RankedSuggestion suggestion) {
    final activity = suggestion.activity;
    final reason = suggestionReasonText(
      suggestion.reason,
      activityName: (id) => _activitiesById[id]?.name,
    );
    return Semantics(
      button: true,
      label: [
        'Suggested: ${activity.name}',
        ?reason,
        'Tap to label untracked time. Long-press to add a note first.',
      ].join('. '),
      child: ExcludeSemantics(
        child: Material(
          color: _surface,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            key: ValueKey('suggested-chip-${activity.id}'),
            borderRadius: BorderRadius.circular(18),
            onTap: () => _labelSuggested(activity),
            onLongPress: () => _noteThenLabel(activity, fromSuggestion: true),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    ActivityIcon(activity, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activity.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: _fontFamily,
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              height: _chipLineHeight,
                            ),
                          ),
                          if (reason != null)
                            Text(
                              reason,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: _fontFamily,
                                color: TempoColors.textMuted,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                height: _chipLineHeight,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Activity name over `<reading> · w/ <names>`: one tap labels the Lap
  /// with all of it.
  Widget _buildComboChip(int index, Activity activity, RecurringNote combo) {
    final detail = _comboDetail(combo);
    final label = [activity.name, if (detail.isNotEmpty) detail].join(' · ');
    return Semantics(
      button: true,
      label:
          'Suggested: $label. Tap to label untracked time. '
          'Long-press to edit the note first.',
      child: ExcludeSemantics(
        child: Material(
          color: _surface,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: ValueKey('combo-chip-$index'),
            borderRadius: BorderRadius.circular(16),
            onTap: () => _labelCombo(activity, combo),
            onLongPress: () =>
                _noteThenLabel(activity, fromSuggestion: true, combo: combo),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: 4,
                    decoration: BoxDecoration(
                      color: UiHelpers.parseHexColor(activity.colorHex),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          activity.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: _fontFamily,
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            height: _chipLineHeight,
                          ),
                        ),
                        if (detail.isNotEmpty)
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: _fontFamily,
                              color: TempoColors.textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              height: _chipLineHeight,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActivityGrid() {
    if (_isLoading) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
            ),
          ),
        ),
      );
    }

    if (_activities.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'No Activities yet.',
                style: TextStyle(
                  fontFamily: _fontFamily,
                  color: Colors.white70,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _openActivityManager,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: _accent,
                  side: BorderSide(color: _accent.withValues(alpha: 0.6)),
                ),
                child: const Text('Create Activities'),
              ),
            ],
          ),
        ),
      );
    }

    final sections = activitySections(
      activities: _activities,
      categories: _categories,
      order: widget.todayOrder?.value ?? TodayOrder.categories,
    );

    return SliverMainAxisGroup(
      slivers: [
        for (final section in sections) ...[
          if (section.label != null)
            SliverToBoxAdapter(child: _buildSectionHeader(section)),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 180,
                mainAxisExtent: 56,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final activity = section.activities[index];
                final durationMs = _todayActivityDurations[activity.id] ?? 0;
                return _buildActivityBlock(activity, durationMs);
              }, childCount: section.activities.length),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSectionHeader(ActivitySection section) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 16, 20, 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: section.color ?? Colors.white38,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              section.label!.toUpperCase(),
              style: const TextStyle(
                fontFamily: _fontFamily,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
                color: Colors.white54,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityBlock(Activity activity, int durationMs) {
    final color = UiHelpers.parseHexColor(activity.colorHex);
    final textColor = TempoColors.onActivityColor(color);
    final secondaryTextColor = TempoColors.secondaryOnActivityColor(color);
    final total = durationMs <= 0
        ? '0m'
        : UiHelpers.formatDurationHuman(durationMs);

    return Semantics(
      button: true,
      label:
          '${activity.name}, $total today. Tap to label the untracked time as '
          '${activity.name}. Long-press to add a note first.',
      child: ExcludeSemantics(
        child: Material(
          color: color,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('activity-block-${activity.id}'),
            onTap: () => _labelManually(activity),
            onLongPress: () => _noteThenLabel(activity),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  if (ActivityIcon.has(activity)) ...[
                    ActivityIcon.glyph(activity, size: 16),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      activity.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: _fontFamily,
                        color: textColor,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    total,
                    style: TextStyle(
                      fontFamily: _fontFamily,
                      color: secondaryTextColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ Undo bar

  /// "Last logged": the latest Record with an Edit button, so fixing its times
  /// or adding a one-off note needs no trip through History.
  Widget _buildLastLoggedRow(Record record) {
    final activity = _activitiesById[record.activityId];
    final hasNote = record.comment.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(TempoRadii.row),
        ),
        child: Row(
          children: [
            Container(
              width: 12,
              height: 36,
              decoration: BoxDecoration(
                color: UiHelpers.parseHexColor(activity?.colorHex),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'LAST LOGGED',
                    style: TextStyle(
                      fontFamily: _fontFamily,
                      color: TempoColors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      text: activity?.name ?? 'Record',
                      children: [
                        TextSpan(
                          text: hasNote
                              ? ' · ${record.comment}'
                              : ' ${_rangeLabel(record)} · '
                                    '${UiHelpers.formatDurationHuman(record.durationMs)}',
                          style: const TextStyle(
                            color: TempoColors.textMuted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: _fontFamily,
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _editLogged(record),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 44),
                backgroundColor: _panel,
                foregroundColor: _ink,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                textStyle: const TextStyle(
                  fontFamily: _fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Edit'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFeedbackAskBar(_FeedbackAsk ask) {
    Widget thumb(bool good) => IconButton(
      key: ValueKey('feedback-ask-${good ? 'good' : 'bad'}'),
      onPressed: () => _answerFeedbackAsk(good),
      tooltip: good ? 'Good suggestion' : 'Not a good suggestion',
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      color: Colors.white,
      icon: Icon(
        good ? Icons.thumb_up_alt_outlined : Icons.thumb_down_alt_outlined,
        size: 20,
      ),
    );
    return Material(
      color: _surface,
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'Good suggestion?',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: _fontFamily,
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            thumb(true),
            thumb(false),
          ],
        ),
      ),
    );
  }

  Widget _buildUndoBar(_UndoState undo) {
    return Material(
      color: _surface,
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                undo.message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: _fontFamily,
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (undo.record.activityId != null)
              TextButton(
                onPressed: () => _editLogged(undo.record),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: const TextStyle(
                    fontFamily: _fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Text('Edit'),
              ),
            TextButton(
              onPressed: _undoLast,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 48),
                foregroundColor: _accent,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: const TextStyle(
                  fontFamily: _fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              child: Text('Undo · ${undo.secondsLeft}'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openActivityManager() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ActivityManagerView(database: widget.database),
      ),
    );
    _loadData();
  }
}

const TextStyle _stripLabelStyle = TextStyle(
  fontFamily: _fontFamily,
  color: _inkFaint,
  fontSize: 9.5,
  fontWeight: FontWeight.w500,
  letterSpacing: 0.4,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Net not-useful feedback, in micro-units, past which a note suggestion is
/// no longer offered at a similar moment: about one fresh rejection.
const int _comboDropMicros = 500000;
