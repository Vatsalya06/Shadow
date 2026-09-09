/// Domain model for the anomaly-explanation engine.
///
/// The engine maintains a set of *competing explanations* for what is
/// happening around the user (normal travel, a route deviation, an abnormal
/// stop, a missed check-in, …). Each carries a probability of being true
/// given everything observed so far. New observations either confirm an
/// explanation, weaken it, or eliminate it outright — so the set of plausible
/// explanations shrinks as evidence accumulates.
library;

/// The current overall safety state.
enum SafetyLevel {
  safe('Safe'),
  caution('Caution'),
  highRisk('High risk'),
  critical('Critical');

  const SafetyLevel(this.label);

  final String label;

  int get severity => index;

  static SafetyLevel fromSeverity(int severity) =>
      switch (severity) {
        <= 0 => safe,
        1 => caution,
        2 => highRisk,
        _ => critical,
      };
}

/// Label of a concrete explanation (hypothesis) the engine reasons about.
enum ExplanationId {
  normal('normal', 'Normal travel'),
  routeDeviation('route_deviation', 'Route deviation'),
  abnormalStop('abnormal_stop', 'Abnormal stop'),
  missedCheckIn('missed_check_in', 'Missed check-in'),
  explicitSos('explicit_sos', 'Explicit SOS signal');

  const ExplanationId(this.dbName, this.label);

  final String dbName;
  final String label;

  bool get danger => this != normal;
}

/// A live hypothesis about what is happening.
class AnomalyExplanation {
  AnomalyExplanation({
    required this.id,
    required this.label,
    required this.prior,
  })  : commitment = prior,
        confirmed = 0,
        refuted = 0,
        eliminated = false,
        evidenceLog = const [];

  final ExplanationId id;
  final String label;

  /// Prior belief (before any observation in this session).
  final double prior;

  /// Current posterior belief. Kept as the un-normalized product of
  /// prior x likelihoods; [AnomalyEngine] normalizes when comparing.
  double commitment;

  /// How many consecutive observations have supported this explanation.
  int confirmed;

  /// How many consecutive observations have contradicted it.
  int refuted;

  /// Whether sequential elimination removed this explanation.
  bool eliminated;

  /// Short human-readable evidence lines (most recent first).
  List<String> evidenceLog;

  bool get danger => id.danger;

  void resetBelief() {
    commitment = prior;
    confirmed = 0;
    refuted = 0;
  }
}

/// A single observation the engine reasons over. Each observation knows how
/// likely it is *given* each explanation — which is what lets the engine
/// sequentially eliminate the explanations that cannot explain what was seen.
///
/// [canBeCoerced] marks observations an attacker could force the user to make
/// (e.g. tapping "I'm safe" under duress). Such observations can never fully
/// eliminate a danger explanation while monitoring is active.
sealed class AnomalyObservation {
  const AnomalyObservation({this.canBeCoerced = false});

  final bool canBeCoerced;

  /// P(observation | explanation). A value of 0 means the observation is
  /// impossible under that explanation.
  double likelihoodFor(ExplanationId id);
}

/// A GPS fix: how far off the expected corridor, whether the phone is moving,
/// and how much the heading is wandering.
class LocationObservation extends AnomalyObservation {
  const LocationObservation({
    required this.offRouteMeters,
    required this.speedMps,
    required this.moving,
    required this.headingWanderDeg,
  });

  final double offRouteMeters;
  final double speedMps;
  final bool moving;
  final double headingWanderDeg;

  @override
  double likelihoodFor(ExplanationId id) {
    switch (id) {
      case ExplanationId.normal:
        if (!moving) return 0.20;
        final off = (offRouteMeters.clamp(0, 1200)) / 1200;
        return 0.95 - 0.90 * off;
      case ExplanationId.routeDeviation:
        // Deviating grows with off-route distance; wandering even inside the
        // corridor still hints at it.
        final off = (offRouteMeters.clamp(0, 600)) / 600;
        final wander = (headingWanderDeg.clamp(0, 180)) / 180;
        final base = 0.10 + 0.80 * off + 0.35 * wander;
        return moving ? base.clamp(0.05, 0.97) : base.clamp(0.03, 0.60);
      case ExplanationId.abnormalStop:
        return moving ? 0.05 : 0.45;
      case ExplanationId.missedCheckIn:
        return 0.01;
      case ExplanationId.explicitSos:
        return 0.0;
    }
  }
}

/// The phone has been stationary for an unusually long time mid-trip.
class StationaryObservation extends AnomalyObservation {
  const StationaryObservation({required this.stationarySeconds});

  final num stationarySeconds;

  @override
  double likelihoodFor(ExplanationId id) {
    final minutes = stationarySeconds / 60.0;
    switch (id) {
      case ExplanationId.normal:
        // Brief pauses are normal; long ones are not.
        return minutes > 12 ? 0.04 : 0.55;
      case ExplanationId.routeDeviation:
        return 0.10;
      case ExplanationId.abnormalStop:
        return (0.35 + 0.60 * (minutes / 20)).clamp(0.10, 0.97);
      case ExplanationId.missedCheckIn:
        return 0.05;
      case ExplanationId.explicitSos:
        return 0.0;
    }
  }
}

/// How a periodic safety check-in went. Confirming "I'm safe" is coercible:
/// an attacker can force the response, so it stays partially consistent with
/// the danger explanations instead of refuting them outright.
class CheckInObservation extends AnomalyObservation {
  const CheckInObservation({
    required this.answeredOnTime,
    required this.confirmedSafe,
  }) : super(canBeCoerced: confirmedSafe);

  final bool answeredOnTime;
  final bool confirmedSafe;

  @override
  double likelihoodFor(ExplanationId id) {
    if (confirmedSafe) {
      // A forced "I'm safe" is observed in every scenario, so it only mildly
      // favours normal travel and never collapses a danger explanation.
      return switch (id) {
        ExplanationId.normal => 0.90,
        ExplanationId.routeDeviation => 0.40,
        ExplanationId.abnormalStop => 0.40,
        ExplanationId.missedCheckIn => 0.45,
        ExplanationId.explicitSos => 0.0,
      };
    }
    // Either not answered (grace expired) or the user said they need help:
    // strongly supports the missed check-in hypothesis.
    return switch (id) {
      ExplanationId.normal => 0.10,
      ExplanationId.routeDeviation => 0.30,
      ExplanationId.abnormalStop => 0.30,
      ExplanationId.missedCheckIn => 0.88,
      ExplanationId.explicitSos => 0.0,
    };
  }
}

/// The user (or another subsystem) explicitly signalled an SOS — e.g. the
/// voice SOS engine matched the safe word, or the panic button was pressed.
/// This is unambiguous, non-coercible evidence.
class ExplicitSosObservation extends AnomalyObservation {
  const ExplicitSosObservation({required this.reason});

  final String reason;

  @override
  double likelihoodFor(ExplanationId id) =>
      id == ExplanationId.explicitSos ? 1.0 : 0.0;
}