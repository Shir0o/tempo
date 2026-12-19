import 'package:material_ui/material_ui.dart';

import '../../data/models/models.dart';
import '../activity_icon.dart';
import '../helpers/ui_helpers.dart';
import '../theme/tempo_theme.dart';
import 'history_widgets.dart';

/// Opens the Change Activity picker over the edit sheet and returns the
/// Activity picked, or null when dismissed. Nothing is applied here: the edit
/// sheet stages the pick until Save.
Future<Activity?> showActivityPicker(
  BuildContext context, {
  required List<Activity> activities,
  required List<Category> categories,
  required List<Activity> suggestions,
  required String? currentId,
  required String subtitle,
  required String aroundLabel,
}) {
  return showModalBottomSheet<Activity>(
    context: context,
    isScrollControlled: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.92,
      child: _ActivityPicker(
        activities: activities,
        categories: categories,
        suggestions: suggestions,
        currentId: currentId,
        subtitle: subtitle,
        aroundLabel: aroundLabel,
      ),
    ),
  );
}

class _ActivityPicker extends StatefulWidget {
  final List<Activity> activities;
  final List<Category> categories;
  final List<Activity> suggestions;
  final String? currentId;
  final String subtitle;
  final String aroundLabel;

  const _ActivityPicker({
    required this.activities,
    required this.categories,
    required this.suggestions,
    required this.currentId,
    required this.subtitle,
    required this.aroundLabel,
  });

  @override
  State<_ActivityPicker> createState() => _ActivityPickerState();
}

class _ActivityPickerState extends State<_ActivityPicker> {
  String _query = '';

  /// Activities grouped under their Category in the Categories' own order,
  /// A–Z inside each; uncategorised ones last under "Other".
  List<(String?, List<Activity>)> _groups() {
    final q = _query.trim().toLowerCase();
    final shown =
        widget.activities
            .where((a) => q.isEmpty || a.name.toLowerCase().contains(q))
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
    final known = {for (final c in widget.categories) c.id};
    final groups = <(String?, List<Activity>)>[
      for (final c in widget.categories)
        (c.name, shown.where((a) => a.categoryId == c.id).toList()),
    ];
    final other = shown.where((a) => !known.contains(a.categoryId)).toList();
    groups.add((groups.any((g) => g.$2.isNotEmpty) ? 'Other' : null, other));
    return groups.where((g) => g.$2.isNotEmpty).toList();
  }

  void _pick(Activity a) => Navigator.of(context).pop(a);

  @override
  Widget build(BuildContext context) {
    final groups = _groups();
    final searching = _query.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    color: TempoColors.ink,
                    icon: const Icon(Icons.chevron_left_rounded, size: 28),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Change Activity',
                          style: TempoText.title.copyWith(
                            fontSize: 22,
                            color: TempoColors.ink,
                          ),
                        ),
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
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TextField(
                autofocus: true,
                cursorColor: TempoColors.ink,
                textInputAction: TextInputAction.search,
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: (_) {
                  if (groups.length == 1 && groups.first.$2.length == 1) {
                    _pick(groups.first.$2.first);
                  }
                },
                style: TempoText.body.copyWith(
                  fontSize: 16,
                  color: TempoColors.ink,
                ),
                decoration: InputDecoration(
                  hintText: 'Search ${widget.activities.length} Activities',
                  hintStyle: TempoText.body.copyWith(
                    fontSize: 16,
                    color: TempoColors.inkFaint,
                  ),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: TempoColors.ink,
                  ),
                  filled: true,
                  fillColor: TempoColors.paper,
                  contentPadding: const EdgeInsets.all(14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(TempoRadii.row),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(TempoRadii.row),
                    borderSide: const BorderSide(
                      color: TempoColors.ink,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                children: [
                  if (!searching && widget.suggestions.isNotEmpty) ...[
                    SheetOverline(widget.aroundLabel),
                    const SizedBox(height: 8),
                    _SuggestionRow(
                      suggestions: widget.suggestions,
                      currentId: widget.currentId,
                      onPick: _pick,
                    ),
                    const SizedBox(height: 16),
                  ],
                  for (final (name, items) in groups) ...[
                    if (name != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text.rich(
                          TextSpan(
                            text: name.toUpperCase(),
                            children: [
                              TextSpan(
                                text: '  ${items.length}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: TempoColors.ink.withValues(alpha: 0.6),
                                ),
                              ),
                            ],
                          ),
                          style: TempoText.overline.copyWith(
                            color: TempoColors.inkMuted,
                          ),
                        ),
                      ),
                    _ActivityGrid(
                      items: items,
                      currentId: widget.currentId,
                      onPick: _pick,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (groups.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: Text(
                        'No Activity called “${_query.trim()}”. '
                        'Add it in Activities.',
                        style: TempoText.body.copyWith(
                          color: TempoColors.inkMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Around" row: up to three tiles in equal thirds.
class _SuggestionRow extends StatelessWidget {
  final List<Activity> suggestions;
  final String? currentId;
  final ValueChanged<Activity> onPick;

  const _SuggestionRow({
    required this.suggestions,
    required this.currentId,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Three tiles, 8 apart, 10 padding inside each.
        final textWidth = (constraints.maxWidth - 16) / 3 - 20;
        final fontSize = _fitWordsFontSize(
          [for (final a in suggestions) a.name],
          textWidth,
          MediaQuery.textScalerOf(context),
        );
        // Tiles share the tallest one's height and grow with the text size.
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, a) in suggestions.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _SuggestionTile(
                    a,
                    () => onPick(a),
                    current: a.id == currentId,
                    fontSize: fontSize,
                  ),
                ),
              ],
              for (var i = suggestions.length; i < 3; i++) ...[
                const SizedBox(width: 8),
                const Expanded(child: SizedBox()),
              ],
            ],
          ),
        );
      },
    );
  }
}

const _suggestionNameStyle = TextStyle(
  fontFamily: tempoFontFamily,
  fontSize: 14,
  fontWeight: FontWeight.w700,
);

/// The tile name's font size, shrunk just enough that the longest word of any
/// name fits [width] on one line, so names wrap between words and never
/// inside one ("Coordinati / on").
double _fitWordsFontSize(
  List<String> names,
  double width,
  TextScaler textScaler,
) {
  final words = [
    for (final name in names) ...name.split(' ').where((w) => w.isNotEmpty),
  ];
  double widest(double fontSize) {
    var max = 0.0;
    for (final word in words) {
      final painter = TextPainter(
        text: TextSpan(
          text: word,
          style: _suggestionNameStyle.copyWith(fontSize: fontSize),
        ),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      if (painter.width > max) max = painter.width;
      painter.dispose();
    }
    return max;
  }

  // Never below 8 on screen, however long the word.
  final floor = 8 / textScaler.scale(14) * 14;
  var size = _suggestionNameStyle.fontSize!;
  while (size - 0.5 >= floor && widest(size) > width - 1) {
    size -= 0.5;
  }
  return size;
}

class _SuggestionTile extends StatelessWidget {
  final Activity activity;
  final VoidCallback onTap;
  final bool current;
  final double fontSize;

  const _SuggestionTile(
    this.activity,
    this.onTap, {
    required this.current,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: current,
      label: current ? '${activity.name}, current' : activity.name,
      excludeSemantics: true,
      child: Material(
        color: UiHelpers.parseHexColor(activity.colorHex),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TempoRadii.block),
          side: _ring(current),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(TempoRadii.block),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 76),
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ActivityIcon.glyph(activity, size: 18),
                const SizedBox(height: 6),
                Text(
                  activity.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _suggestionNameStyle.copyWith(
                    fontSize: fontSize,
                    color: TempoColors.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

BorderSide _ring(bool current) =>
    BorderSide(color: current ? TempoColors.ink : Colors.transparent, width: 3);

/// Two-column grid of colour tiles; a lone tile in the last row stays half
/// width.
class _ActivityGrid extends StatelessWidget {
  final List<Activity> items;
  final String? currentId;
  final ValueChanged<Activity> onPick;

  const _ActivityGrid({
    required this.items,
    required this.currentId,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < items.length; i += 2)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = i; j < i + 2; j++) ...[
                    if (j > i) const SizedBox(width: 8),
                    Expanded(
                      child: j < items.length
                          ? _ActivityTile(
                              activity: items[j],
                              current: items[j].id == currentId,
                              onTap: () => onPick(items[j]),
                            )
                          : const SizedBox(),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ActivityTile extends StatelessWidget {
  final Activity activity;
  final bool current;
  final VoidCallback onTap;

  const _ActivityTile({
    required this.activity,
    required this.current,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = UiHelpers.parseHexColor(activity.colorHex);
    final fg = TempoColors.onActivityColor(bg);
    final radius = BorderRadius.circular(16);
    return Semantics(
      button: true,
      selected: current,
      label: current ? '${activity.name}, current' : activity.name,
      excludeSemantics: true,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: _ring(current),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (ActivityIcon.has(activity)) ...[
                  ActivityIcon.glyph(activity, size: 18),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    activity.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: tempoFontFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
                if (current)
                  const Icon(Icons.check_rounded, color: TempoColors.ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
