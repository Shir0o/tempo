import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/state/day_recorder.dart';
import '../../core/time/timezone_id.dart';
import '../../data/models/tag.dart';
import '../helpers/ui_helpers.dart';
import '../theme/tempo_theme.dart';

/// Strip track on a Night Card (the dark day header). Not in the shared theme.
const Color historyDarkTrack = Color(0xFF2A2A27);

/// Untracked paper inside History blocks and the edit sheet's swatch.
const Color historyHatch = Color(0x1F000000);

const TextStyle _gutterStyle = TextStyle(
  fontFamily: tempoFontFamily,
  fontSize: 12,
  fontWeight: FontWeight.w600,
  color: TempoColors.textMuted,
  fontFeatures: [FontFeature.tabularFigures()],
);

const TextStyle _blockNameStyle = TextStyle(
  fontFamily: tempoFontFamily,
  fontSize: 16,
  fontWeight: FontWeight.w700,
  color: TempoColors.ink,
);

const TextStyle _blockDurationStyle = TextStyle(
  fontFamily: tempoFontFamily,
  fontSize: 15,
  fontWeight: FontWeight.w600,
  color: TempoColors.ink,
  fontFeatures: [FontFeature.tabularFigures()],
);

const TextStyle _blockEndStyle = TextStyle(
  fontFamily: tempoFontFamily,
  fontSize: 11,
  fontWeight: FontWeight.w500,
  color: TempoColors.inkMuted,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Header card for one Day: title, meta and its 00–24 strip. Today sits on
/// Ledger Paper; earlier Days on a Night Card.
class HistoryDayCard extends StatelessWidget {
  final String title;
  final String meta;
  final bool isLive;
  final List<DayStripSpan> spans;
  final String semanticsLabel;

  const HistoryDayCard({
    super.key,
    required this.title,
    required this.meta,
    required this.isLive,
    required this.spans,
    required this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = isLive ? TempoColors.ink : Colors.white;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isLive ? TempoColors.panel : TempoColors.surface,
        borderRadius: BorderRadius.circular(TempoRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TempoText.title.copyWith(color: textColor),
                ),
              ),
              Text(
                meta,
                style: TempoText.label.copyWith(
                  color: isLive ? TempoColors.ink : TempoColors.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          HistoryDayStrip(
            spans: spans,
            trackColor: isLive ? TempoColors.paper : historyDarkTrack,
            markerColor: isLive ? TempoColors.ink : Colors.white,
            semanticsLabel: semanticsLabel,
          ),
        ],
      ),
    );
  }
}

/// The 00–24 strip with a screen-reader label for the Day and each span.
class HistoryDayStrip extends StatelessWidget {
  final List<DayStripSpan> spans;
  final Color trackColor;
  final Color markerColor;
  final String semanticsLabel;

  const HistoryDayStrip({
    super.key,
    required this.spans,
    required this.trackColor,
    required this.markerColor,
    required this.semanticsLabel,
  });

  static const double _height = 16;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: semanticsLabel,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return SizedBox(
            height: _height,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: DayStripPainter(
                      spans: spans,
                      trackColor: trackColor,
                      markerColor: markerColor,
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
                    height: _height,
                    child: Semantics(
                      container: true,
                      label: span.semanticsLabel,
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// One row of the two-column timeline: a 48px lived-zone time gutter and a
/// block beside it.
class HistoryTimelineRow extends StatelessWidget {
  final String time;
  final Widget block;

  const HistoryTimelineRow({
    super.key,
    required this.time,
    required this.block,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 48,
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    time,
                    style: _gutterStyle,
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: block),
        ],
      ),
    );
  }
}

/// A labeled Record: Activity colour, ink text, name left, duration right,
/// optional end time below it, optional note and both lived times when the
/// Record crosses zones, then a chip per tag.
class HistoryRecordBlock extends StatelessWidget {
  final String name;
  final Color color;

  /// The Activity's emoji, drawn before the name when it has one.
  final Widget? icon;
  final String duration;
  final String? endLabel;
  final String? zonedRange;
  final String note;
  final List<Tag> tags;
  final String semanticsLabel;
  final VoidCallback onTap;

  const HistoryRecordBlock({
    super.key,
    required this.name,
    required this.color,
    this.icon,
    required this.duration,
    this.endLabel,
    required this.zonedRange,
    required this.note,
    this.tags = const [],
    required this.semanticsLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final secondary = TempoText.label.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: TempoColors.ink,
    );
    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: true,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(TempoRadii.row),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (icon != null) ...[icon!, const SizedBox(width: 8)],
                      Expanded(
                        child: Text(
                          name,
                          style: _blockNameStyle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(duration, style: _blockDurationStyle),
                          if (endLabel != null)
                            Text(endLabel!, style: _blockEndStyle),
                        ],
                      ),
                    ],
                  ),
                  if (zonedRange != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      zonedRange!,
                      style: secondary.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  if (note.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      note,
                      style: secondary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [for (final tag in tags) _TagChip(tag: tag)],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tag on a Record block: a translucent ink pill with the tag's colour as
/// a small swatch. Display only; the block itself is the tap target.
class _TagChip extends StatelessWidget {
  final Tag tag;

  const _TagChip({required this.tag});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 22,
      padding: const EdgeInsets.only(left: 7, right: 9),
      decoration: BoxDecoration(
        color: TempoColors.ink.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(TempoRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: UiHelpers.parseHexColor(tag.colorHex),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            tag.name,
            style: TempoText.label.copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: TempoColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// An Untracked Record: hatched paper, "Untracked · 20m" and an ink
/// "What was it?" pill. The whole block opens labeling.
class HistoryUntrackedBlock extends StatelessWidget {
  final String duration;
  final String? endLabel;
  final String? zonedRange;
  final String note;
  final String semanticsLabel;
  final VoidCallback onTap;

  const HistoryUntrackedBlock({
    super.key,
    required this.duration,
    this.endLabel,
    required this.zonedRange,
    required this.note,
    required this.semanticsLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final secondary = TempoText.label.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: TempoColors.ink,
    );
    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: true,
      child: Material(
        color: TempoColors.panel,
        borderRadius: BorderRadius.circular(TempoRadii.row),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: CustomPaint(
            painter: const HatchPainter(color: historyHatch, spacing: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Untracked · $duration',
                            style: _blockNameStyle.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: TempoColors.ink,
                            borderRadius: BorderRadius.circular(
                              TempoRadii.pill,
                            ),
                          ),
                          child: Text(
                            'What was it?',
                            style: TempoText.label.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (endLabel != null)
                      Text(endLabel!, style: _blockEndStyle),
                    if (zonedRange != null)
                      Text(
                        zonedRange!,
                        style: secondary.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    if (note.isNotEmpty)
                      Text(
                        note,
                        style: secondary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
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
}

/// Today's open Untracked stretch: a Night block with a 2px lime outline and a
/// live timer.
class HistoryOpenLapBlock extends StatefulWidget {
  final DayRecorder dayRecorder;
  final String since;

  const HistoryOpenLapBlock({
    super.key,
    required this.dayRecorder,
    required this.since,
  });

  @override
  State<HistoryOpenLapBlock> createState() => _HistoryOpenLapBlockState();
}

class _HistoryOpenLapBlockState extends State<HistoryOpenLapBlock> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsedMs = widget.dayRecorder.currentElapsedMs;
    final duration = UiHelpers.formatMonospaceDuration(elapsedMs);
    final nameStyle = _blockNameStyle.copyWith(color: Colors.white);
    final durationStyle = _blockDurationStyle.copyWith(color: Colors.white);
    return Semantics(
      container: true,
      label:
          'Untracked since ${widget.since}, '
          '${UiHelpers.formatDurationHuman(elapsedMs)}',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: TempoColors.background,
          borderRadius: BorderRadius.circular(TempoRadii.row),
          border: Border.all(color: TempoColors.accent, width: 2),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScaler = MediaQuery.textScalerOf(context);
            double measure(String text, TextStyle style) {
              final painter = TextPainter(
                text: TextSpan(text: text, style: style),
                textDirection: Directionality.of(context),
                textScaler: textScaler,
                maxLines: 1,
              )..layout();
              final width = painter.width;
              painter.dispose();
              return width;
            }

            final singleLine =
                measure('Untracked', nameStyle) +
                    measure(duration, durationStyle) <=
                constraints.maxWidth - 12;
            if (!singleLine) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Untracked',
                    style: nameStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(duration, style: durationStyle),
                ],
              );
            }
            return Row(
              children: [
                Expanded(
                  child: Text(
                    'Untracked',
                    style: nameStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(duration, style: durationStyle),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Uppercase field label used inside the edit sheet.
class SheetOverline extends StatelessWidget {
  final String text;

  const SheetOverline(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: TempoText.overline.copyWith(color: TempoColors.inkMuted),
    );
  }
}

/// Insert Paper holding the edge rows stacked full width, with a hairline
/// between each. Every [EdgeStepper] row has the same fixed-width stepper
/// group, so the − buttons and the + buttons line up in columns.
///
/// With [sideBySide], the children sit next to each other as equal columns
/// (Start beside End) with a hairline between them; give each stepper
/// `half: true`.
class EdgeTimesCard extends StatelessWidget {
  final List<Widget> children;
  final bool sideBySide;

  const EdgeTimesCard({
    super.key,
    required this.children,
    this.sideBySide = false,
  });

  @override
  Widget build(BuildContext context) {
    final lineColor = TempoColors.ink.withValues(alpha: 0.18);
    final hairline = Container(height: 1, color: lineColor);
    return Container(
      padding: sideBySide
          ? const EdgeInsets.symmetric(horizontal: 6, vertical: 6)
          : const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: TempoColors.paper,
        borderRadius: BorderRadius.circular(TempoRadii.block),
      ),
      child: sideBySide
          ? Stack(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, child) in children.indexed)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: i > 0 ? 6 : 0,
                            right: i < children.length - 1 ? 6 : 0,
                          ),
                          child: child,
                        ),
                      ),
                  ],
                ),
                if (children.length == 2)
                  Positioned.fill(
                    child: Center(child: Container(width: 1, color: lineColor)),
                  ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0) hairline,
                  child,
                ],
              ],
            ),
    );
  }
}

/// "Add inside"'s time: the host Record as a bar cut around the new piece,
/// and a card in the new piece's colour pointing up at it, so the From and To
/// in [child] read as the new piece's own.
class InsideTimeCard extends StatelessWidget {
  final int beforeMs;
  final int insideMs;
  final int afterMs;
  final Color hostColor;
  final Color insideColor;
  final String heading;
  final Widget child;

  const InsideTimeCard({
    super.key,
    required this.beforeMs,
    required this.insideMs,
    required this.afterMs,
    required this.hostColor,
    required this.insideColor,
    required this.heading,
    required this.child,
  });

  static const _outline = BorderSide(color: TempoColors.ink, width: 2);

  Widget _segment(int ms, Color color, {bool inside = false}) => Expanded(
    flex: math.max(1, ms ~/ 1000),
    child: Container(
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(TempoRadii.row),
        border: inside ? const Border.fromBorderSide(_outline) : null,
      ),
      child: Text(
        UiHelpers.formatDurationHuman(ms),
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: TempoText.label.copyWith(
          color: TempoColors.onActivityColor(color),
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final onInside = TempoColors.onActivityColor(insideColor);
    final headingStyle = TempoText.title.copyWith(
      color: onInside,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // The new piece's middle along the bar, kept clear of the card's corners.
    final middle = (beforeMs + insideMs / 2) / (beforeMs + insideMs + afterMs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (beforeMs > 0) ...[
              _segment(beforeMs, hostColor),
              const SizedBox(width: 2),
            ],
            _segment(insideMs, insideColor, inside: true),
            if (afterMs > 0) ...[
              const SizedBox(width: 2),
              _segment(afterMs, hostColor),
            ],
          ],
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final center = (middle * width).clamp(32.0, width - 32);
            return Padding(
              padding: EdgeInsets.only(left: center - 10),
              child: const Align(
                alignment: Alignment.centerLeft,
                child: CustomPaint(
                  size: Size(20, 10),
                  painter: _NotchPainter(),
                ),
              ),
            );
          },
        ),
        Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: insideColor,
            borderRadius: BorderRadius.circular(TempoRadii.card),
            border: const Border.fromBorderSide(_outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text(heading, style: headingStyle)),
                    const SizedBox(width: 8),
                    Text(
                      UiHelpers.formatDurationHuman(insideMs),
                      style: headingStyle,
                    ),
                  ],
                ),
              ),
              child,
            ],
          ),
        ),
      ],
    );
  }
}

/// The ink triangle joining [InsideTimeCard]'s card to the piece above it.
class _NotchPainter extends CustomPainter {
  const _NotchPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()..color = TempoColors.ink,
    );
  }

  @override
  bool shouldRepaint(covariant _NotchPainter oldDelegate) => false;
}

/// Asks for a wall-clock time in [zone] for one edge of [startMs]–[endMs], on
/// that edge's date, and returns its instant, or null when dismissed. A time
/// that falls on the wrong side of the other edge is read as the neighbouring
/// Day, so "22:00 → 02:00" works without a date field.
Future<int?> pickEdgeTime(
  BuildContext context, {
  required String zone,
  required int startMs,
  required int endMs,
  required bool isEndEdge,
}) async {
  final currentMs = isEndEdge ? endMs : startMs;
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
  final instant = epochMsFromWallClock(wall, zone, referenceEpochMs: currentMs);
  if (isEndEdge && instant <= startMs) {
    wall = wall.add(const Duration(days: 1));
  } else if (!isEndEdge && instant >= endMs) {
    wall = wall.subtract(const Duration(days: 1));
  } else {
    return instant;
  }
  return epochMsFromWallClock(wall, zone, referenceEpochMs: currentMs);
}

/// One edge row inside [EdgeTimesCard]: the edge name (and Day when the
/// Record spans days) over its zone on the left, then − time + at a fixed
/// width on the right.
class EdgeStepper extends StatelessWidget {
  final String edgeName;
  final String zone;

  /// Set when the Record spans days, so each edge names its own Day.
  final String? day;
  final String time;
  final VoidCallback? onEarlier;
  final VoidCallback? onLater;
  final VoidCallback? onPickTime;

  /// Opens the time zone picker for this edge. When set, the zone becomes
  /// the button.
  final VoidCallback? onPickZone;

  /// Lays the edge out as one column of a side-by-side [EdgeTimesCard]:
  /// the name and zone on one line, then − time +. Where the column is too
  /// narrow for all three, − and + move under the time.
  final bool half;

  const EdgeStepper({
    super.key,
    this.half = false,
    required this.edgeName,
    required this.zone,
    this.day,
    required this.time,
    required this.onEarlier,
    required this.onLater,
    required this.onPickTime,
    this.onPickZone,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPickTime != null;
    final overline = day == null ? edgeName : '$edgeName · $day';
    final zoneText = Text(
      zone,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TempoText.label.copyWith(
        fontSize: 12,
        color: TempoColors.inkMuted,
      ),
    );
    final overlineText = Text(
      overline.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TempoText.overline.copyWith(color: TempoColors.inkMuted),
    );
    final Widget zoneWidget = onPickZone == null
        ? zoneText
        : Semantics(
            button: true,
            label:
                '$edgeName · $zone'
                '${day == null ? '' : ' · $day'}'
                ', change $edgeName time zone',
            excludeSemantics: true,
            child: InkWell(
              onTap: onPickZone,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: zoneText),
                    const Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 18,
                      color: TempoColors.inkMuted,
                    ),
                  ],
                ),
              ),
            ),
          );
    final earlier = _CircleStep(
      icon: Icons.remove_rounded,
      semanticsLabel: '$edgeName 5 minutes earlier',
      onTap: onEarlier,
    );
    final later = _CircleStep(
      icon: Icons.add_rounded,
      semanticsLabel: '$edgeName 5 minutes later',
      onTap: onLater,
    );
    Widget timeButton({double? width}) => Semantics(
      button: enabled,
      label: '$edgeName $time, choose a time',
      excludeSemantics: true,
      child: InkWell(
        onTap: onPickTime,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: width,
          height: 48,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                time,
                style: TempoText.numeral.copyWith(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.8,
                  color: enabled ? TempoColors.ink : TempoColors.inkFaint,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (half) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              children: [
                Flexible(child: overlineText),
                const SizedBox(width: 6),
                Flexible(child: zoneWidget),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              // − time + on one line needs room for a readable time.
              if (constraints.maxWidth >= 48 * 2 + 72) {
                return Row(
                  children: [
                    earlier,
                    Expanded(child: timeButton()),
                    later,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  timeButton(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [earlier, later],
                  ),
                ],
              );
            },
          ),
        ],
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [overlineText, zoneWidget],
            ),
          ),
          const SizedBox(width: 8),
          earlier,
          const SizedBox(width: 6),
          timeButton(width: 96),
          const SizedBox(width: 6),
          later,
        ],
      ),
    );
  }
}

/// A 44dp ringed − or + in a 48dp hit box.
class _CircleStep extends StatelessWidget {
  final IconData icon;
  final String semanticsLabel;
  final VoidCallback? onTap;

  const _CircleStep({
    required this.icon,
    required this.semanticsLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = onTap == null ? TempoColors.inkFaint : TempoColors.ink;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: semanticsLabel,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: color, width: 2),
              ),
              child: Icon(icon, size: 20, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// The live length of the Record being edited, shown beside its Day in the
/// edit sheet's header: how far it moved from the saved Record ("+15m"),
/// then the length itself in tabular figures. It takes only the width it
/// needs.
class DurationReadout extends StatelessWidget {
  final String duration;
  final int deltaMs;

  const DurationReadout({
    super.key,
    required this.duration,
    required this.deltaMs,
  });

  @override
  Widget build(BuildContext context) {
    final delta = deltaMs == 0
        ? null
        : '${deltaMs > 0 ? '+' : '−'}'
              '${UiHelpers.formatDurationHuman(deltaMs.abs())}';
    return Semantics(
      container: true,
      liveRegion: true,
      label: delta == null
          ? 'Duration $duration'
          : 'Duration $duration, $delta from saved',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (delta != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: TempoColors.ink.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(TempoRadii.pill),
              ),
              child: Text(
                delta,
                style: TempoText.label.copyWith(
                  fontSize: 12,
                  color: TempoColors.inkMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(
            duration,
            style: TempoText.numeral.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
              color: TempoColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// A selectable pill: ink fill and white text when selected, Insert Paper
/// otherwise, with an optional colour swatch or leading icon. The tap target
/// is 48dp tall.
class SheetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color? swatch;
  final Widget? leading;
  final VoidCallback onTap;

  /// Press and hold; given the chip's own context, to place a menu by it.
  final void Function(BuildContext chip)? onLongPress;
  final double height;

  const SheetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.swatch,
    this.leading,
    this.height = 36,
  });

  /// The chip's drawn width at [textScaler], measured as if selected (the
  /// bolder of its two weights) so a later tap never makes it wider.
  double estimateWidth(TextScaler textScaler) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: TempoText.label.copyWith(
          fontSize: height >= 36 ? 14 : 13,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    var left = 12.0;
    if (leading != null) {
      left = 8.0 + 20 + 8;
    } else if (swatch != null) {
      left = 10.0 + 12 + 8;
    }
    final width = left + painter.width + 14;
    painter.dispose();
    return width.ceilToDouble() + 1;
  }

  @override
  Widget build(BuildContext context) {
    final hold = onLongPress;
    final onHold = hold == null
        ? null
        : () {
            Feedback.forLongPress(context);
            hold(context);
          };
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onHold,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onHold,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 48,
          child: Center(
            widthFactor: 1,
            child: Container(
              height: height,
              padding: EdgeInsets.only(
                left: swatch == null && leading == null
                    ? 12
                    : leading == null
                    ? 10
                    : 8,
                right: 14,
              ),
              decoration: BoxDecoration(
                color: selected ? TempoColors.ink : TempoColors.paper,
                borderRadius: BorderRadius.circular(TempoRadii.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(width: 8),
                  ] else if (swatch != null) ...[
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: swatch,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TempoText.label.copyWith(
                        fontSize: height >= 36 ? 14 : 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: selected ? Colors.white : TempoColors.ink,
                      ),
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
}

/// [SheetChip]s in a [Wrap] that stops at [maxRows] rows. When they don't
/// all fit, unselected chips go from the end first, so a selected chip always
/// shows. Then [more], told how many went, takes the last place; without
/// [more], [trailing] stays last.
class CappedChipWrap extends StatelessWidget {
  final List<SheetChip> chips;
  final SheetChip? trailing;
  final SheetChip Function(int hidden)? more;
  final int maxRows;

  static const double _spacing = 6;

  const CappedChipWrap({
    super.key,
    required this.chips,
    this.trailing,
    this.more,
    this.maxRows = 2,
  });

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        double widthOf(SheetChip chip) {
          return math.min(chip.estimateWidth(textScaler), maxWidth);
        }

        bool fits(Iterable<double> widths) {
          var rows = 1;
          double? x;
          for (final width in widths) {
            if (x == null) {
              x = width;
            } else if (x + _spacing + width <= maxWidth) {
              x += _spacing + width;
            } else {
              rows++;
              x = width;
            }
          }
          return rows <= maxRows;
        }

        final widths = [for (final chip in chips) widthOf(chip)];
        final shown = [for (var i = 0; i < chips.length; i++) i];
        SheetChip? last = trailing;
        bool fitsWith(SheetChip? end) {
          final shownWidths = [for (final i in shown) widths[i]];
          return fits([...shownWidths, if (end != null) widthOf(end)]);
        }

        if (!fitsWith(trailing)) {
          while (true) {
            if (more != null) last = more!(chips.length - shown.length);
            if (shown.length < chips.length && fitsWith(last)) break;
            final drop = shown.lastIndexWhere((i) => !chips[i].selected);
            if (drop < 0) {
              // Every chip left is selected: show them all, over the cap.
              if (shown.length == chips.length) last = trailing;
              break;
            }
            shown.removeAt(drop);
          }
          if (more != null && shown.length < chips.length) {
            last = more!(chips.length - shown.length);
          }
        }
        return Wrap(
          spacing: _spacing,
          children: [for (final i in shown) chips[i], ?last],
        );
      },
    );
  }
}

/// Outline pill on paper: 2px ink border, 44px visual, 48dp target.
class SheetOutlineButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const SheetOutlineButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final color = onPressed == null ? TempoColors.inkFaint : TempoColors.ink;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.padded,
        foregroundColor: TempoColors.ink,
        disabledForegroundColor: TempoColors.inkFaint,
        side: BorderSide(color: color, width: 2),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: tempoFontFamily,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}
