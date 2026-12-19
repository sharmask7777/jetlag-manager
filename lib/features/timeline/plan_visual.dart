import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/features/timeline/display_tz.dart';
import 'package:material_ui/material_ui.dart';

/// Visual timeline palette (Timeshifter-style, design §3).
///
/// Dark-mode adjustment (documented choice): the same hues are kept, but
/// with reduced alpha so the bars blend into dark surfaces instead of
/// glaring against them; AVOID additionally keeps its diagonal hatch so it
/// stays distinguishable without relying on color alone.
const Color planSeekColor = Color(0xFFF2B705);
const Color planAvoidColor = Color(0xFF8A93A6);
const Color planSleepColor = Color(0xFF26356E);
const Color planNapColor = Color(0xFF7FA3C8);

/// Brown used for the caffeine overlay zone and icons.
const Color planCaffeineColor = Color(0xFF6F4E37);

const double _hoursPerDay = 24;
const double _minutesPerDay = 1440;
const double _hourHeight = 48;
const double _dayTrackHeight = _hoursPerDay * _hourHeight; // 1152 dp
const double _dayHeaderHeight = 32;
const double _dayBottomSpacing = 16;
const double _gutterWidth = 52;
const double _colGap = 6;
const double _melatoninZoneHeight = 36;

/// Human-readable label for a persisted `action_type` value.
String planActionLabel(String actionType, {bool lightRestricted = false}) {
  return switch (actionType) {
    'SEEK_LIGHT' => lightRestricted ? 'Capped light only' : 'Seek light',
    'AVOID_LIGHT' => 'Avoid light',
    'SLEEP' => 'Sleep',
    'NAP' => 'Nap',
    'NEUTRAL' => 'Neutral',
    'MELATONIN' => 'Melatonin',
    'CAFFEINE_OK' => 'Caffeine OK',
    'CAFFEINE_CUTOFF' => 'Caffeine cutoff',
    'PEAK_FATIGUE' => 'Peak fatigue',
    _ => actionType,
  };
}

/// Human-readable label for a persisted `context_env` value; unknown values
/// fall back to the raw value (same honesty rule as [planActionLabel]).
String planContextLabel(String contextEnv) => switch (contextEnv) {
  'GROUND_DAY' => 'On the ground',
  'GROUND_NIGHT' => 'On the ground · night',
  'IN_FLIGHT' => 'In flight',
  'TAKEOFF_LANDING' => 'Takeoff/landing',
  'AIRPORT_TRANSIT' => 'At the airport',
  _ => contextEnv,
};

/// True only for strictly zero-length blocks (point markers), so they never
/// render a bogus `start → start` range. Deliberately narrower than
/// `_isMarkerBlock`, which also covers interval blocks whose spans matter.
bool isPointBlock(ActionBlock block) => block.startUtcMs == block.endUtcMs;

/// Large glyph per action type (Now view + plan bars).
IconData planActionIcon(String actionType) {
  return switch (actionType) {
    'SEEK_LIGHT' => Icons.wb_sunny,
    'AVOID_LIGHT' => Icons.block,
    'SLEEP' => Icons.nightlight_round,
    'NAP' => Icons.bed,
    'MELATONIN' => Icons.medication,
    'CAFFEINE_OK' => Icons.coffee,
    'CAFFEINE_CUTOFF' => Icons.coffee_outlined,
    'PEAK_FATIGUE' => Icons.warning_amber_rounded,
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
    'PEAK_FATIGUE' => const Color(0xFFD32F2F),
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
    'SLEEP' || 'PEAK_FATIGUE' => Colors.white,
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

/// Horizontal extent helper retained for compatibility with pure unit tests.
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

/// Vertical extent for one segment portion: a normal `[startY, endY]`
/// span, or — for a projected-inverted span (westbound AUTO warp,
/// design §5a.2) — a 2dp-tall clamp at `max(startY, previousEndY)`,
/// kept inside the day track.
({double top, double height}) clampVerticalSegmentExtent({
  required double startY,
  required double endY,
  required double previousEndY,
  required double trackHeight,
}) {
  if (endY > startY) {
    return (top: startY, height: endY - startY);
  }
  var top = math.max(startY, previousEndY);
  final maxTop = trackHeight - 2;
  if (maxTop >= 0 && top > maxTop) {
    top = maxTop;
  }
  return (top: top, height: 2);
}

bool _isMarkerBlock(ActionBlock block) {
  return block.actionType == 'MELATONIN' ||
      block.actionType == 'CAFFEINE_OK' ||
      block.actionType == 'CAFFEINE_CUTOFF' ||
      block.actionType == 'PEAK_FATIGUE';
}

bool _isFlightContext(ActionBlock block) {
  return block.contextEnv == 'IN_FLIGHT' || block.contextEnv == 'TAKEOFF_LANDING';
}

/// One day-clipped piece of an interval block, in projected minutes-of-day.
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
/// projection collapses to a single zero-height portion on the start day,
/// which the renderer clamps via [clampVerticalSegmentExtent].
List<({String dayKey, _Portion portion})> _portionsForBlock(
  ActionBlock block,
  DisplayTzMode mode,
  List<LegSpan> legs,
) {
  final start = displayDateTime(block.startUtcMs, mode, legs);
  final end = displayDateTime(block.endUtcMs, mode, legs);
  final startMin = displayMinutesOfDay(start);
  if (!end.isAfter(start)) {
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
    final portionEnd = i == dayCount ? displayMinutesOfDay(end) : _minutesPerDay;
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

/// One rendered vertical day section's data: primary bars, avoid-light
/// bars, caffeine intervals, and point markers.
final class _DayData {
  const new({
    required this.key,
    required this.date,
    required this.primaryPortions,
    required this.avoidPortions,
    required this.caffeinePortions,
    required this.markers,
  });

  final String key;
  final DateTime date;
  final List<_Portion> primaryPortions;
  final List<_Portion> avoidPortions;
  final List<_Portion> caffeinePortions;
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
  return '$weekday ${date.day} $month · ${mode.shortLabel}';
}

int _comparePortions(_Portion a, _Portion b) {
  final byStart = a.startMin.compareTo(b.startMin);
  return byStart != 0 ? byStart : a.block.id.compareTo(b.block.id);
}

List<_Portion> _sortedPortions(List<_Portion>? list) {
  if (list == null || list.isEmpty) {
    return const [];
  }
  return [...list]..sort(_comparePortions);
}

void _addPortions(
  Map<String, List<_Portion>> target,
  ActionBlock block,
  DisplayTzMode mode,
  List<LegSpan> legs,
) {
  for (final entry in _portionsForBlock(block, mode, legs)) {
    target.putIfAbsent(entry.dayKey, () => []).add(entry.portion);
  }
}

List<_DayData> _buildDays(List<ActionBlock> blocks, DisplayTzMode mode, List<LegSpan> legs) {
  final primaryByDay = <String, List<_Portion>>{};
  final avoidByDay = <String, List<_Portion>>{};
  final caffeineByDay = <String, List<_Portion>>{};
  final markersByDay = <String, List<ActionBlock>>{};
  for (final block in blocks) {
    if (block.actionType == 'CAFFEINE_OK') {
      _addPortions(caffeineByDay, block, mode, legs);
    } else if (_isMarkerBlock(block)) {
      final key = formatDisplayDateKey(displayDateTime(block.startUtcMs, mode, legs));
      markersByDay.putIfAbsent(key, () => []).add(block);
    } else if (block.priority == 1) {
      final target = block.actionType == 'AVOID_LIGHT' ? avoidByDay : primaryByDay;
      _addPortions(target, block, mode, legs);
    }
  }
  final keys = {
    ...primaryByDay.keys,
    ...avoidByDay.keys,
    ...caffeineByDay.keys,
    ...markersByDay.keys,
  }.toList()..sort();
  return [
    for (final key in keys)
      _DayData(
        key: key,
        date: DateTime.utc(
          int.parse(key.substring(0, 4)),
          int.parse(key.substring(5, 7)),
          int.parse(key.substring(8, 10)),
        ),
        primaryPortions: _sortedPortions(primaryByDay[key]),
        avoidPortions: _sortedPortions(avoidByDay[key]),
        caffeinePortions: _sortedPortions(caffeineByDay[key]),
        markers: markersByDay[key] ?? const [],
      ),
  ];
}

/// Timeshifter-style vertical composable timeline: one 24 h vertical track
/// per projected local day, parallel columns for primary activity (sun/moon),
/// avoid-light, caffeine zones, and melatonin ideal-time pills to the right,
/// with a horizontal now-line that auto-scrolls into view on load.
class PlanVisual extends ConsumerStatefulWidget {
  const new({
    required this.blocks,
    required this.mode,
    required this.legs,
    required this.nowUtcMs,
    required this.onTapBlock,
    this.shrinkWrap = false,
    this.lightRestricted = false,
    super.key,
  });

  final List<ActionBlock> blocks;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final int nowUtcMs;
  final void Function(ActionBlock) onTapBlock;
  final bool lightRestricted;

  /// When true, disables internal scrolling for embedding inside an outer
  /// scroll view; standalone and TimelineScreen Visual mode keep false so
  /// this widget owns scrolling and auto-scrolls to the current time.
  final bool shrinkWrap;

  @override
  ConsumerState<PlanVisual> createState() => _PlanVisualState();
}

class _PlanVisualState extends ConsumerState<PlanVisual> {
  late int _nowMs;
  Timer? _timer;
  final ScrollController _scrollController = ScrollController();
  bool _didAutoScroll = false;

  @override
  void initState() {
    super.initState();
    _nowMs = widget.nowUtcMs;
    _timer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) {
        setState(() => _nowMs = ref.read(nowUtcMsProvider)());
      }
    });
    _scheduleAutoScroll();
  }

  @override
  void didUpdateWidget(covariant PlanVisual oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nowUtcMs != widget.nowUtcMs) {
      _nowMs = widget.nowUtcMs;
    }
    if ((oldWidget.blocks.isEmpty && widget.blocks.isNotEmpty) || oldWidget.mode != widget.mode) {
      _didAutoScroll = false;
      _scheduleAutoScroll();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _scheduleAutoScroll() {
    if (widget.shrinkWrap || widget.blocks.isEmpty || _didAutoScroll) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients || _didAutoScroll) {
        return;
      }
      _didAutoScroll = true;
      final days = _buildDays(widget.blocks, widget.mode, widget.legs);
      if (days.isEmpty) {
        return;
      }
      final nowDate = displayDateTime(_nowMs, widget.mode, widget.legs);
      final nowKey = formatDisplayDateKey(nowDate);
      final nowMinutes = displayMinutesOfDay(nowDate);
      final maxScroll = _scrollController.position.maxScrollExtent;
      final viewport = _scrollController.position.viewportDimension;
      const dayStride = _dayHeaderHeight + _dayTrackHeight + _dayBottomSpacing;

      final dayIndex = days.indexWhere((d) => d.key == nowKey);
      final double rawTarget;
      if (dayIndex >= 0) {
        final nowY = nowMinutes / _minutesPerDay * _dayTrackHeight;
        final absNowY = 8 + dayIndex * dayStride + _dayHeaderHeight + nowY;
        rawTarget = absNowY - viewport * 0.25;
      } else if (nowKey.compareTo(days.first.key) < 0) {
        rawTarget = 0;
      } else {
        rawTarget = maxScroll;
      }
      _scrollController.jumpTo(rawTarget.clamp(0.0, maxScroll));
    });
  }

  @override
  Widget build(BuildContext context) {
    final days = _buildDays(widget.blocks, widget.mode, widget.legs);
    final nowDate = displayDateTime(_nowMs, widget.mode, widget.legs);
    final nowKey = formatDisplayDateKey(nowDate);
    final nowMinutes = displayMinutesOfDay(nowDate);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final day in days)
          _DaySection(
            day: day,
            zoneLabel: _dayLabel(day.date, widget.mode),
            nowMinutes: day.key == nowKey ? nowMinutes : null,
            mode: widget.mode,
            legs: widget.legs,
            onTapBlock: widget.onTapBlock,
            lightRestricted: widget.lightRestricted,
          ),
        _PlanLegend(lightRestricted: widget.lightRestricted),
      ],
    );
    return Semantics(
      identifier: 'plan_visual_grid',
      child: widget.shrinkWrap
          ? Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), child: content)
          : SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: content,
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
    this.lightRestricted = false,
  });

  final _DayData day;
  final String zoneLabel;
  final double? nowMinutes;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final void Function(ActionBlock) onTapBlock;
  final bool lightRestricted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: _dayBottomSpacing),
      child: Semantics(
        identifier: 'plan_visual_day_${day.key}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _dayHeaderHeight,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  zoneLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) => _VerticalDayTrack(
                day: day,
                trackWidth: constraints.maxWidth,
                nowMinutes: nowMinutes,
                mode: mode,
                legs: legs,
                onTapBlock: onTapBlock,
                lightRestricted: lightRestricted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Column geometry computed from total available track width.
final class _ColumnLayout {
  const new({
    required this.primaryLeft,
    required this.primaryWidth,
    required this.avoidLeft,
    required this.avoidWidth,
    required this.caffeineLeft,
    required this.caffeineWidth,
    required this.melatoninLeft,
    required this.melatoninWidth,
  });

  final double primaryLeft;
  final double primaryWidth;
  final double avoidLeft;
  final double avoidWidth;
  final double caffeineLeft;
  final double caffeineWidth;
  final double melatoninLeft;
  final double melatoninWidth;
}

_ColumnLayout _computeColumnLayout(double trackWidth) {
  final usable = math.max(0, trackWidth - _gutterWidth - 3 * _colGap);
  final primaryW = usable * 0.37;
  final avoidW = usable * 0.21;
  final caffeineW = usable * 0.21;
  final melatoninW = usable * 0.21;
  const primaryL = _gutterWidth;
  final avoidL = primaryL + primaryW + _colGap;
  final caffeineL = avoidL + avoidW + _colGap;
  final melatoninL = caffeineL + caffeineW + _colGap;
  return _ColumnLayout(
    primaryLeft: primaryL,
    primaryWidth: primaryW,
    avoidLeft: avoidL,
    avoidWidth: avoidW,
    caffeineLeft: caffeineL,
    caffeineWidth: caffeineW,
    melatoninLeft: melatoninL,
    melatoninWidth: melatoninW,
  );
}

class _VerticalDayTrack extends StatelessWidget {
  const new({
    required this.day,
    required this.trackWidth,
    required this.nowMinutes,
    required this.mode,
    required this.legs,
    required this.onTapBlock,
    this.lightRestricted = false,
  });

  final _DayData day;
  final double trackWidth;
  final double? nowMinutes;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final void Function(ActionBlock) onTapBlock;
  final bool lightRestricted;

  double _yFor(double minutes) => minutes / _minutesPerDay * _dayTrackHeight;

  List<Widget> _hourGridWidgets(BuildContext context) {
    final theme = Theme.of(context);
    final dividerColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.45);
    final widgets = <Widget>[];
    for (var h = 0; h <= 24; h += 3) {
      final y = (h / _hoursPerDay * _dayTrackHeight).clamp(0.0, _dayTrackHeight);
      final label = h.toString().padLeft(2, '0');
      final labelTop = h == 24 ? _dayTrackHeight - 14 : math.max<double>(0, y - 7);
      widgets
        ..add(
          Positioned(
            left: 0,
            top: labelTop,
            width: _gutterWidth - 8,
            child: Text(
              label,
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        )
        ..add(
          Positioned(
            left: _gutterWidth,
            right: 0,
            top: y,
            height: 1,
            child: Container(color: dividerColor),
          ),
        );
    }
    return widgets;
  }

  List<Widget> _portionColumnWidgets({
    required List<_Portion> portions,
    required double left,
    required double width,
    required Widget Function(_Portion portion, double barHeight, double hitHeight) builder,
    double minTouch = 24,
  }) {
    // Painted extents first: each hit box is computed against its neighbors.
    final extents = <({double top, double height})>[];
    var previousEndY = 0.0;
    for (final portion in portions) {
      final extent = clampVerticalSegmentExtent(
        startY: _yFor(portion.startMin),
        endY: _yFor(portion.endMin),
        previousEndY: previousEndY,
        trackHeight: _dayTrackHeight,
      );
      extents.add(extent);
      previousEndY = math.max(previousEndY, extent.top + extent.height);
    }
    final widgets = <Widget>[];
    for (var i = 0; i < portions.length; i++) {
      final extent = extents[i];
      final paintedBottom = extent.top + extent.height;
      // Thin portions keep their painted height but get a >=minTouch
      // interactive extent centered on the paint where space allows. The
      // extent is clamped to the track and to the shared midpoint of the
      // gap to each painted neighbor (UI-11), so an enlarged hit box never
      // covers a neighboring portion and steals its taps.
      final prevBottom = i == 0 ? 0.0 : extents[i - 1].top + extents[i - 1].height;
      final nextTop = i == extents.length - 1 ? _dayTrackHeight : extents[i + 1].top;
      final allowedTop = i == 0 ? 0.0 : math.min(extent.top, (prevBottom + extent.top) / 2);
      final allowedBottom = i == extents.length - 1
          ? _dayTrackHeight
          : math.max(paintedBottom, (paintedBottom + nextTop) / 2);
      final hitHeight = math.min(math.max(extent.height, minTouch), allowedBottom - allowedTop);
      final hitTop = (extent.top + extent.height / 2 - hitHeight / 2).clamp(
        allowedTop,
        allowedBottom - hitHeight,
      );
      widgets.add(
        Positioned(
          left: left,
          top: hitTop,
          width: width,
          height: hitHeight,
          child: builder(portions[i], extent.height, hitHeight),
        ),
      );
    }
    return widgets;
  }

  List<Widget> _flightWidgets(BuildContext context, _ColumnLayout cols) {
    return [
      for (final portion in [...day.primaryPortions, ...day.avoidPortions])
        if (portion.containsStart && _isFlightContext(portion.block))
          Positioned(
            left: cols.primaryLeft + math.max(0, cols.primaryWidth - 20),
            top: math.min(_yFor(portion.startMin) + 2, math.max(0, _dayTrackHeight - 20)),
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

  List<Widget> _markerWidgets(BuildContext context, _ColumnLayout cols) {
    final widgets = <Widget>[];
    for (final marker in day.markers) {
      final min = displayMinutesOfDay(displayDateTime(marker.startUtcMs, mode, legs));
      final y = _yFor(min);
      if (marker.actionType == 'CAFFEINE_CUTOFF') {
        final top = (y - 12).clamp(0.0, _dayTrackHeight - 24);
        widgets.add(
          Positioned(
            left: cols.caffeineLeft,
            top: top,
            width: cols.caffeineWidth,
            height: 24,
            child: _CutoffMarker(
              block: marker,
              mode: mode,
              legs: legs,
              onTap: () => onTapBlock(marker),
            ),
          ),
        );
      } else if (marker.actionType == 'MELATONIN') {
        final top = (y - _melatoninZoneHeight / 2).clamp(
          0.0,
          _dayTrackHeight - _melatoninZoneHeight,
        );
        widgets.add(
          Positioned(
            left: cols.melatoninLeft,
            top: top,
            width: cols.melatoninWidth,
            height: _melatoninZoneHeight,
            child: _MelatoninZone(
              block: marker,
              mode: mode,
              legs: legs,
              onTap: () => onTapBlock(marker),
            ),
          ),
        );
      } else if (marker.actionType == 'PEAK_FATIGUE') {
        final top = y.clamp(0.0, _dayTrackHeight - 24);
        widgets.add(
          Positioned(
            left: cols.primaryLeft,
            top: top,
            width: cols.primaryWidth,
            height: 24,
            child: Semantics(
              identifier: 'peak_fatigue_${marker.id}',
              button: true,
              label: 'Peak fatigue — avoid driving',
              child: GestureDetector(
                onTap: () => onTapBlock(marker),
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFD32F2F),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Peak fatigue — avoid driving',
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }
    return widgets;
  }

  List<Widget> _overlayWidgets(BuildContext context) {
    final minutes = nowMinutes;
    if (minutes == null) {
      return const [];
    }
    final scheme = Theme.of(context).colorScheme;
    final nowY = _yFor(minutes);
    return [
      Positioned(
        left: _gutterWidth,
        right: 0,
        top: 0,
        height: nowY,
        child: Semantics(
          identifier: 'plan_past_dim',
          child: Container(color: scheme.scrim.withValues(alpha: 0.25)),
        ),
      ),
      Positioned(
        left: _gutterWidth,
        right: 0,
        top: (nowY - 1).clamp(0.0, _dayTrackHeight - 2),
        height: 2,
        child: Semantics(
          identifier: 'plan_now_line',
          child: Container(decoration: BoxDecoration(color: scheme.error)),
        ),
      ),
      Positioned(
        left: 2,
        top: (nowY - 9).clamp(0.0, _dayTrackHeight - 18),
        width: _gutterWidth - 6,
        height: 18,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(color: scheme.error, borderRadius: BorderRadius.circular(4)),
          child: Text(
            'NOW',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: scheme.onError, fontSize: 9, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cols = _computeColumnLayout(trackWidth);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      identifier: 'plan_visual_track_${day.key}',
      child: SizedBox(
        height: _dayTrackHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: _gutterWidth,
              right: 0,
              top: 0,
              bottom: 0,
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
            ..._hourGridWidgets(context),
            ..._portionColumnWidgets(
              portions: day.primaryPortions,
              left: cols.primaryLeft,
              width: cols.primaryWidth,
              builder: (p, barHeight, hitHeight) => _Segment(
                block: p.block,
                mode: mode,
                legs: legs,
                barHeight: barHeight,
                hitHeight: hitHeight,
                lightRestricted: lightRestricted,
                onTap: () => onTapBlock(p.block),
              ),
            ),
            ..._portionColumnWidgets(
              portions: day.avoidPortions,
              left: cols.avoidLeft,
              width: cols.avoidWidth,
              builder: (p, barHeight, hitHeight) => _Segment(
                block: p.block,
                mode: mode,
                legs: legs,
                barHeight: barHeight,
                hitHeight: hitHeight,
                lightRestricted: lightRestricted,
                onTap: () => onTapBlock(p.block),
              ),
            ),
            ..._portionColumnWidgets(
              portions: day.caffeinePortions,
              left: cols.caffeineLeft,
              width: cols.caffeineWidth,
              builder: (p, barHeight, hitHeight) => _CaffeineZone(
                block: p.block,
                mode: mode,
                legs: legs,
                barHeight: barHeight,
                hitHeight: hitHeight,
                onTap: () => onTapBlock(p.block),
              ),
            ),
            ..._overlayWidgets(context),
            ..._flightWidgets(context, cols),
            ..._markerWidgets(context, cols),
          ],
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const new({
    required this.block,
    required this.mode,
    required this.legs,
    required this.barHeight,
    required this.hitHeight,
    required this.onTap,
    this.lightRestricted = false,
  });

  final ActionBlock block;
  final DisplayTzMode mode;
  final List<LegSpan> legs;

  /// Height of the painted bar (its true extent).
  final double barHeight;

  /// Height of the interactive area: at least 24dp for thin portions.
  final double hitHeight;
  final VoidCallback onTap;
  final bool lightRestricted;

  String get _label {
    final start = formatDisplayTimeOfDay(displayDateTime(block.startUtcMs, mode, legs));
    final end = formatDisplayTimeOfDay(displayDateTime(block.endUtcMs, mode, legs));
    return '${planActionLabel(block.actionType, lightRestricted: lightRestricted)} $start–$end';
  }

  Widget _contentOverlay(BuildContext context, Color onColor) {
    if (barHeight < 24) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: barHeight < 30 ? 2 : 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(planActionIcon(block.actionType), size: 14, color: onColor),
              if (barHeight >= 30) ...[
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    planActionLabel(block.actionType, lightRestricted: lightRestricted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: onColor, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _fill(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final onColor = planActionOnColor(block.actionType, brightness);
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
          _contentOverlay(context, onColor),
        ],
      );
    }
    if (block.actionType == 'NEUTRAL') {
      return Container(
        decoration: BoxDecoration(
          color: Colors.transparent,
          border: Border.all(color: theme.colorScheme.outline),
          borderRadius: BorderRadius.circular(6),
        ),
        child: _contentOverlay(context, theme.colorScheme.onSurfaceVariant),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: planActionColor(block.actionType, brightness),
        borderRadius: BorderRadius.circular(6),
      ),
      child: _contentOverlay(context, onColor),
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
        child: SizedBox(
          height: hitHeight,
          child: Align(
            child: SizedBox(
              height: barHeight,
              width: double.infinity,
              child: ClipRRect(borderRadius: BorderRadius.circular(6), child: _fill(context)),
            ),
          ),
        ),
      ),
    );
  }
}

class _CaffeineZone extends StatelessWidget {
  const new({
    required this.block,
    required this.mode,
    required this.legs,
    required this.barHeight,
    required this.hitHeight,
    required this.onTap,
  });

  final ActionBlock block;
  final DisplayTzMode mode;
  final List<LegSpan> legs;

  /// Height of the painted zone (its true extent).
  final double barHeight;

  /// Height of the interactive area: at least 24dp for thin zones.
  final double hitHeight;
  final VoidCallback onTap;

  String get _label {
    final at = formatDisplayTimeOfDay(displayDateTime(block.startUtcMs, mode, legs));
    return '${planActionLabel(block.actionType)} ${block.id} $at';
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      identifier: 'plan_marker_${block.id}',
      label: _label,
      button: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: hitHeight,
          child: Align(
            child: SizedBox(
              height: barHeight,
              width: double.infinity,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                decoration: BoxDecoration(
                  color: planCaffeineColor.withValues(alpha: 0.16),
                  border: Border.all(color: planCaffeineColor, width: 1.5),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: barHeight < 24
                    ? const SizedBox.shrink()
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.coffee, size: 14, color: planCaffeineColor),
                          if (barHeight >= 34) ...[
                            const SizedBox(width: 2),
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'Caf OK',
                                  maxLines: 1,
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: planCaffeineColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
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

class _CutoffMarker extends StatelessWidget {
  const new({required this.block, required this.mode, required this.legs, required this.onTap});

  final ActionBlock block;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final VoidCallback onTap;

  String get _label {
    final at = formatDisplayTimeOfDay(displayDateTime(block.startUtcMs, mode, legs));
    return '${planActionLabel(block.actionType)} ${block.id} $at';
  }

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Semantics(
      identifier: 'plan_marker_${block.id}',
      label: _label,
      button: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: Stack(
                children: [
                  const Icon(Icons.coffee_outlined, size: 18, color: planCaffeineColor),
                  CustomPaint(
                    painter: CoffeeSlashPainter(color: errorColor),
                    size: const Size(18, 18),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 2),
            Expanded(child: Container(height: 2, color: errorColor)),
          ],
        ),
      ),
    );
  }
}

class _MelatoninZone extends StatelessWidget {
  const new({required this.block, required this.mode, required this.legs, required this.onTap});

  final ActionBlock block;
  final DisplayTzMode mode;
  final List<LegSpan> legs;
  final VoidCallback onTap;

  String get _label {
    final at = formatDisplayTimeOfDay(displayDateTime(block.startUtcMs, mode, legs));
    return '${planActionLabel(block.actionType)} ${block.id} $at';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dose = block.doseMgMin;
    final text = dose != null ? '${dose.toStringAsFixed(1)}mg' : 'Mel';
    return Semantics(
      identifier: 'plan_marker_${block.id}',
      label: _label,
      button: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withValues(alpha: 0.9),
            border: Border.all(color: scheme.primary, width: 1.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(Icons.medication, size: 14, color: scheme.primary),
              const SizedBox(width: 2),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    text,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanLegend extends StatelessWidget {
  const new({this.lightRestricted = false});

  final bool lightRestricted;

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
            _chip(
              planActionColor('SEEK_LIGHT', brightness),
              planActionLabel('SEEK_LIGHT', lightRestricted: lightRestricted),
            ),
            _chip(planActionColor('AVOID_LIGHT', brightness), 'Avoid light'),
            _chip(planActionColor('SLEEP', brightness), 'Sleep'),
            _chip(planActionColor('NAP', brightness), 'Nap'),
            _chip(planActionColor('PEAK_FATIGUE', brightness), 'Peak fatigue'),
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
