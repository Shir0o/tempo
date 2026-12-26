import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/state/auto_advance.dart';
import '../core/state/note_suggestions.dart';
import '../core/state/people_index.dart';
import '../core/time/timezone_id.dart';
import '../data/models/models.dart';
import 'activity_icon.dart';
import 'helpers/ui_helpers.dart';
import 'history/history_widgets.dart';
import 'theme/tempo_theme.dart';

/// What the note sheet hands back when confirmed.
class NoteSheetResult {
  final String comment;
  final List<String> tagIds;

  /// The Edges chosen with [NoteSheetTimes]; null when the sheet had none.
  final int? startEpochMs;
  final int? endEpochMs;

  const NoteSheetResult({
    required this.comment,
    required this.tagIds,
    this.startEpochMs,
    this.endEpochMs,
  });
}

/// The logged Record whose Start and End the sheet edits.
class NoteSheetTimes {
  final Activity activity;
  final Record record;

  /// The labeled Record before this one and its Activity's name: Start can't
  /// move into its time.
  final Record? previous;
  final String previousName;

  const NoteSheetTimes({
    required this.activity,
    required this.record,
    this.previous,
    this.previousName = '',
  });
}

/// The compact note sheet: People, comment and Tags for one Record.
///
/// Used after a label ("Edit", with [times] adding Start and End) and before
/// one (long-press, confirmed with `Log <Activity>`). Returns null when
/// dismissed. [suggestedReading] prefills an empty comment (a RecurringNote
/// or an AutoAdvance reading). [suggestReading] gives the AutoAdvance reading
/// for a first Person (null for none), used only when [initialComment] has no
/// reading of its own; see [PeopleChips].
Future<NoteSheetResult?> showNoteSheet(
  BuildContext context, {
  required String activityName,
  required Color activityColor,
  String subtitle = '',
  required List<Tag> tags,
  required List<String> people,
  String initialComment = '',
  List<String> initialTagIds = const [],
  String suggestedReading = '',
  String? Function(String? firstPerson)? suggestReading,
  String confirmLabel = 'Save',
  NoteSheetTimes? times,
}) {
  return showModalBottomSheet<NoteSheetResult>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _NoteSheet(
      activityName: activityName,
      activityColor: activityColor,
      subtitle: subtitle,
      tags: tags,
      people: people,
      initialComment: initialComment.isEmpty
          ? suggestedReading
          : initialComment,
      initialTagIds: initialTagIds,
      suggestReading: splitComment(initialComment).reading.isEmpty
          ? suggestReading
          : null,
      confirmLabel: confirmLabel,
      times: times,
    ),
  );
}

class _NoteSheet extends StatefulWidget {
  final String activityName;
  final Color activityColor;
  final String subtitle;
  final List<Tag> tags;
  final List<String> people;
  final String initialComment;
  final List<String> initialTagIds;
  final String? Function(String? firstPerson)? suggestReading;
  final String confirmLabel;
  final NoteSheetTimes? times;

  const _NoteSheet({
    required this.activityName,
    required this.activityColor,
    required this.subtitle,
    required this.tags,
    required this.people,
    required this.initialComment,
    required this.initialTagIds,
    required this.suggestReading,
    required this.confirmLabel,
    required this.times,
  });

  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  late final TextEditingController _comment = TextEditingController(
    text: widget.initialComment,
  );
  late List<String> _tagIds = List.of(widget.initialTagIds);
  late final String? _contactId = contactTagId(widget.tags);
  static const _stepMs = 5 * Duration.millisecondsPerMinute;
  late int _startMs = widget.times?.record.startedAtEpochMs ?? 0;
  late int _endMs = widget.times?.record.endedAtEpochMs ?? 0;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  void _confirm() {
    Navigator.of(context).pop(
      NoteSheetResult(
        comment: _comment.text.trim(),
        tagIds: _tagIds,
        startEpochMs: widget.times == null ? null : _startMs,
        endEpochMs: widget.times == null ? null : _endMs,
      ),
    );
  }

  /// The Activity and live length, then Start beside End, each moving in
  /// 5-minute steps. Start stops at the labeled Record before it and End at
  /// now, since those moves are refused.
  List<Widget> _editHeader(NoteSheetTimes times) {
    final record = times.record;
    final floorMs = times.previous?.endedAtEpochMs;
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final startWall = wallClockAt(record.timezoneId, _startMs);
    final endWall = wallClockAt(record.endTimezoneId, _endMs);
    final spansDays = !DateUtils.isSameDay(startWall, endWall);
    final day = DateFormat('EEE d MMM');
    String clock(String zone, int ms) =>
        DateFormat('HH:mm').format(wallClockAt(zone, ms));

    void setStart(int ms) =>
        setState(() => _startMs = floorMs == null ? ms : math.max(floorMs, ms));
    void setEnd(int ms) => setState(() => _endMs = math.min(nowMs, ms));
    Future<void> pick({required bool isEndEdge}) async {
      final ms = await pickEdgeTime(
        context,
        zone: isEndEdge ? record.endTimezoneId : record.timezoneId,
        startMs: _startMs,
        endMs: _endMs,
        isEndEdge: isEndEdge,
      );
      if (ms == null || !mounted) return;
      isEndEdge ? setEnd(ms) : setStart(ms);
    }

    // What happens to the time given up, or why Start can't go earlier.
    final freed = [
      if (_startMs > record.startedAtEpochMs)
        '${clock(record.timezoneId, record.startedAtEpochMs)}–'
            '${clock(record.timezoneId, _startMs)}',
      if (_endMs < record.endedAtEpochMs)
        '${clock(record.endTimezoneId, _endMs)}–'
            '${clock(record.endTimezoneId, record.endedAtEpochMs)}',
    ];
    final hint = freed.isNotEmpty
        ? '${freed.join(' and ')} '
              '${freed.length == 1 ? 'becomes' : 'become'} Untracked'
        : floorMs == _startMs
        ? 'Starts right after ${times.previousName}'
        : '';

    return [
      Row(
        children: [
          ActivityIcon(times.activity, size: 40, bordered: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.activityName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TempoText.title.copyWith(
                    color: TempoColors.ink,
                    fontSize: 24,
                  ),
                ),
                Text(
                  day.format(startWall),
                  style: TempoText.label.copyWith(color: TempoColors.inkMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          DurationReadout(
            duration: UiHelpers.formatDurationHuman(_endMs - _startMs),
            deltaMs: _endMs - _startMs - record.elapsedMs,
          ),
        ],
      ),
      const SizedBox(height: 12),
      EdgeTimesCard(
        sideBySide: true,
        children: [
          EdgeStepper(
            half: true,
            edgeName: 'Start',
            zone: zoneAbbreviationAt(record.timezoneId, _startMs),
            day: spansDays ? day.format(startWall) : null,
            time: clock(record.timezoneId, _startMs),
            onEarlier: floorMs == null || _startMs > floorMs
                ? () => setStart(_startMs - _stepMs)
                : null,
            onLater: _startMs + _stepMs < _endMs
                ? () => setStart(_startMs + _stepMs)
                : null,
            onPickTime: () => pick(isEndEdge: false),
          ),
          EdgeStepper(
            half: true,
            edgeName: 'End',
            zone: zoneAbbreviationAt(record.endTimezoneId, _endMs),
            day: spansDays ? day.format(endWall) : null,
            time: clock(record.endTimezoneId, _endMs),
            onEarlier: _endMs - _stepMs > _startMs
                ? () => setEnd(_endMs - _stepMs)
                : null,
            // Under a minute from now there is nothing visible to add.
            onLater: nowMs - _endMs >= Duration.millisecondsPerMinute
                ? () => setEnd(_endMs + _stepMs)
                : null,
            onPickTime: () => pick(isEndEdge: true),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Semantics(
          liveRegion: true,
          child: Text(
            hint,
            style: TempoText.label.copyWith(
              color: TempoColors.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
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
              if (widget.times case final times?)
                ..._editHeader(times)
              else
                Semantics(
                  container: true,
                  label: '${widget.activityName}, ${widget.subtitle}',
                  excludeSemantics: true,
                  child: Row(
                    children: [
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: widget.activityColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          widget.activityName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TempoText.title.copyWith(
                            color: TempoColors.ink,
                            fontSize: 22,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        widget.subtitle,
                        style: TempoText.label.copyWith(
                          color: TempoColors.inkMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              const SheetOverline('With'),
              PeopleChips(
                comment: _comment,
                suggestions: widget.people,
                suggestReading: widget.suggestReading,
                onPeopleChanged: (names) => setState(
                  () => _tagIds = tagIdsWithContact(
                    _tagIds,
                    _contactId,
                    hasPeople: names.isNotEmpty,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _comment,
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
              if (widget.tags.isNotEmpty) ...[
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final tag in widget.tags)
                      SheetChip(
                        label: tag.name,
                        height: 32,
                        selected: _tagIds.contains(tag.id),
                        onTap: () => setState(() {
                          if (!_tagIds.remove(tag.id)) _tagIds.add(tag.id);
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: SheetOutlineButton(
                      label: 'Cancel',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _confirm,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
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
                        widget.confirmLabel,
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
      ),
    );
  }
}

/// People chips bound to a comment field.
///
/// A chip is selected while its name is written after the NameMarker in
/// [comment], so typing and tapping stay in step. Tapping rewrites that part
/// of the comment; "+ New name" adds a typed one. [onPeopleChanged] runs after
/// each tap with the People now named, so the caller can keep the Contact Tag
/// in step.
///
/// With [suggestReading] (the AutoAdvance reading for a first Person), a tap
/// that changes the first Person also refreshes the reading, but only while
/// it is empty or still the suggestion for the previous first Person.
class PeopleChips extends StatelessWidget {
  final TextEditingController comment;
  final List<String> suggestions;
  final ValueChanged<List<String>> onPeopleChanged;
  final String? Function(String? firstPerson)? suggestReading;

  /// When set, the chips stop at this many rows: unnamed suggestions drop
  /// from the end, while named People and "+ New name" always show.
  final int? maxRows;

  const PeopleChips({
    super.key,
    required this.comment,
    required this.suggestions,
    required this.onPeopleChanged,
    this.suggestReading,
    this.maxRows,
  });

  void _write(List<String> names) {
    var text = withPeople(comment.text, names);
    final suggest = suggestReading;
    final was = peopleIn(comment.text).firstOrNull;
    final now = names.firstOrNull;
    if (suggest != null && was?.toLowerCase() != now?.toLowerCase()) {
      text = withSuggestedReading(
        text,
        previous: suggest(was),
        next: suggest(now),
      );
    }
    comment.text = text;
    onPeopleChanged(names);
  }

  Future<void> _addNew(BuildContext context, List<String> selected) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NewNameDialog(),
    );
    if (name == null) return;
    final known = selected.any((s) => s.toLowerCase() == name.toLowerCase());
    if (!known) _write([...selected, name]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: comment,
      builder: (context, _) {
        final selected = peopleIn(comment.text);
        final selectedKeys = {for (final s in selected) s.toLowerCase()};
        final suggestionKeys = {for (final s in suggestions) s.toLowerCase()};
        final chips = [
          ...suggestions,
          for (final s in selected)
            if (!suggestionKeys.contains(s.toLowerCase())) s,
        ];
        final nameChips = [
          for (final name in chips)
            SheetChip(
              label: name,
              height: 32,
              selected: selectedKeys.contains(name.toLowerCase()),
              onTap: () => _write(
                selectedKeys.contains(name.toLowerCase())
                    ? [
                        for (final s in selected)
                          if (s.toLowerCase() != name.toLowerCase()) s,
                      ]
                    : [...selected, name],
              ),
            ),
        ];
        final newName = SheetChip(
          label: '+ New name',
          height: 32,
          selected: false,
          onTap: () => _addNew(context, selected),
        );
        final rows = maxRows;
        if (rows != null) {
          return CappedChipWrap(
            chips: nameChips,
            trailing: newName,
            maxRows: rows,
          );
        }
        return Wrap(spacing: 6, children: [...nameChips, newName]);
      },
    );
  }
}

/// Asks for one Person's name. Each word is capitalised, and the name must be
/// one or two words so it reads back the same from the comment.
class _NewNameDialog extends StatefulWidget {
  const _NewNameDialog();

  @override
  State<_NewNameDialog> createState() => _NewNameDialogState();
}

class _NewNameDialogState extends State<_NewNameDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .map((word) => word[0].toUpperCase() + word.substring(1))
        .join(' ');
    if (name.isEmpty) return;
    final read = peopleIn('w/ $name');
    if (read.length != 1 || read.first != name) {
      setState(() => _error = 'One or two words, letters only');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New name'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        onSubmitted: (_) => _submit(),
        cursorColor: TempoColors.ink,
        style: TempoText.body.copyWith(color: TempoColors.ink),
        decoration: InputDecoration(
          hintText: 'Name',
          hintStyle: TempoText.body.copyWith(color: TempoColors.inkFaint),
          errorText: _error,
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
