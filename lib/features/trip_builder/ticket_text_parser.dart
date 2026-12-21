/// Deterministic, offline multi-leg flight-ticket parser (Task 5).
///
/// Pure Dart: takes raw on-device OCR text, an [AirportRepository] used to
/// validate every candidate IATA code, and an injected `now` clock. Returns
/// one [ParsedLegCandidate] per route pair, top-to-bottom, with every guessed
/// value marked in [ParsedLegCandidate.inferredFields] so the review sheet
/// can ask the user to confirm it. Nothing here throws on malformed OCR text.
library;

import 'package:jetlag_manager/data/repositories/airport_repository.dart';

/// Fields the parser had to infer or could only weakly associate. The review
/// sheet surfaces these as "needs review" badges.
enum InferredField { depYear, arrYear, arrDateOffset, carrierOrFlight, route }

/// One extracted flight leg. Wall strings are `YYYY-MM-DDTHH:mm` or null when
/// the OCR text did not provide enough date/time detail to fill them.
final class ParsedLegCandidate {
  const new({
    this.carrierIata,
    this.flightNumber,
    this.originIata,
    this.destIata,
    this.depLocalWall,
    this.arrLocalWall,
    this.inferredFields = const {},
    this.sourceSnippet,
  });

  final String? carrierIata;
  final String? flightNumber;
  final String? originIata;
  final String? destIata;
  final String? depLocalWall;
  final String? arrLocalWall;
  final Set<InferredField> inferredFields;
  final String? sourceSnippet;

  @override
  String toString() =>
      'ParsedLegCandidate($originIata-$destIata, $carrierIata$flightNumber, '
      '$depLocalWall -> $arrLocalWall, inferred: $inferredFields)';
}

/// Maximum content-line distance between a route line and its flight header
/// that still counts as a confident association. A block with exactly one
/// header inside this distance does not set [InferredField.carrierOrFlight];
/// multiple headers or a more distant header do.
const int _maxHeaderDistance = 2;

/// Extra guard on top of database validation for common boarding-pass noise
/// words that happen to be 3 letters and are not real IATA codes. The
/// database lookup remains the primary filter; never list a live airport
/// code here (e.g. CAN, FOR are valid airports and must parse).
const Set<String> _routeNoiseWords = {
  'THE',
  'AND',
  'ARE',
  'NOT',
  'YOU',
  'ALL',
  'ANY',
  'DEP',
  'ARR',
  'PNR',
  'BAG',
  'UTC',
  'GMT',
  'MON',
  'TUE',
  'WED',
  'THU',
  'FRI',
  'SUN',
  'FLT',
  'TKT',
  'ETK',
  'SEQ',
  'GTE',
  'TER',
  'VIA',
  'PAX',
  'ECO',
};

/// Structural words that precede a location/seat code such as `Gate B12`,
/// `Seat A12` or `Terminal C3`. They prevent the 2-char + digits header
/// pattern from treating those codes as airline designators. Real airline
/// codes (AS, AT, AM, NO, TO, IT, PM, ...) are never rejected by word list.
const Set<String> _structuralPrefixWords = {
  'gate',
  'seat',
  'zone',
  'terminal',
  'term',
  'class',
  'room',
  'desk',
  'counter',
  'bay',
  'row',
  'concourse',
  'cabin',
  'coach',
  'platform',
  'belt',
  'carousel',
  'boarding',
  'board',
  'group',
  'area',
  'section',
  'level',
  'floor',
  'exit',
  'door',
  'window',
  'aisle',
};

/// Words allowed on intervening lines between split route labels, e.g.
/// `From\nBLR\nTo\nLHR`.
const Set<String> _routeLabelWords = {
  'from',
  'to',
  'dep',
  'depart',
  'departure',
  'arr',
  'arrive',
  'arrival',
  'origin',
  'destination',
  'dest',
  'airport',
  'via',
};

const Map<String, int> _monthByPrefix = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

const List<String> _monthFullNames = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
];

/// Fixes `O`/`o` misread for `0` inside `HH:MM` time tokens only, leaving
/// words, carrier codes and IATA codes untouched.
final RegExp _timeOcrPattern = RegExp('(?<![A-Za-z0-9])([0-9Oo]{1,2}):([0-9Oo]{2})(?![0-9Oo])');

final RegExp _whitespacePattern = RegExp(r'\s+');

final RegExp _headerPattern = RegExp(
  r'(?<![A-Za-z0-9])([A-Za-z0-9]{2})\s?-?\s?([0-9]{1,4})(?![A-Za-z0-9:])',
);

final RegExp _isoDatePattern = RegExp(r'(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)');

final RegExp _dayMonthDatePattern = RegExp(
  r'(?<![A-Za-z0-9])(\d{1,2})\s?([A-Za-z]{3,9})\.?(?:\s*[,/-]?\s*(\d{2,4})(?![A-Za-z0-9:]))?'
  '(?![A-Za-z0-9])',
);

final RegExp _monthDayDatePattern = RegExp(
  r'(?<![A-Za-z0-9])([A-Za-z]{3,9})\.?\s+(\d{1,2})(?![0-9])'
  r'(?:\s*,?\s*(\d{4}|\d{2})(?![A-Za-z0-9:]))?(?![A-Za-z0-9])',
);

final RegExp _iataCandidatePattern = RegExp('(?<![A-Za-z0-9])([A-Za-z]{3})(?![A-Za-z0-9])');

final RegExp _twelveHourPattern = RegExp(
  r'(?<![A-Za-z0-9:])(\d{1,2}):(\d{2})\s?([AaPp])\.?[Mm]\.?(?![A-Za-z])',
);

final RegExp _colonTimePattern = RegExp(r'(?<![A-Za-z0-9:+:])(\d{1,2}):(\d{2})(?![0-9])');

final RegExp _compactTimePattern = RegExp(r'(?<![A-Za-z0-9:+:])(\d{2})(\d{2})(?![A-Za-z0-9:])');

final RegExp _plusOffsetPattern = RegExp(
  r'(?<![A-Za-z:])(?:\(\s*\+\s*([12])\s*\)|\+\s*([12]))(?![0-9:\-])',
);

final RegExp _nextDayPattern = RegExp(r'\bnext\s+day\b', caseSensitive: false);

final RegExp _digitPattern = RegExp('[0-9]');

final RegExp _structuralPrefixPattern = RegExp(r'([A-Za-z][A-Za-z-]*)[^A-Za-z]*$');

final RegExp _compactRejectPrefixPattern = RegExp(
  r'(?:(?:\b(?:flight|flt|pnr|booking|ref|reference|ticket|tkt|etkt)\b\s*'
  r'(?:(?:no|number)\.?\s*)?[:\-#]?\s*)|#\s*)$',
  caseSensitive: false,
);

final RegExp _timeLabelPrefixPattern = RegExp(
  r'(?:\b(?:dep|depart|departure|arr|arrive|arrival|time|std|sta|etd|eta)\b[:\s#-]*)$',
  caseSensitive: false,
);

final RegExp _wordPattern = RegExp('[A-Za-z]+');

final RegExp _letterDigitCarrierPattern = RegExp(r'^[A-Za-z][0-9]$');

final RegExp _timeBeforeAmPmPattern = RegExp(r'(?:\d{1,2}:\d{2}|\d{3,4})\s*$');

/// Parses [rawText] from OCR into best-effort flight legs.
///
/// Pipeline: normalize lines -> mask flight headers and dates before route
/// detection -> validate candidate IATA tokens against [airportLookup] ->
/// build route events (same-line pairs/chains, or adjacent single-code lines
/// with [InferredField.route]) -> group surrounding date/time/header lines by
/// nearest route -> infer missing years/arrival dates relative to [now].
/// Consecutive duplicate route pairs and empty/unparseable text return cleanly.
Future<List<ParsedLegCandidate>> parseTicketText(
  String rawText,
  AirportRepository airportLookup,
  DateTime now,
) async {
  final lines = _normalizeLines(rawText);
  if (lines.isEmpty) {
    return const [];
  }
  final headersByLine = [for (final line in lines) _extractHeaders(line)];
  final tokensByLine = await _extractValidatedTokens(lines, headersByLine, airportLookup);
  final events = _buildRouteEvents(lines, tokensByLine);
  if (events.isEmpty) {
    return const [];
  }
  final routeLines = events.map((event) => event.lineIndex).toSet().toList()..sort();
  final linesByRoute = _assignLinesToRoutes(lines, routeLines, headersByLine, now.year);
  final eventsByRoute = <int, List<_RouteEvent>>{};
  for (final event in events) {
    eventsByRoute.putIfAbsent(event.lineIndex, () => []).add(event);
  }

  final candidates = <ParsedLegCandidate>[];
  ParsedLegCandidate? previous;
  for (final routeLine in routeLines) {
    final blockLines = linesByRoute[routeLine]!;
    final features = _extractBlockFeatures(
      blockLines: blockLines,
      routeLine: routeLine,
      lines: lines,
      headersByLine: headersByLine,
      tokensByLine: tokensByLine,
      referenceYear: now.year,
    );
    final blockEvents = eventsByRoute[routeLine]!..sort((a, b) => a.start.compareTo(b.start));
    for (var i = 0; i < blockEvents.length; i++) {
      final event = blockEvents[i];
      final times = _timesForEvent(features.times, i, blockEvents.length);
      final candidate = _buildLeg(
        event: event,
        dates: _datesForEvent(features.dates, i, blockEvents.length),
        times: times,
        markers: _markersForEvent(features.markers, times, features.times),
        header: features.header,
        headerUncertain: features.headerUncertain,
        now: now,
        snippet: features.snippet,
      );
      final duplicate =
          previous != null &&
          previous.originIata == candidate.originIata &&
          previous.destIata == candidate.destIata;
      if (duplicate) {
        // Repeated OCR lines for the same leg: keep the richer candidate.
        if (_candidateScore(candidate) > _candidateScore(previous)) {
          candidates[candidates.length - 1] = candidate;
          previous = candidate;
        }
        continue;
      }
      candidates.add(candidate);
      previous = candidate;
    }
  }
  return candidates;
}

int _candidateScore(ParsedLegCandidate candidate) {
  var score = 0;
  if (candidate.carrierIata != null) {
    score++;
  }
  if (candidate.flightNumber != null) {
    score++;
  }
  if (candidate.depLocalWall != null) {
    score += 2;
  }
  if (candidate.arrLocalWall != null) {
    score += 2;
  }
  return score;
}

List<String> _normalizeLines(String rawText) {
  final result = <String>[];
  for (final rawLine in rawText.split(RegExp(r'\r\n|\r|\n'))) {
    final line = _normalizeLine(rawLine);
    if (line.isNotEmpty) {
      result.add(line);
    }
  }
  return result;
}

String _normalizeLine(String rawLine) {
  final collapsed = rawLine.trim().replaceAll(_whitespacePattern, ' ');
  return collapsed.replaceAllMapped(_timeOcrPattern, (match) {
    final hour = match.group(1)!.replaceAll(RegExp('[Oo]'), '0');
    final minute = match.group(2)!.replaceAll(RegExp('[Oo]'), '0');
    return '$hour:$minute';
  });
}

String _maskRanges(String text, Iterable<(int, int)> ranges) {
  final chars = text.split('');
  for (final (start, end) in ranges) {
    final safeStart = start.clamp(0, chars.length);
    final safeEnd = end.clamp(safeStart, chars.length);
    for (var i = safeStart; i < safeEnd; i++) {
      chars[i] = ' ';
    }
  }
  return chars.join();
}

List<_Header> _extractHeaders(String line) {
  final headers = <_Header>[];
  for (final match in _headerPattern.allMatches(line)) {
    final carrier = match.group(1)!;
    if (!RegExp('[A-Za-z]').hasMatch(carrier) || _hasStructuralPrefix(line, match.start)) {
      continue;
    }
    final flightNumber = match.group(2)!;
    final separator = line.substring(match.start + carrier.length, match.end - flightNumber.length);
    // Bare letter+digit+digits codes like `B12`/`B123` split as carrier `B1`
    // + flight digits; reject them when attached without a separator, while
    // keeping `6E-2045`, `6E 7`, `6E 2045` and spaced `B6 123` valid.
    if (separator.isEmpty && _letterDigitCarrierPattern.hasMatch(carrier)) {
      continue;
    }
    final upperCarrier = carrier.toUpperCase();
    if ((upperCarrier == 'AM' || upperCarrier == 'PM') && _isAmPmAfterTime(line, match.start)) {
      continue;
    }
    headers.add(
      _Header(
        lineIndex: -1,
        start: match.start,
        end: match.end,
        carrierIata: carrier.toUpperCase(),
        flightNumber: flightNumber,
      ),
    );
  }
  return headers;
}

bool _hasStructuralPrefix(String line, int start) {
  final match = _structuralPrefixPattern.firstMatch(line.substring(0, start));
  if (match == null) {
    return false;
  }
  return _structuralPrefixWords.contains(match.group(1)!.toLowerCase());
}

bool _isAmPmAfterTime(String line, int start) {
  return _timeBeforeAmPmPattern.hasMatch(line.substring(0, start));
}

Future<List<List<_AirportToken>>> _extractValidatedTokens(
  List<String> lines,
  List<List<_Header>> headersByLine,
  AirportRepository lookup,
) async {
  final rawTokens = <List<_AirportToken>>[];
  final uniqueCodes = <String>{};
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final dateRanges = _extractDates(line).map((date) => (date.start, date.end));
    final headerRanges = headersByLine[i].map((header) => (header.start, header.end));
    final nextDayRanges = _nextDayPattern.allMatches(line).map((match) => (match.start, match.end));
    final tokenText = _maskRanges(line, [...dateRanges, ...headerRanges, ...nextDayRanges]);
    final tokens = <_AirportToken>[];
    for (final match in _iataCandidatePattern.allMatches(tokenText)) {
      final code = match.group(1)!.toUpperCase();
      if (_routeNoiseWords.contains(code)) {
        continue;
      }
      tokens.add(_AirportToken(start: match.start, end: match.end, code: code));
      uniqueCodes.add(code);
    }
    rawTokens.add(tokens);
  }

  final validCodes = <String>{};
  for (final code in uniqueCodes) {
    if (await lookup.byIata(code) != null) {
      validCodes.add(code);
    }
  }
  return [
    for (final tokens in rawTokens)
      [
        for (final token in tokens)
          if (validCodes.contains(token.code)) token,
      ],
  ];
}

List<_RouteEvent> _buildRouteEvents(List<String> lines, List<List<_AirportToken>> tokensByLine) {
  final events = <_RouteEvent>[];
  final routeLines = <int>{};
  for (var i = 0; i < lines.length; i++) {
    final tokens = tokensByLine[i];
    if (tokens.length < 2) {
      continue;
    }
    final lineEvents = _lineRouteEvents(line: lines[i], lineIndex: i, tokens: tokens);
    if (lineEvents.isEmpty) {
      continue;
    }
    events.addAll(lineEvents);
    routeLines.add(i);
  }
  _addSeparateLineRoutes(lines, tokensByLine, routeLines, events);
  events.sort((a, b) {
    final byLine = a.lineIndex.compareTo(b.lineIndex);
    return byLine != 0 ? byLine : a.start.compareTo(b.start);
  });
  return events;
}

List<_RouteEvent> _lineRouteEvents({
  required String line,
  required int lineIndex,
  required List<_AirportToken> tokens,
}) {
  final events = <_RouteEvent>[];
  var segmentStart = 0;
  for (var end = 1; end <= tokens.length; end++) {
    final atEnd = end == tokens.length;
    final gap = atEnd ? _RouteGap.breaking : _gapKind(line, tokens[end - 1], tokens[end]);
    if (gap != _RouteGap.breaking) {
      continue;
    }
    if (end - segmentStart >= 2) {
      events.addAll(_segmentRouteEvents(line, lineIndex, tokens.sublist(segmentStart, end)));
    }
    segmentStart = end;
  }
  return events;
}

/// Within a segment, explicit pair separators (arrows, dash, slash, "to")
/// bind their two tokens first. Whitespace-only chains are only formed from
/// tokens not already bound to an explicit pair, and comma/pipe connectors
/// then pair only whatever tokens remain unbound. So `A → B   C → D` and
/// `A → B | C → D` yield two legs instead of a phantom `B → C` bridge, while
/// single pairs such as `A, B` and `A | B` still produce one leg.
List<_RouteEvent> _segmentRouteEvents(String line, int lineIndex, List<_AirportToken> tokens) {
  final gaps = <_RouteGap>[];
  for (var i = 0; i + 1 < tokens.length; i++) {
    gaps.add(_gapKind(line, tokens[i], tokens[i + 1]));
  }
  final used = List<bool>.filled(tokens.length, false);
  final events = <_RouteEvent>[];
  for (var i = 0; i < gaps.length; i++) {
    if (gaps[i] == _RouteGap.pair) {
      events.add(_routeEventAt(lineIndex, tokens[i], tokens[i + 1]));
      used[i] = true;
      used[i + 1] = true;
    }
  }
  var i = 0;
  while (i < gaps.length) {
    if (!_isWhitespaceGap(gaps, used, i)) {
      i++;
      continue;
    }
    var end = i;
    while (end + 1 < gaps.length && _isWhitespaceGap(gaps, used, end + 1)) {
      end++;
    }
    for (var j = i; j <= end; j++) {
      events.add(_routeEventAt(lineIndex, tokens[j], tokens[j + 1]));
      used[j] = true;
      used[j + 1] = true;
    }
    i = end + 1;
  }
  for (var j = 0; j < gaps.length; j++) {
    if (gaps[j] == _RouteGap.weakPair && !used[j] && !used[j + 1]) {
      events.add(_routeEventAt(lineIndex, tokens[j], tokens[j + 1]));
      used[j] = true;
      used[j + 1] = true;
    }
  }
  return events;
}

bool _isWhitespaceGap(List<_RouteGap> gaps, List<bool> used, int index) {
  return gaps[index] == _RouteGap.whitespace && !used[index] && !used[index + 1];
}

_RouteEvent _routeEventAt(int lineIndex, _AirportToken origin, _AirportToken dest) {
  return _RouteEvent(
    lineIndex: lineIndex,
    start: origin.start,
    origin: origin.code,
    dest: dest.code,
    weak: false,
  );
}

_RouteGap _gapKind(String line, _AirportToken left, _AirportToken right) {
  final separator = line.substring(left.end, right.start).trim().toLowerCase();
  if (separator.isEmpty) {
    return _RouteGap.whitespace;
  }
  const pairSeparators = {'->', '→', '=>', '-', '–', '—', '/', 'to'};
  if (pairSeparators.contains(separator)) {
    return _RouteGap.pair;
  }
  const weakPairSeparators = {'|', ','};
  return weakPairSeparators.contains(separator) ? _RouteGap.weakPair : _RouteGap.breaking;
}

/// Airport codes on adjacent lines (e.g. "From BLR" / "To LHR" or bare
/// "BLR" / "LHR") or separated only by split route labels (`From` / `To`)
/// are a weaker signal, so these routes carry [InferredField.route]. Lines
/// already consumed by a same-line route are skipped so multi-leg
/// itineraries cannot cross-pair.
void _addSeparateLineRoutes(
  List<String> lines,
  List<List<_AirportToken>> tokensByLine,
  Set<int> routeLines,
  List<_RouteEvent> events,
) {
  final usedLines = <int>{...routeLines};
  final singleTokenLines = <int>[
    for (var i = 0; i < tokensByLine.length; i++)
      if (!usedLines.contains(i) && tokensByLine[i].length == 1) i,
  ];
  for (var k = 0; k + 1 < singleTokenLines.length; k++) {
    final firstLine = singleTokenLines[k];
    final secondLine = singleTokenLines[k + 1];
    if (usedLines.contains(firstLine) || usedLines.contains(secondLine)) {
      continue;
    }
    final adjacent = secondLine == firstLine + 1;
    final bridged = !adjacent && _hasOnlyRouteLabels(lines, firstLine, secondLine);
    if (!adjacent && !bridged) {
      continue;
    }
    final first = tokensByLine[firstLine].first;
    final second = tokensByLine[secondLine].first;
    events.add(
      _RouteEvent(
        lineIndex: firstLine,
        start: first.start,
        origin: first.code,
        dest: second.code,
        weak: true,
      ),
    );
    usedLines
      ..add(firstLine)
      ..add(secondLine);
  }
}

bool _hasOnlyRouteLabels(List<String> lines, int fromLine, int toLine) {
  for (var i = fromLine + 1; i < toLine; i++) {
    if (_digitPattern.hasMatch(lines[i])) {
      return false;
    }
    final words = _wordPattern.allMatches(lines[i]).map((match) => match.group(0)!.toLowerCase());
    if (words.isEmpty || words.any((word) => !_routeLabelWords.contains(word))) {
      return false;
    }
  }
  return true;
}

Map<int, List<int>> _assignLinesToRoutes(
  List<String> lines,
  List<int> routeLines,
  List<List<_Header>> headersByLine,
  int referenceYear,
) {
  final byRoute = <int, List<int>>{
    for (final routeLine in routeLines) routeLine: [routeLine],
  };
  final assigned = <int>{...routeLines};
  _assignRouteListDetails(lines, routeLines, headersByLine, byRoute, assigned, referenceYear);
  for (var i = 0; i < lines.length; i++) {
    if (assigned.contains(i)) {
      continue;
    }
    final target = _nearestRouteLine(
      i,
      routeLines,
      isHeaderOnly: _isHeaderOnlyLine(lines[i], headersByLine[i]),
    );
    byRoute[target]!.add(i);
  }
  for (final indices in byRoute.values) {
    indices.sort();
  }
  return byRoute;
}

/// Handles the "route list, then detail list" layout:
/// ```text
/// BLR → FRA
/// FRA → JFK
/// 24 Dec 2026 09:30 11:30
/// 25 Dec 2026 13:00 15:30
/// ```
/// A run of N consecutive route lines followed by N detail groups assigns
/// each group to the matching route in order instead of dumping everything
/// on the last route.
void _assignRouteListDetails(
  List<String> lines,
  List<int> routeLines,
  List<List<_Header>> headersByLine,
  Map<int, List<int>> byRoute,
  Set<int> assigned,
  int referenceYear,
) {
  var runStart = 0;
  while (runStart < routeLines.length) {
    final runEnd = _routeRunEnd(routeLines, runStart);
    if (runEnd - runStart + 1 >= 2) {
      final nextRouteLine = runEnd + 1 < routeLines.length ? routeLines[runEnd + 1] : lines.length;
      _assignRunDetails(
        runRoutes: routeLines.sublist(runStart, runEnd + 1),
        nextRouteLine: nextRouteLine,
        lines: lines,
        headersByLine: headersByLine,
        byRoute: byRoute,
        assigned: assigned,
        referenceYear: referenceYear,
      );
    }
    runStart = runEnd + 1;
  }
}

int _routeRunEnd(List<int> routeLines, int start) {
  var end = start;
  while (end + 1 < routeLines.length && routeLines[end + 1] == routeLines[end] + 1) {
    end++;
  }
  return end;
}

void _assignRunDetails({
  required List<int> runRoutes,
  required int nextRouteLine,
  required List<String> lines,
  required List<List<_Header>> headersByLine,
  required Map<int, List<int>> byRoute,
  required Set<int> assigned,
  required int referenceYear,
}) {
  final detailLines = <int>[
    for (var i = runRoutes.last + 1; i < nextRouteLine; i++)
      if (!assigned.contains(i) && _isDetailLine(lines[i], headersByLine[i], referenceYear)) i,
  ];
  final groups = _groupDetailLines(detailLines, lines, headersByLine, referenceYear);
  if (groups.length != runRoutes.length) {
    return;
  }
  for (var i = 0; i < runRoutes.length; i++) {
    byRoute[runRoutes[i]]!.addAll(groups[i]);
    assigned.addAll(groups[i]);
  }
}

bool _isDetailLine(String line, List<_Header> headers, int referenceYear) {
  final masked = _maskRanges(line, headers.map((header) => (header.start, header.end)));
  return _extractDates(masked).isNotEmpty ||
      _extractTimes(masked, referenceYear: referenceYear).isNotEmpty;
}

/// Splits detail lines into per-leg groups. A group closes once it has a
/// date and two times, or starts a new group when a line with a date follows
/// a group that already has a date.
List<List<int>> _groupDetailLines(
  List<int> detailLines,
  List<String> lines,
  List<List<_Header>> headersByLine,
  int referenceYear,
) {
  final groups = <List<int>>[];
  var current = <int>[];
  var hasDate = false;
  var timeCount = 0;
  for (final lineIndex in detailLines) {
    final masked = _maskRanges(
      lines[lineIndex],
      headersByLine[lineIndex].map((header) => (header.start, header.end)),
    );
    final dates = _extractDates(masked);
    final times = _extractTimes(masked, referenceYear: referenceYear);
    if (current.isNotEmpty && hasDate && dates.isNotEmpty) {
      groups.add(current);
      current = <int>[];
      hasDate = false;
      timeCount = 0;
    }
    current.add(lineIndex);
    if (dates.isNotEmpty) {
      hasDate = true;
    }
    timeCount += times.length;
    if (hasDate && timeCount >= 2) {
      groups.add(current);
      current = <int>[];
      hasDate = false;
      timeCount = 0;
    }
  }
  if (current.isNotEmpty && hasDate) {
    groups.add(current);
  }
  return groups;
}

int _nearestRouteLine(int lineIndex, List<int> routeLines, {required bool isHeaderOnly}) {
  if (lineIndex < routeLines.first) {
    return routeLines.first;
  }
  if (lineIndex > routeLines.last) {
    return routeLines.last;
  }
  var previous = routeLines.first;
  for (final routeLine in routeLines) {
    if (routeLine > lineIndex) {
      final headerBeforeNextRoute = isHeaderOnly && routeLine == lineIndex + 1;
      return headerBeforeNextRoute ? routeLine : previous;
    }
    previous = routeLine;
  }
  return routeLines.last;
}

bool _isHeaderOnlyLine(String line, List<_Header> headers) {
  if (headers.isEmpty) {
    return false;
  }
  final masked = _maskRanges(line, headers.map((header) => (header.start, header.end)));
  return !_digitPattern.hasMatch(masked);
}

_BlockFeatures _extractBlockFeatures({
  required List<int> blockLines,
  required int routeLine,
  required List<String> lines,
  required List<List<_Header>> headersByLine,
  required List<List<_AirportToken>> tokensByLine,
  required int referenceYear,
}) {
  final maskedLines = <String>[];
  final blockHeaders = <_Header>[];
  for (final lineIndex in blockLines) {
    final headerRanges = headersByLine[lineIndex].map((header) => (header.start, header.end));
    final tokenRanges = tokensByLine[lineIndex].map((token) => (token.start, token.end));
    maskedLines.add(_maskRanges(lines[lineIndex], [...headerRanges, ...tokenRanges]));
    for (final header in headersByLine[lineIndex]) {
      blockHeaders.add(header.copyWithLine(lineIndex));
    }
  }
  final blockText = maskedLines.join('\n');
  final dates = _extractDates(blockText);
  final timeText = _maskRanges(blockText, dates.map((date) => (date.start, date.end)));
  final times = _extractTimes(timeText, referenceYear: referenceYear);
  final markers = _extractMarkers(timeText);
  final header = _pickHeader(blockHeaders, routeLine);
  final headerDistance = header == null ? null : (header.lineIndex - routeLine).abs();
  final headerUncertain =
      blockHeaders.isNotEmpty &&
      (blockHeaders.length > 1 || (headerDistance ?? 0) > _maxHeaderDistance);
  return _BlockFeatures(
    dates: dates,
    times: times,
    markers: markers,
    header: header,
    headerUncertain: headerUncertain,
    snippet: blockLines.map((index) => lines[index]).join('\n'),
  );
}

_Header? _pickHeader(List<_Header> headers, int routeLine) {
  _Header? best;
  var bestDistance = 1 << 30;
  for (final header in headers) {
    final distance = (header.lineIndex - routeLine).abs();
    if (distance < bestDistance) {
      best = header;
      bestDistance = distance;
    }
  }
  return best;
}

List<_DateToken> _extractDates(String text) {
  final parsed = <_DateToken>[];
  _scanIsoDates(text, parsed);
  _scanDayMonthDates(text, parsed);
  _scanMonthDayDates(text, parsed);
  parsed.sort((a, b) => a.start.compareTo(b.start));
  final result = <_DateToken>[];
  for (final date in parsed) {
    if (result.isNotEmpty && date.start < result.last.end) {
      continue;
    }
    result.add(date);
  }
  return result;
}

void _scanIsoDates(String text, List<_DateToken> out) {
  for (final match in _isoDatePattern.allMatches(text)) {
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (year < 1900 || year > 2100 || !_isValidDate(year, month, day)) {
      continue;
    }
    out.add(_DateToken(year: year, month: month, day: day, start: match.start, end: match.end));
  }
}

void _scanDayMonthDates(String text, List<_DateToken> out) {
  for (final match in _dayMonthDatePattern.allMatches(text)) {
    final month = _monthNumber(match.group(2)!);
    if (month == null) {
      continue;
    }
    final day = int.parse(match.group(1)!);
    final rawYear = match.group(3);
    final year = _parseYear(rawYear);
    if (rawYear != null && year == null) {
      continue;
    }
    if (!_isValidDate(year, month, day)) {
      continue;
    }
    out.add(_DateToken(year: year, month: month, day: day, start: match.start, end: match.end));
  }
}

void _scanMonthDayDates(String text, List<_DateToken> out) {
  for (final match in _monthDayDatePattern.allMatches(text)) {
    final month = _monthNumber(match.group(1)!);
    if (month == null) {
      continue;
    }
    final day = int.parse(match.group(2)!);
    final rawYear = match.group(3);
    final year = _parseYear(rawYear);
    if (rawYear != null && year == null) {
      continue;
    }
    if (!_isValidDate(year, month, day)) {
      continue;
    }
    out.add(_DateToken(year: year, month: month, day: day, start: match.start, end: match.end));
  }
}

int? _monthNumber(String word) {
  final lower = word.toLowerCase();
  if (lower.length < 3) {
    return null;
  }
  final month = _monthByPrefix[lower.substring(0, 3)];
  if (month == null) {
    return null;
  }
  final fullName = _monthFullNames[month - 1];
  final isKnown =
      lower.length == 3 || lower == fullName || fullName.startsWith(lower) || lower == 'sept';
  return isKnown ? month : null;
}

int? _parseYear(String? raw) {
  if (raw == null) {
    return null;
  }
  final value = int.parse(raw);
  final year = raw.length == 2 ? 2000 + value : value;
  return year >= 1900 && year <= 2100 ? year : null;
}

bool _isValidDate(int? year, int month, int day) {
  if (month < 1 || month > 12 || day < 1) {
    return false;
  }
  final checkYear = year ?? 2000;
  return day <= _daysInMonth(checkYear, month);
}

bool _isLeapYear(int year) => year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

int _daysInMonth(int year, int month) {
  const lengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  if (month == 2 && _isLeapYear(year)) {
    return 29;
  }
  return lengths[month - 1];
}

List<_TimeToken> _extractTimes(String text, {required int referenceYear}) {
  final times = <_TimeToken>[];
  final covered = <(int, int)>[];
  _collectTwelveHourTimes(text, times, covered);
  _collectColonTimes(text, times, covered);
  _collectCompactTimes(text, times, covered, referenceYear);
  times.sort((a, b) => a.start.compareTo(b.start));
  return times;
}

void _collectTwelveHourTimes(String text, List<_TimeToken> out, List<(int, int)> covered) {
  for (final match in _twelveHourPattern.allMatches(text)) {
    final rawHour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    if (rawHour < 1 || rawHour > 12 || minute > 59) {
      continue;
    }
    final isPm = match.group(3)!.toLowerCase() == 'p';
    var hour = rawHour;
    if (isPm && hour < 12) {
      hour += 12;
    } else if (!isPm && hour == 12) {
      hour = 0;
    }
    out.add(_TimeToken(hour: hour, minute: minute, start: match.start, end: match.end));
    covered.add((match.start, match.end));
  }
}

void _collectColonTimes(String text, List<_TimeToken> out, List<(int, int)> covered) {
  for (final match in _colonTimePattern.allMatches(text)) {
    if (_overlaps(match.start, match.end, covered) || _isOffsetNumber(text, match.start)) {
      continue;
    }
    final hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    final token = _buildTimeToken(hour, minute, match.start, match.end);
    if (token == null) {
      continue;
    }
    out.add(token);
    covered.add((match.start, match.end));
  }
}

void _collectCompactTimes(
  String text,
  List<_TimeToken> out,
  List<(int, int)> covered,
  int referenceYear,
) {
  final byLine = <int, List<_CompactCandidate>>{};
  for (final candidate in _scanCompactCandidates(text, covered)) {
    byLine.putIfAbsent(candidate.lineStart, () => []).add(candidate);
  }
  for (final lineCandidates in byLine.values) {
    out.addAll(_selectCompactTimes(text, lineCandidates, referenceYear));
  }
}

/// Compact 4-digit times and years share the same shape. Only near-future
/// travel years (`referenceYear .. referenceYear + 2`, unless explicitly
/// time-labeled like `DEP 2027`) compete with compact times as years; all
/// other valid `HHMM` tokens (including `1920`, `2000`, `2025`, `2030`,
/// `2145`) are clear compact times.
///
/// Per line:
/// - Two or more clear times: keep clear times, drop near-year noise
///   (`2027 0930 2145` -> `09:30`, `21:45`).
/// - Exactly one clear time preceded only by near-year tokens: keep the clear
///   time (`2027 0930` -> `09:30`).
/// - Otherwise two or more valid compact candidates: keep them all as times
///   (`2026 2027`, `2030 2045`, `0930 2027`).
/// - Single token: ignore a bare near-year (`2027`), otherwise keep it
///   (`2030`, `2145`).
List<_TimeToken> _selectCompactTimes(
  String text,
  List<_CompactCandidate> lineCandidates,
  int referenceYear,
) {
  final clear = <_CompactCandidate>[];
  final nearYears = <_CompactCandidate>[];
  for (final candidate in lineCandidates) {
    final isNearYear =
        _isNearTermYear(candidate.token, referenceYear) && !_hasExplicitTimeLabel(text, candidate);
    if (isNearYear) {
      nearYears.add(candidate);
    } else {
      clear.add(candidate);
    }
  }
  if (clear.length >= 2) {
    return [for (final candidate in clear) candidate.token];
  }
  if (clear.length == 1 &&
      nearYears.isNotEmpty &&
      nearYears.every((year) => year.token.start < clear.first.token.start)) {
    return [clear.first.token];
  }
  if (lineCandidates.length >= 2) {
    return [for (final candidate in lineCandidates) candidate.token];
  }
  return clear.isEmpty ? const [] : [clear.first.token];
}

bool _isNearTermYear(_TimeToken token, int referenceYear) {
  final value = token.hour * 100 + token.minute;
  return value >= referenceYear && value <= referenceYear + 2;
}

bool _hasExplicitTimeLabel(String text, _CompactCandidate candidate) {
  final prefix = text.substring(candidate.lineStart, candidate.token.start);
  return _timeLabelPrefixPattern.hasMatch(prefix);
}

List<_CompactCandidate> _scanCompactCandidates(String text, List<(int, int)> covered) {
  final accepted = <_CompactCandidate>[];
  for (final match in _compactTimePattern.allMatches(text)) {
    final token = _compactCandidateToken(text, match, covered);
    if (token == null) {
      continue;
    }
    final lineStart = text.lastIndexOf('\n', match.start) + 1;
    accepted.add(_CompactCandidate(lineStart: lineStart, token: token));
  }
  return accepted;
}

_TimeToken? _compactCandidateToken(String text, RegExpMatch match, List<(int, int)> covered) {
  if (_overlaps(match.start, match.end, covered) || _isOffsetNumber(text, match.start)) {
    return null;
  }
  final token = _buildTimeToken(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    match.start,
    match.end,
  );
  if (token == null) {
    return null;
  }
  final lineStart = text.lastIndexOf('\n', match.start) + 1;
  final prefix = text.substring(lineStart, match.start);
  return _compactRejectPrefixPattern.hasMatch(prefix) ? null : token;
}

_TimeToken? _buildTimeToken(int hour, int minute, int start, int end) {
  if (minute > 59) {
    return null;
  }
  if (hour == 24 && minute == 0) {
    return _TimeToken(hour: 0, minute: 0, start: start, end: end, dayShift: 1);
  }
  if (hour > 23) {
    return null;
  }
  return _TimeToken(hour: hour, minute: minute, start: start, end: end);
}

bool _overlaps(int start, int end, List<(int, int)> ranges) {
  for (final (rangeStart, rangeEnd) in ranges) {
    if (start < rangeEnd && end > rangeStart) {
      return true;
    }
  }
  return false;
}

/// True for an offset like `+05:30` / `-08:00` (not a range hyphen between two
/// times such as `09:30-21:45`, where the `-` follows a digit).
bool _isOffsetNumber(String text, int start) {
  if (start == 0) {
    return false;
  }
  final previous = text.codeUnitAt(start - 1);
  if (previous == 0x2B) {
    return true;
  }
  if (previous != 0x2D) {
    return false;
  }
  return start < 2 || !_isAsciiDigit(text.codeUnitAt(start - 2));
}

bool _isAsciiDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

List<_OffsetMarker> _extractMarkers(String text) {
  final markers = <_OffsetMarker>[];
  for (final match in _plusOffsetPattern.allMatches(text)) {
    final raw = match.group(1) ?? match.group(2);
    if (raw != null) {
      markers.add(_OffsetMarker(days: int.parse(raw), start: match.start));
    }
  }
  for (final match in _nextDayPattern.allMatches(text)) {
    markers.add(_OffsetMarker(days: 1, start: match.start));
  }
  markers.sort((a, b) => a.start.compareTo(b.start));
  return markers;
}

List<_DateToken> _datesForEvent(List<_DateToken> dates, int index, int count) {
  if (count == 1) {
    return dates;
  }
  if (dates.length >= count * 2) {
    return dates.sublist(index * 2, index * 2 + 2);
  }
  return dates;
}

List<_TimeToken> _timesForEvent(List<_TimeToken> times, int index, int count) {
  if (count == 1) {
    return times;
  }
  if (times.length >= count * 2) {
    return times.sublist(index * 2, index * 2 + 2);
  }
  return index == 0 ? times : const [];
}

/// Attaches an overnight marker only to the arrival time it follows and
/// before the next leg's first time, so a chain such as
/// `BLR → FRA → JFK ... 15:30 +1` does not mark both arrivals.
List<_OffsetMarker> _markersForEvent(
  List<_OffsetMarker> markers,
  List<_TimeToken> times,
  List<_TimeToken> allTimes,
) {
  if (times.length < 2 || markers.isEmpty) {
    return const [];
  }
  final arrTime = times[1];
  int? nextTimeStart;
  for (final time in allTimes) {
    if (time.start > arrTime.start) {
      nextTimeStart = time.start;
      break;
    }
  }
  final matched = <_OffsetMarker>[
    for (final marker in markers)
      if (marker.start >= arrTime.start && (nextTimeStart == null || marker.start < nextTimeStart))
        marker,
  ];
  if (matched.isNotEmpty) {
    return matched;
  }
  return allTimes.length <= 2 && markers.length == 1 ? markers : const [];
}

ParsedLegCandidate _buildLeg({
  required _RouteEvent event,
  required List<_DateToken> dates,
  required List<_TimeToken> times,
  required List<_OffsetMarker> markers,
  required _Header? header,
  required bool headerUncertain,
  required DateTime now,
  required String snippet,
}) {
  final inferred = <InferredField>{
    if (headerUncertain) InferredField.carrierOrFlight,
    if (event.weak) InferredField.route,
  };
  final today = DateTime(now.year, now.month, now.day);
  final depRaw = dates.isNotEmpty ? dates.first : null;
  final arrRaw = dates.length > 1 ? dates[1] : null;
  final depDate = _resolveDepDate(depRaw, today, inferred);
  final explicitArrDate = _resolveExplicitArrivalDate(arrRaw, depDate, today, inferred);
  final depTime = times.isNotEmpty ? times.first : null;
  final arrTime = times.length > 1 ? times[1] : null;
  final markerDays = _arrivalOffsetMarker(markers, arrTime);
  final arrival = _resolveArrivalDate(
    explicitArr: explicitArrDate,
    depDate: depDate,
    depTime: depTime,
    arrTime: arrTime,
    markerDays: markerDays,
  );
  if (arrival.offsetInferred) {
    inferred.add(InferredField.arrDateOffset);
  }
  final depWallDate = _shiftDate(depDate, depTime?.dayShift ?? 0);
  return ParsedLegCandidate(
    carrierIata: header?.carrierIata,
    flightNumber: header?.flightNumber,
    originIata: event.origin,
    destIata: event.dest,
    depLocalWall: _formatWall(depWallDate, depTime),
    arrLocalWall: _formatWall(arrival.date, arrTime),
    inferredFields: inferred,
    sourceSnippet: snippet,
  );
}

DateTime? _shiftDate(DateTime? date, int days) {
  if (date == null || days == 0) {
    return date;
  }
  return DateTime(date.year, date.month, date.day + days);
}

DateTime? _resolveDepDate(_DateToken? raw, DateTime today, Set<InferredField> inferred) {
  if (raw == null) {
    return null;
  }
  if (raw.year != null) {
    return DateTime(raw.year!, raw.month, raw.day);
  }
  final year = _inferUpcomingYear(raw.month, raw.day, today);
  inferred.add(InferredField.depYear);
  return DateTime(year, raw.month, raw.day);
}

DateTime? _resolveExplicitArrivalDate(
  _DateToken? raw,
  DateTime? depDate,
  DateTime today,
  Set<InferredField> inferred,
) {
  if (raw == null) {
    return null;
  }
  if (raw.year != null) {
    return DateTime(raw.year!, raw.month, raw.day);
  }
  final year = _inferArrivalYear(raw.month, raw.day, depDate, today);
  inferred.add(InferredField.arrYear);
  return DateTime(year, raw.month, raw.day);
}

int _inferUpcomingYear(int month, int day, DateTime today) {
  final upcomingThisYear = month > today.month || (month == today.month && day >= today.day);
  var year = upcomingThisYear ? today.year : today.year + 1;
  while (day > _daysInMonth(year, month)) {
    year++;
  }
  return year;
}

int _inferArrivalYear(int month, int day, DateTime? depDate, DateTime today) {
  if (depDate == null) {
    return _inferUpcomingYear(month, day, today);
  }
  final afterDep = month > depDate.month || (month == depDate.month && day >= depDate.day);
  var year = afterDep ? depDate.year : depDate.year + 1;
  while (day > _daysInMonth(year, month)) {
    year++;
  }
  return year;
}

({DateTime? date, bool offsetInferred}) _resolveArrivalDate({
  required DateTime? explicitArr,
  required DateTime? depDate,
  required _TimeToken? depTime,
  required _TimeToken? arrTime,
  required int? markerDays,
}) {
  if (explicitArr != null) {
    return (date: _shiftDate(explicitArr, arrTime?.dayShift ?? 0), offsetInferred: false);
  }
  if (depDate == null) {
    return (date: null, offsetInferred: false);
  }
  final offset = _arrivalOffsetDays(markerDays, depTime, arrTime);
  final date = DateTime(depDate.year, depDate.month, depDate.day + offset);
  return (date: date, offsetInferred: offset > 0);
}

int _arrivalOffsetDays(int? markerDays, _TimeToken? depTime, _TimeToken? arrTime) {
  if (arrTime == null) {
    return 0;
  }
  if (markerDays != null && markerDays > 0) {
    return markerDays > arrTime.dayShift ? markerDays : arrTime.dayShift;
  }
  final rollover = depTime != null && _minutesOfDay(arrTime) < _minutesOfDay(depTime) ? 1 : 0;
  return arrTime.dayShift + rollover;
}

int _minutesOfDay(_TimeToken time) => time.dayShift * 1440 + time.hour * 60 + time.minute;

int? _arrivalOffsetMarker(List<_OffsetMarker> markers, _TimeToken? arrTime) {
  if (markers.isEmpty || arrTime == null) {
    return null;
  }
  for (final marker in markers) {
    if (marker.start >= arrTime.start) {
      return marker.days;
    }
  }
  return null;
}

String? _formatWall(DateTime? date, _TimeToken? time) {
  if (date == null || time == null) {
    return null;
  }
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  final hour = time.hour.toString().padLeft(2, '0');
  final minute = time.minute.toString().padLeft(2, '0');
  return '$year-$month-${day}T$hour:$minute';
}

final class _Header {
  const new({
    required this.lineIndex,
    required this.start,
    required this.end,
    required this.carrierIata,
    required this.flightNumber,
  });

  final int lineIndex;
  final int start;
  final int end;
  final String carrierIata;
  final String flightNumber;

  _Header copyWithLine(int index) => _Header(
    lineIndex: index,
    start: start,
    end: end,
    carrierIata: carrierIata,
    flightNumber: flightNumber,
  );
}

enum _RouteGap { whitespace, pair, weakPair, breaking }

final class _AirportToken {
  const new({required this.start, required this.end, required this.code});

  final int start;
  final int end;
  final String code;
}

final class _RouteEvent {
  const new({
    required this.lineIndex,
    required this.start,
    required this.origin,
    required this.dest,
    required this.weak,
  });

  final int lineIndex;
  final int start;
  final String origin;
  final String dest;
  final bool weak;
}

final class _DateToken {
  const new({
    required this.year,
    required this.month,
    required this.day,
    required this.start,
    required this.end,
  });

  final int? year;
  final int month;
  final int day;
  final int start;
  final int end;
}

final class _TimeToken {
  const new({
    required this.hour,
    required this.minute,
    required this.start,
    required this.end,
    this.dayShift = 0,
  });

  final int hour;
  final int minute;
  final int start;
  final int end;

  /// 1 for `24:00` normalized to `00:00` of the following day.
  final int dayShift;
}

final class _CompactCandidate {
  const new({required this.lineStart, required this.token});

  final int lineStart;
  final _TimeToken token;
}

final class _OffsetMarker {
  const new({required this.days, required this.start});

  final int days;
  final int start;
}

final class _BlockFeatures {
  const new({
    required this.dates,
    required this.times,
    required this.markers,
    required this.header,
    required this.headerUncertain,
    required this.snippet,
  });

  final List<_DateToken> dates;
  final List<_TimeToken> times;
  final List<_OffsetMarker> markers;
  final _Header? header;
  final bool headerUncertain;
  final String snippet;
}
