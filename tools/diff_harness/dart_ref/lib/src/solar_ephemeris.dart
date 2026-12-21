import 'dart:math' as math;

const _msPerDay = 86400000;
const _msPerMinute = 60000;

double _sinDeg(double deg) => math.sin(deg * math.pi / 180);

double _cosDeg(double deg) => math.cos(deg * math.pi / 180);

void _validateCoordinates(double latDeg, double lonDeg) {
  if (!latDeg.isFinite || latDeg < -90 || latDeg > 90) {
    throw ArgumentError.value(latDeg, 'latDeg', 'must be finite and in [-90, 90]');
  }
  if (!lonDeg.isFinite || lonDeg < -180 || lonDeg > 180) {
    throw ArgumentError.value(lonDeg, 'lonDeg', 'must be finite and in [-180, 180]');
  }
}

/// Sun declination and equation of time (minutes) for a Julian century,
/// following the NOAA Global Monitoring Laboratory solar-calculator
/// equations (geometric mean longitude/anomaly, equation of centre,
/// apparent longitude, and corrected obliquity).
({double declinationRad, double equationOfTimeMin}) _sunPosition(double julianCentury) {
  final t = julianCentury;
  final meanLongitudeDeg = (280.46646 + t * (36000.76983 + 0.0003032 * t)) % 360;
  final meanAnomalyDeg = 357.52911 + t * (35999.05029 - 0.0001537 * t);
  final eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t);
  final equationOfCenterDeg =
      _sinDeg(meanAnomalyDeg) * (1.914602 - t * (0.004817 + 0.000014 * t)) +
      _sinDeg(2 * meanAnomalyDeg) * (0.019993 - 0.000101 * t) +
      _sinDeg(3 * meanAnomalyDeg) * 0.000289;
  final trueLongitudeDeg = meanLongitudeDeg + equationOfCenterDeg;
  final omegaDeg = 125.04 - 1934.136 * t;
  final apparentLongitudeDeg = trueLongitudeDeg - 0.00569 - 0.00478 * _sinDeg(omegaDeg);
  final meanObliquityDeg =
      23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60;
  final obliquityDeg = meanObliquityDeg + 0.00256 * _cosDeg(omegaDeg);

  final declinationSin =
      (math.sin(obliquityDeg * math.pi / 180) * math.sin(apparentLongitudeDeg * math.pi / 180))
          .clamp(-1.0, 1.0);
  final declinationRad = math.asin(declinationSin);

  final y = math.pow(math.tan(obliquityDeg * math.pi / 360), 2).toDouble();
  // The NOAA series below is in radians; converting to minutes is
  // 4 * (180/pi) * series (degrees of solar time x 4 min/deg).
  final equationOfTimeSeriesRad =
      y * _sinDeg(2 * meanLongitudeDeg) -
      2 * eccentricity * _sinDeg(meanAnomalyDeg) +
      4 * eccentricity * y * _sinDeg(meanAnomalyDeg) * _cosDeg(2 * meanLongitudeDeg) -
      0.5 * y * y * _sinDeg(4 * meanLongitudeDeg) -
      1.25 * eccentricity * eccentricity * _sinDeg(2 * meanAnomalyDeg);
  final equationOfTimeMin = 4 * equationOfTimeSeriesRad * 180 / math.pi;

  return (declinationRad: declinationRad, equationOfTimeMin: equationOfTimeMin);
}

/// Geometric solar elevation angle, in degrees, at
/// ([latDeg], [lonDeg]) at [utcMs] (UTC epoch milliseconds).
///
/// Polar-safe by construction (spec S2.4): the elevation comes from the
/// instantaneous declination/hour-angle identity
/// `sin(elev) = sin(lat) sin(decl) + cos(lat) cos(decl) cos(hourAngle)`,
/// never from an `acos` sunrise/sunset formula, so midnight-sun and
/// polar-night geometries return ordinary negative/positive angles
/// instead of NaN. The `asin` argument is clamped to [-1, 1] against
/// floating-point drift at the poles/zenith.
///
/// The result is the geometric elevation of the Sun's centre: no
/// atmospheric refraction or semidiameter correction is applied, so
/// almanac sunrise (upper limb on the apparent horizon) corresponds to
/// roughly -0.83 degrees here. The context mask thresholds at 0 degrees
/// exactly as spec S2.4 states. Accuracy claim is scoped to what the
/// tests support: agreement within ~0.15 deg with published solstice/
/// equinox altitudes at the tested instants, and solar-noon timing
/// within 2 minutes at the equation-of-time extrema (Feb 11 / Nov 3).
/// No general 0.01 deg accuracy is claimed.
///
/// Throws [ArgumentError] for non-finite coordinates or latitude outside
/// [-90, 90] / longitude outside [-180, 180].
double solarElevationDeg({required double latDeg, required double lonDeg, required int utcMs}) {
  _validateCoordinates(latDeg, lonDeg);

  final julianDay = utcMs / _msPerDay + 2440587.5;
  final julianCentury = (julianDay - 2451545) / 36525;
  final sun = _sunPosition(julianCentury);

  final utcMinutesOfDay = (utcMs % _msPerDay) / _msPerMinute;
  final trueSolarTimeMin = (utcMinutesOfDay + sun.equationOfTimeMin + 4 * lonDeg) % 1440;
  final hourAngleRad = (trueSolarTimeMin / 4 - 180) * math.pi / 180;
  final latRad = latDeg * math.pi / 180;

  final sinElevation =
      math.sin(latRad) * math.sin(sun.declinationRad) +
      math.cos(latRad) * math.cos(sun.declinationRad) * math.cos(hourAngleRad);
  final clamped = sinElevation.clamp(-1.0, 1.0);
  return math.asin(clamped) * 180 / math.pi;
}
