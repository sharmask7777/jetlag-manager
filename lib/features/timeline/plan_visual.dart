import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/features/timeline/display_tz.dart';
import 'package:material_ui/material_ui.dart';

/// Visual day-bar plan palette (Timeshifter-style, design §3).
///
/// Dark-mode adjustment (documented choice): the same hues are kept, but
/// with reduced alpha so the bars blend into dark surfaces instead of
/// glaring against them; AVOID additionally keeps its diagonal hatch so it
/// stays distinguishable without relying on color alone.
const Color planSeekColor = Color(0xFFF2B705);
const Color planAvoidColor = Color(0xFF8A93A6);
const Color planSleepColor = Color(0xFF26356E);
const Color planNapColor = Color(0xFF7FA3C8);

/// Brown used for the caffeine overlay icons.
const Color planCaffeineColor = Color(0xFF6F4E37);

/// Human-readable label for a persisted `action_type` value.
String planActionLabel(String actionType) {
  return switch (actionType) {
    'SEEK_LIGHT' => 'Seek light',
    'AVOID_LIGHT' => 'Avoid light',
    'SLEEP' => 'Sleep',
    'NAP' => 'Nap',
    'NEUTRAL' => 'Neutral',
    'MELATONIN' => 'Melatonin',
    'CAFFEINE_OK' => 'Caffeine OK',
    'CAFFEINE_CUTOFF' => 'Caffeine cutoff',
    _ => actionType,
  };
}

/// Large glyph per action type (Now view + plan markers).
IconData planActionIcon(String actionType) {
  return switch (actionType) {
    'SEEK_LIGHT' => Icons.wb_sunny,
    'AVOID_LIGHT' => Icons.block,
    'SLEEP' => Icons.nightlight_round,
    'NAP' => Icons.bed,
    'MELATONIN' => Icons.medication,
    'CAFFEINE_OK' => Icons.coffee,
    'CAFFEINE_CUTOFF' => Icons.coffee_outlined,
    _ => Icons.schedule,
  };
}

/// Bar/card fill for [actionType]. Light mode uses the solid palette
/// consts; dark mode applies the alpha adjustment documented at the top
/// of this file. NEUTRAL (and unknown types) stay transparent — the
/// outline carries them.
Color planActionColor(String actionType, Brightness brightness) {
  final base = switch (actionType) {
    'SEEK_LIGHT' => planSeekColor,
    'AVOID_LIGHT' => planAvoidColor,
    'SLEEP' => planSleepColor,
    'NAP' => planNapColor,
    _ => Colors.transparent,
  };
  if (brightness != Brightness.dark || base == Colors.transparent) {
    return base;
  }
  return base.withValues(alpha: 0.85);
}

/// Readable foreground (icon/text) on top of [actionType]'s fill: white on
/// the deep-blue sleep fill, near-black on the bright fills.
Color planActionOnColor(String actionType, Brightness brightness) {
  return switch (actionType) {
    'SLEEP' => Colors.white,
    _ =>
      brightness == Brightness.dark && actionType == 'AVOID_LIGHT'
          ? Colors.white
          : const Color(0xFF1D1B16),
  };
}

/// Diagonal hatch stripes over the AVOID fill, so avoid-light is
/// distinguishable in grayscale/dark mode without relying on color.
final class AvoidHatchPainter extends CustomPainter {
  const new({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    const spacing = 8.0;
    for (var x = -size.height; x < size.width; x += spacing) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), paint);
    }
  }

  @override
  bool shouldRepaint(AvoidHatchPainter oldDelegate) => oldDelegate.color != color;
}

/// Slash over the caffeine-cutoff coffee glyph.
final class CoffeeSlashPainter extends CustomPainter {
  const new({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset.zero, Offset(size.width, size.height), paint);
  }

  @override
  bool shouldRepaint(CoffeeSlashPainter oldDelegate) => oldDelegate.color != color;
}

/// Horizontal extent for one segment portion: a normal `[startX, endX]`
/// span, or — for a projected-inverted span (westbound AUTO warp,
/// design §5a.2) — a 2dp-wide clamp at `max(startX, previousEndX)`,
/// kept inside the track.
({double left, double width}) clampSegmentExtent({
  required double startX,
  required double endX,
  required double previousEndX,
  required double trackWidth,
}) {
  if (endX > startX) {
    return (left: startX, width: endX - startX);
  }
  var left = math.max(startX, previousEndX);
  final maxLeft = trackWidth - 2;
  if (maxLeft >= 0 && left > maxLeft) {
    left = maxLeft;
  }
  return (left: left, width: 2);
}

bool _isMarkerBlock(ActionBlock block) {
  return block.actionType == 'MELATONIN' ||
      block.actionType == 'CAFFEINE_OK' ||
      block.actionType == 'CAFFEINE_CUTOFF';
}

bool _isFlightContext(ActionBlock block) {
  return block.contextEnv == 'IN_FLIGHT' || block.contextEnv == 'TAKEOFF_LANDING';
}

/// One day-clipped piece of a primary block, in projected minutes-of-day.
final class _Portion {
  const new({
    required this.block,
    required this.startMin,
    required this.endMin,
    required this.containsStart,
  });

  final ActionBlock block;
  final double startMin;
  final double endMin;

  /// True on the portion holding the block's actual (projected) start.
  final bool containsStart;
}

/// Portions of [block] clipped to projected day bounds. Edges are
/// projected per-instant (AUTO interpolation included); an inverted
/// projection collapses to a single zero-width portion on the start day,
/// which the renderer clamps via [clampSegmentExtent].
List<({String dayKey, _Portion portion})> _portionsForBlock(
  ActionBlock block,
  DisplayTzMode mode,
  List<LegSpan> legs,
) {
  final start = displayDateTime(block.startUtcMs, mode, legs);
  final end = displayDateTime(block.endUtcMs, mode, legs);
  final startMin = displayMinutesOfDay(start);
  if (!end.isAfter(start)) {
    // Inverted projection (westbound AUTO warp): keep the end as absolute
    // minutes relative to the START day's projected midnight — negative
    // when the projected end falls on the previous day — so the renderer
    // clamp (2dp at max(startX, previousEndX)) fires for date-crossing
    // inversions too, not only same-day ones (§5a.2).
    final startDayStart = DateTime.utc(start.year, start.month, start.day);
    final endMinFromStartDay =
        end.difference(startDayStart).inMilliseconds / Duration.millisecondsPerMinute;
    return [
      (
        dayKey: formatDisplayDateKey(start),
        portion: _Portion(
          block: block,
          startMin: startMin,
          endMin: endMinFromStartDay,
          containsStart: true,
        ),
      ),
    ];
  }
  final startDay = DateTime.utc(start.year, start.month, start.day);
  final endDay = DateTime.utc(end.year, end.month, end.day);
  final dayCount = endDay.difference(startDay).inDays;
  final portions = <({String dayKey, _Portion portion})>[];
  for (var i = 0; i <= dayCount; i++) {
    final portionStart = i == 0 ? startMin : 0.0;
    final portionEnd = i == dayCount ? displayMinutesOfDay(end) : 1440.0;
    if (portionEnd <= portionStart) {
      continue;
    }
    final day = startDay.add(Duration(days: i));
    portions.add((
      dayKey: formatDisplayDateKey(day),
      portion: _Portion(
        block: block,
        startMin: portionStart,
        endMin: portionEnd,
        containsStart: i == 0,
      ),
    ));
  }
  return portions;
}

/// One rendered day row's data: its portions and overlay markers.
final class _DayData {
  const new({required this.key, required this.date, required this.portions, required this.markers});

  final String key;
  final DateTime date;
  final List<_Portion> portions;
  final List<ActionBlock> markers;
}

const List<String> _weekdayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _monthLabels = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _dayLabel(DateTime date, DisplayTzMode mode) {
  final weekday = _weekdayLabels[date.weekday - 1];
  final month = _monthLabels[date.month - 1];
  return '$weekday ${date.day} $month · ${mode.dbValue}';
}

List<_DayData> _buildDays(List<ActionBlock> blocks, DisplayTzMode mode, List<LegSpan> legs) {
  final portionsByDay = <String, List<_Portion>>{};
  final markersByDay = <String, List<ActionBlock>>{};
  for (final block in blocks) {
    if (_isMarkerBlock(block)) {
      final key = formatDisplayDateKey(displayDateTime(block.startUtcMs, mode, legs));
      markersByDay.putIfAbsent(key, () => []).add(block);
    } else if (block.priority == 1) {
      for (final entry in _portionsForBlock(block, mode, legs)) {
        portionsByDay.putIfAbsent(entry.dayKey, () => []).add(entry.portion);
      }
    }
  }
  final keys = {...portionsByDay.keys, ...markersByDay.keys}.toList()..sort();
  return [
    for (final key in keys)
      _DayData(
        key: key,
        date: DateTime.utc(
          int.parse(key.substring(0, 4)),
          int.parse(key.substring(5, 7)),
          int.parse(key.substring(8, 10)),
        ),
        portions: (portionsByDay[key] ?? const [])
          ..sort((a, b) {
            final byStart = a.startMin.compareTo(b.startMin);
            return byStart != 0 ? byStart : a.block.id.compareTo(b.block.id);
          }),
        markers: markersByDay[key] ?? const [],
      ),
  ];
}

/// Timeshifter-style visual day-bar plan (design §3): one 24 h row per
/// projected local day, priority-1 segments clipped to day bounds,
/// priority-2 overlay markers (caffeine/melatonin), a flight glyph at
/// flight-context segment starts, and a now-line with past-dim on the
/// today row. Refreshes once a minute from the injected
/// [nowUtcMsProvider] clock while mounted.
class PlanVisual extends ConsumerStatefulWidget {
  const new({
    required this.blocks,
    required this.mode,
    required this.legs,
    required this.nowUtcMs,
    required this.onTapBlock,
    this.shrinkWrap = false,
    super.key,
  });

  final List<ActionBlock> blocks;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final int nowUtcMs;
  final void Function(ActionBlock) onTapBlock;

  /// Shrink-wraps the internal list so an outer scroll view can own
  /// scrolling (used by the timeline screen, which scrolls NowView +
  /// plan together); standalone use scrolls internally.
  final bool shrinkWrap;

  @override
  ConsumerState<PlanVisual> createState() => _PlanVisualState();
}

class _PlanVisualState extends ConsumerState<PlanVisual> {
  late int _nowMs;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _nowMs = widget.nowUtcMs;
    _timer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) {
        setState(() => _nowMs = ref.read(nowUtcMsProvider)());
      }
    });
  }

  @override
  void didUpdateWidget(covariant PlanVisual oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nowUtcMs != widget.nowUtcMs) {
      _nowMs = widget.nowUtcMs;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final days = _buildDays(widget.blocks, widget.mode, widget.legs);
    final nowDate = displayDateTime(_nowMs, widget.mode, widget.legs);
    final nowKey = formatDisplayDateKey(nowDate);
    final nowMinutes = displayMinutesOfDay(nowDate);
    return Semantics(
      identifier: 'plan_visual_grid',
      child: ListView(
        shrinkWrap: widget.shrinkWrap,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          for (final day in days)
            _DaySection(
              day: day,
              zoneLabel: _dayLabel(day.date, widget.mode),
              nowMinutes: day.key == nowKey ? nowMinutes : null,
              mode: widget.mode,
              legs: widget.legs,
              onTapBlock: widget.onTapBlock,
            ),
          const _PlanLegend(),
        ],
      ),
    );
  }
}

class _DaySection extends StatelessWidget {
  const new({
    required this.day,
    required this.zoneLabel,
    required this.nowMinutes,
    required this.mode,
    required this.legs,
    required this.onTapBlock,
  });

  final _DayData day;
  final String zoneLabel;
  final double? nowMinutes;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final void Function(ActionBlock) onTapBlock;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Semantics(
        identifier: 'plan_visual_day_${day.key}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(zoneLabel, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            LayoutBuilder(
              builder: (context, constraints) => _DayTrack(
                day: day,
                trackWidth: constraints.maxWidth,
                nowMinutes: nowMinutes,
                mode: mode,
                legs: legs,
                onTapBlock: onTapBlock,
              ),
            ),
            const _HourTicks(),
          ],
        ),
      ),
    );
  }
}

class _HourTicks extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    const ticks = ['00', '06', '12', '18', '24'];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return SizedBox(
          height: 16,
          child: Stack(
            children: [
              for (var i = 0; i < ticks.length; i++)
                Positioned(
                  left: math.min(width * i / 4, width - 20),
                  width: 20,
                  child: Text(
                    ticks[i],
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DayTrack extends StatelessWidget {
  const new({
    required this.day,
    required this.trackWidth,
    required this.nowMinutes,
    required this.mode,
    required this.legs,
    required this.onTapBlock,
  });

  final _DayData day;
  final double trackWidth;
  final double? nowMinutes;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final void Function(ActionBlock) onTapBlock;

  double _xFor(double minutes) => minutes / 1440 * trackWidth;

  List<Widget> _segmentWidgets(BuildContext context) {
    final widgets = <Widget>[];
    var previousEndX = 0.0;
    for (final portion in day.portions) {
      final extent = clampSegmentExtent(
        startX: _xFor(portion.startMin),
        endX: _xFor(portion.endMin),
        previousEndX: previousEndX,
        trackWidth: trackWidth,
      );
      widgets.add(
        Positioned(
          left: extent.left,
          top: 12,
          width: extent.width,
          height: 32,
          child: _Segment(
            block: portion.block,
            mode: mode,
            legs: legs,
            onTap: () => onTapBlock(portion.block),
          ),
        ),
      );
      previousEndX = math.max(previousEndX, extent.left + extent.width);
    }
    return widgets;
  }

  List<Widget> _flightWidgets(BuildContext context) {
    return [
      for (final portion in day.portions)
        if (portion.containsStart && _isFlightContext(portion.block))
          Positioned(
            left: math.min(_xFor(portion.startMin), math.max(0, trackWidth - 20)),
            top: 0,
            width: 20,
            height: 20,
            child: Icon(
              Icons.flight,
              size: 16,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
    ];
  }

  List<Widget> _markerWidgets(BuildContext context) {
    return [
      for (final marker in day.markers)
        Positioned(
          left: math.min(
            math.max(
              _xFor(displayMinutesOfDay(displayDateTime(marker.startUtcMs, mode, legs))) - 12,
              0,
            ),
            math.max(0, trackWidth - 24),
          ),
          top: 16,
          width: 24,
          height: 24,
          child: _Marker(block: marker, mode: mode, legs: legs, onTap: () => onTapBlock(marker)),
        ),
    ];
  }

  List<Widget> _overlayWidgets(BuildContext context) {
    final minutes = nowMinutes;
    if (minutes == null) {
      return const [];
    }
    final scheme = Theme.of(context).colorScheme;
    final nowX = _xFor(minutes);
    return [
      Positioned(
        left: 0,
        top: 12,
        width: nowX,
        height: 32,
        child: Semantics(
          identifier: 'plan_past_dim',
          child: Container(color: scheme.scrim.withValues(alpha: 0.25)),
        ),
      ),
      Positioned(
        left: nowX - 1,
        top: 0,
        width: 2,
        height: 56,
        child: Semantics(
          identifier: 'plan_now_line',
          child: Container(decoration: BoxDecoration(color: scheme.error)),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 56,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 12,
            height: 32,
            child: Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
          ..._segmentWidgets(context),
          ..._overlayWidgets(context),
          ..._flightWidgets(context),
          ..._markerWidgets(context),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const new({required this.block, required this.mode, required this.legs, required this.onTap});

  final ActionBlock block;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final VoidCallback onTap;

  String get _label {
    final start = formatDisplayTimeOfDay(displayDateTime(block.startUtcMs, mode, legs));
    final end = formatDisplayTimeOfDay(displayDateTime(block.endUtcMs, mode, legs));
    return '${planActionLabel(block.actionType)} $start–$end';
  }

  Widget _fill(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    if (block.actionType == 'AVOID_LIGHT') {
      final hatchColor = brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.55)
          : Colors.black.withValues(alpha: 0.35);
      return Stack(
        children: [
          Positioned.fill(child: Container(color: planActionColor(block.actionType, brightness))),
          Positioned.fill(
            child: CustomPaint(painter: AvoidHatchPainter(color: hatchColor)),
          ),
        ],
      );
    }
    if (block.actionType == 'NEUTRAL') {
      return Container(
        decoration: BoxDecoration(
          color: Colors.transparent,
          border: Border.all(color: theme.colorScheme.outline),
          borderRadius: BorderRadius.circular(4),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: planActionColor(block.actionType, brightness),
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      identifier: 'plan_segment_${block.id}',
      label: _label,
      button: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: ClipRRect(borderRadius: BorderRadius.circular(4), child: _fill(context)),
      ),
    );
  }
}

class _Marker extends StatelessWidget {
  const new({required this.block, required this.mode, required this.legs, required this.onTap});

  final ActionBlock block;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final VoidCallback onTap;

  String get _label {
    final at = formatDisplayTimeOfDay(displayDateTime(block.startUtcMs, mode, legs));
    return '${planActionLabel(block.actionType)} ${block.id} $at';
  }

  Widget _icon(BuildContext context) {
    return switch (block.actionType) {
      'CAFFEINE_OK' => const Icon(Icons.coffee, color: planCaffeineColor),
      'CAFFEINE_CUTOFF' => Stack(
        children: [
          const Icon(Icons.coffee_outlined, color: planCaffeineColor),
          CustomPaint(
            painter: CoffeeSlashPainter(color: Theme.of(context).colorScheme.error),
            size: const Size(24, 24),
          ),
        ],
      ),
      _ => Icon(Icons.medication, color: Theme.of(context).colorScheme.primary),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      identifier: 'plan_marker_${block.id}',
      label: _label,
      button: true,
      onTap: onTap,
      child: GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: _icon(context)),
    );
  }
}

class _PlanLegend extends StatelessWidget {
  const new();

  Widget _chip(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 4),
        Text(label),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Semantics(
      identifier: 'plan_visual_legend',
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            _chip(planActionColor('SEEK_LIGHT', brightness), 'Seek light'),
            _chip(planActionColor('AVOID_LIGHT', brightness), 'Avoid light'),
            _chip(planActionColor('SLEEP', brightness), 'Sleep'),
            _chip(planActionColor('NAP', brightness), 'Nap'),
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.coffee, size: 16, color: planCaffeineColor),
                SizedBox(width: 4),
                Text('Caffeine'),
              ],
            ),
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [Icon(Icons.medication, size: 16), SizedBox(width: 4), Text('Melatonin')],
            ),
          ],
        ),
      ),
    );
  }
}
