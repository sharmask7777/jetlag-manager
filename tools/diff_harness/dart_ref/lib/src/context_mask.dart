import 'dart:math' as math;

import 'package:circadian_engine_dart_ref/src/models.dart';
import 'package:circadian_engine_dart_ref/src/solar_ephemeris.dart';

/// Feasible illuminance bounds for one context (spec S2.4).
///
/// [minLux]/[maxLux] bound every prescription in the context.
/// [avoidLightFloorLux] is the separate floor that applies only when the
/// solver prescribes AVOID_LIGHT: in AIRPORT_TRANSIT it is 50 lux
/// (sunglasses safety floor) even though the general minimum is 0.
class ContextLuxBounds {
  const new({required this.minLux, required this.maxLux, required this.avoidLightFloorLux});

  /// Minimum feasible illuminance in lux.
  final double minLux;

  /// Maximum feasible illuminance in lux.
  final double maxLux;

  /// Floor (lux) specifically for AVOID_LIGHT prescriptions.
  final double avoidLightFloorLux;
}

/// 15-minute control grid slot duration in milliseconds (Module 2 / 5).
const int controlSlotMs = 900000;

/// Stage 0 compiled feasibility masks for one 15-minute slot.
class SlotFeasibility {
  const new({
    required this.env,
    required this.canSleep,
    required this.canNap,
    required this.canBrightLight,
    required this.canDarkGlasses,
    required this.canMelatonin,
    required this.canCaffeine,
    required this.iAmbLux,
    required this.kappaSpec,
  });

  final ContextEnv env;
  final bool canSleep;
  final bool canNap;
  final bool canBrightLight;
  final bool canDarkGlasses;
  final bool canMelatonin;
  final bool canCaffeine;
  final double iAmbLux;
  final double kappaSpec;
}

/// Context classification and constraints for one 15-minute slot
/// (spec S2.4 "Practicality Filter" mask).
///
/// Window convention: every window is half-open [start, end) anchored on
/// the slot's absolute UTC instant, so a block starting at dep+30m is
/// IN_FLIGHT and a block starting at arr is post-arrival transit.
/// Transit windows are [dep-120m, dep) and [arr, arr+60m); the aircraft
/// windows are [dep, dep+30m) and [arr-30m, arr) (TAKEOFF_LANDING) and
/// [dep+30m, arr-30m) (IN_FLIGHT). Global precedence, independent of
/// leg list order: TAKEOFF_LANDING of any leg wins over IN_FLIGHT of
/// any leg, which wins over transit windows (a traveller still on a
/// landing aircraft is not yet in the next airport). This also keeps
/// sub-60-minute flights entirely in TAKEOFF_LANDING.
///
/// Outside every flight window the slot is GROUND_DAY when the solar
/// elevation is > 0 degrees and GROUND_NIGHT otherwise (spec S2.4).
abstract final class ContextMask {
  /// Pre-departure transit window length before departure.
  static const int transitBeforeDepMs = 120 * 60 * 1000;

  /// Post-arrival transit window length after arrival.
  static const int transitAfterArrMs = 60 * 60 * 1000;

  /// Takeoff/landing window at each end of a flight.
  static const int takeoffLandingMs = 30 * 60 * 1000;

  /// Contexts where SLEEP is forbidden (spec S2.4 + FR-12).
  static const Set<ContextEnv> sleepForbiddenContexts = {
    ContextEnv.airportTransit,
    ContextEnv.takeoffLanding,
  };

  /// Contexts where MELATONIN is forbidden (spec S2.4 + FR-12).
  static const Set<ContextEnv> melatoninForbiddenContexts = {
    ContextEnv.airportTransit,
    ContextEnv.takeoffLanding,
  };

  /// Classifies the slot starting at [slotUtc] (any zone; the absolute
  /// instant is used) against [legs], falling back to the solar
  /// day/night classification at ([lat], [lon]) on the ground.
  ///
  /// Throws [ArgumentError] for non-finite coordinates or latitude
  /// outside [-90, 90] / longitude outside [-180, 180].
  static ContextEnv forSlot({
    required DateTime slotUtc,
    required List<FlightLegUtc> legs,
    required double lat,
    required double lon,
  }) {
    _validateCoordinates(lat, lon);
    final slotMs = slotUtc.millisecondsSinceEpoch;
    // Global precedence, independent of leg list order: takeoff/landing
    // of any leg, then in-flight of any leg, then transit of any leg.
    for (final leg in legs) {
      if (_isTakeoffOrLanding(slotMs, leg)) {
        return ContextEnv.takeoffLanding;
      }
    }
    for (final leg in legs) {
      if (_isInFlight(slotMs, leg)) {
        return ContextEnv.inFlight;
      }
    }
    for (final leg in legs) {
      if (_isTransit(slotMs, leg)) {
        return ContextEnv.airportTransit;
      }
    }
    final elevationDeg = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: slotMs);
    return elevationDeg > 0 ? ContextEnv.groundDay : ContextEnv.groundNight;
  }

  /// Feasible lux bounds for [env] (spec S2.4).
  ///
  /// GROUND_DAY: min 5 lux; max `clamp(10000 * sin(elevation), 500,
  /// 10000)` lux, so [elevationDeg] is required by meaning for that
  /// context (it defaults to 0 and is ignored for the others, but must
  /// always be finite). GROUND_NIGHT: [0, 500]. IN_FLIGHT: [0, 300].
  /// The spec gives no numeric cap for AIRPORT_TRANSIT (only the 50 lux
  /// AVOID_LIGHT floor) or TAKEOFF_LANDING ("ambient cabin light"); the
  /// builder calls here are a 10000 lux ceiling for transit (the same
  /// physical maximum used for daylight) and the 300 lux cabin cap for
  /// takeoff/landing (mirroring IN_FLIGHT).
  static ContextLuxBounds luxBounds(ContextEnv env, {double elevationDeg = 0}) {
    if (!elevationDeg.isFinite) {
      throw ArgumentError.value(elevationDeg, 'elevationDeg', 'must be finite');
    }
    return switch (env) {
      ContextEnv.groundDay => ContextLuxBounds(
        minLux: 5,
        maxLux: _dayMaxLux(elevationDeg),
        avoidLightFloorLux: 0,
      ),
      ContextEnv.groundNight => const ContextLuxBounds(
        minLux: 0,
        maxLux: 500,
        avoidLightFloorLux: 0,
      ),
      ContextEnv.airportTransit => const ContextLuxBounds(
        minLux: 0,
        maxLux: 10000,
        avoidLightFloorLux: 50,
      ),
      ContextEnv.inFlight => const ContextLuxBounds(minLux: 0, maxLux: 300, avoidLightFloorLux: 0),
      ContextEnv.takeoffLanding => const ContextLuxBounds(
        minLux: 0,
        maxLux: 300,
        avoidLightFloorLux: 0,
      ),
    };
  }

  /// Whether SLEEP is forbidden in [env] (see [sleepForbiddenContexts]).
  static bool sleepForbidden(ContextEnv env) => sleepForbiddenContexts.contains(env);

  /// Whether MELATONIN is forbidden in [env] (FR-12).
  static bool melatoninForbidden(ContextEnv env) => melatoninForbiddenContexts.contains(env);

  /// Stage 0 feasibility mask compilation for one 15-min slot.
  static SlotFeasibility compileSlot({
    required ContextEnv env,
    required double elevationDeg,
    required bool inSleepOpportunity,
    required bool anchorBusinessWake,
    required bool clinicalMelatoninAllowed,
    required bool clinicalPhoticAllowed,
  }) {
    final bounds = luxBounds(env, elevationDeg: elevationDeg);
    final sleepOk =
        !sleepForbidden(env) &&
        !anchorBusinessWake &&
        (inSleepOpportunity || env == ContextEnv.inFlight);
    final napOk = !sleepForbidden(env) && !anchorBusinessWake;
    final brightOk = clinicalPhoticAllowed && bounds.maxLux >= 250.0;
    final melOk = clinicalMelatoninAllowed && !melatoninForbidden(env);
    final kappa = (env == ContextEnv.groundDay || env == ContextEnv.airportTransit) ? 0.95 : 0.45;
    return SlotFeasibility(
      env: env,
      canSleep: sleepOk,
      canNap: napOk,
      canBrightLight: brightOk,
      canDarkGlasses: env != ContextEnv.groundNight,
      canMelatonin: melOk,
      canCaffeine: env == ContextEnv.inFlight || !sleepOk,
      iAmbLux: bounds.maxLux,
      kappaSpec: kappa,
    );
  }

  static void _validateCoordinates(double lat, double lon) {
    if (!lat.isFinite || lat < -90 || lat > 90) {
      throw ArgumentError.value(lat, 'lat', 'must be finite and in [-90, 90]');
    }
    if (!lon.isFinite || lon < -180 || lon > 180) {
      throw ArgumentError.value(lon, 'lon', 'must be finite and in [-180, 180]');
    }
  }

  static bool _isTakeoffOrLanding(int slotMs, FlightLegUtc leg) {
    if (slotMs < leg.depUtcMs || slotMs >= leg.arrUtcMs) {
      return false;
    }
    return slotMs < leg.depUtcMs + takeoffLandingMs || slotMs >= leg.arrUtcMs - takeoffLandingMs;
  }

  static bool _isInFlight(int slotMs, FlightLegUtc leg) {
    return slotMs >= leg.depUtcMs + takeoffLandingMs && slotMs < leg.arrUtcMs - takeoffLandingMs;
  }

  static bool _isTransit(int slotMs, FlightLegUtc leg) {
    final beforeDep = slotMs >= leg.depUtcMs - transitBeforeDepMs && slotMs < leg.depUtcMs;
    final afterArr = slotMs >= leg.arrUtcMs && slotMs < leg.arrUtcMs + transitAfterArrMs;
    return beforeDep || afterArr;
  }

  static double _dayMaxLux(double elevationDeg) {
    final raw = 10000 * math.sin(elevationDeg * math.pi / 180);
    return raw.clamp(500.0, 10000.0);
  }
}
