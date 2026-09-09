import 'dart:async';

import 'package:flutter/foundation.dart';

import 'anomaly_models.dart';

/// Tuning knobs for the anomaly reasoning engine.
class AnomalyConfig {
  const AnomalyConfig({
    this.eliminationFloor = 0.05,
    this.coercionFloor = 0.02,
    this.minConfirmations = 3,
    this.cautionThreshold = 0.45,
    this.highRiskThreshold = 0.70,
    this.criticalThreshold = 0.90,
    this.verificationTimeout = const Duration(seconds: 12),
  });

  /// Explanations whose normalized probability drops below this are
  /// eliminated (when the evidence is not coercion-protected).
  final double eliminationFloor;

  /// Coercion-protected danger explanations are demoted to at most this
  /// floor instead of being eliminated while observing.
  final double coercionFloor;

  /// Consecutive supporting observations required before an escalation
  /// candidate may advance (the "commitment rate" gate).
  final int minConfirmations;

  final double cautionThreshold;
  final double highRiskThreshold;
  final double criticalThreshold;

  /// How long a verification prompt may stay unanswered before it counts as
  /// "not confirmed" and escalates.
  final Duration verificationTimeout;
}

/// A small result describing the current leading concern.
class AnomalyAssessment {
  const AnomalyAssessment({
    required this.explanation,
    required this.probability,
    required this.normalizedCredibility,
    required this.confirmed,
  });

  final AnomalyExplanation explanation;
  final double probability;
  final double normalizedCredibility;
  final int confirmed;
}

/// The reasoning core: competing explanations, sequential elimination,
/// commitment-rate-gated escalation, per-step verification and a manual
/// silent-observe override.
class AnomalyEngine extends ChangeNotifier {
  AnomalyEngine({
    AnomalyConfig config = const AnomalyConfig(),
  }) : _config = config; // ignore: prefer_initializing_formals

  final AnomalyConfig _config;
  final List<AnomalyExplanation> _explanations = _seedHypotheses();

  SafetyLevel _level = SafetyLevel.safe;
  bool _manualOverride = false;
  bool _verifying = false;
  ExplanationId? _verifyingFor;
  SafetyLevel? _verifyingTarget;
  Timer? _verifyTimer;
  bool _criticalFired = false;
  String _lastEvent = 'Idle. No observations yet.';
  List<AnomalyObservation> _history = [];

  /// Production hooks (set by the wiring layer in main.dart).
  Future<void> Function(SafetyLevel from, ExplanationId why)?
      onVerificationRequired;
  Future<void> Function(ExplanationId why)? onCriticalSos;

  AnomalyConfig get config => _config;

  SafetyLevel get level => _level;
  bool get manualOverride => _manualOverride;
  bool get verifying => _verifying;
  ExplanationId? get verifyingFor => _verifyingFor;
  SafetyLevel? get verifyingTarget => _verifyingTarget;
  String get lastEvent => _lastEvent;

  List<AnomalyExplanation> get explanations =>
      List.unmodifiable(_explanations);

  List<AnomalyObservation> get history => List.unmodifiable(_history);

  static List<AnomalyExplanation> _seedHypotheses() {
    return [
      AnomalyExplanation(
        id: ExplanationId.normal,
        label: ExplanationId.normal.label,
        prior: 0.85,
      ),
      AnomalyExplanation(
        id: ExplanationId.routeDeviation,
        label: ExplanationId.routeDeviation.label,
        prior: 0.05,
      ),
      AnomalyExplanation(
        id: ExplanationId.abnormalStop,
        label: ExplanationId.abnormalStop.label,
        prior: 0.03,
      ),
      AnomalyExplanation(
        id: ExplanationId.missedCheckIn,
        label: ExplanationId.missedCheckIn.label,
        prior: 0.06,
      ),
      AnomalyExplanation(
        id: ExplanationId.explicitSos,
        label: ExplanationId.explicitSos.label,
        prior: 0.01,
      ),
    ];
  }

  AnomalyExplanation explanationFor(ExplanationId id) =>
      _explanations.firstWhere((e) => e.id == id);

  /// Normalized probability mass of a live hypothesis.
  double _normalized(AnomalyExplanation e) {
    final total = _liveTotal();
    return total <= 0 ? 0 : e.commitment / total;
  }

  double _liveTotal() {
    var total = 0.0;
    for (final e in _explanations) {
      if (!e.eliminated) total += e.commitment;
    }
    return total;
  }

  /// Clears every observation and restarts from the priors.
  void reset() {
    _verifyTimer?.cancel();
    _verifyTimer = null;
    _verifying = false;
    _verifyingFor = null;
    _verifyingTarget = null;
    _criticalFired = false;
    _level = SafetyLevel.safe;
    _manualOverride = false;
    _history = [];
    for (final e in _explanations) {
      e.resetBelief();
      e.eliminated = false;
      e.evidenceLog = [];
    }
    _lastEvent = 'Monitoring reset.';
    notifyListeners();
  }

  /// Silence notifications / escalation while still observing. Explicit SOS
  /// still fires (that is a direct user action, not an automatic verdict).
  void setManualOverride(bool enabled) {
    if (_manualOverride == enabled) return;
    _manualOverride = enabled;
    if (enabled) {
      _cancelVerification();
      _lastEvent =
          'Manual override ON — observing silently; automatic prompts and '
          'SOS are suppressed.';
    } else {
      _lastEvent = 'Manual override OFF — verification resumes at current level.';
      // Surface anything that already deserves attention.
      _maybeEscalate();
    }
    notifyListeners();
  }

  /// Feed one observation into the reasoning loop.
  void ingest(AnomalyObservation observation) {
    _history = [..._history, observation];

    if (observation is ExplicitSosObservation) {
      _forceCritical(observation.reason);
      notifyListeners();
      return;
    }

    _applyLikelihoods(observation);
    _eliminateSequential(observation);
    _updateTrendCounters(observation);
    _maybeEscalate();
    notifyListeners();
  }

  /// Multiply each live hypothesis' commitment by P(obs | hypothesis).
  void _applyLikelihoods(AnomalyObservation observation) {
    for (final e in _explanations) {
      if (e.eliminated) continue;
      final likelihood = observation.likelihoodFor(e.id);
      if (likelihood <= 0) {
        e.commitment = 0;
        continue;
      }
      e.commitment *= likelihood.clamp(0.0001, 1.0);
    }
  }

  /// Sequential elimination: explanations that can no longer explain the
  /// evidence are dropped from the live set.
  ///
  /// A coercible observation (a forced "I'm safe") or an active manual
  /// override can demote a danger explanation but never eliminate it — the
  /// same observation could have been made under coercion.
  void _eliminateSequential(AnomalyObservation observation) {
    final normalizedTotal = _liveTotal();
    if (normalizedTotal <= 0) return;

    final coercibleObservation = observation.canBeCoerced;
    for (final e in _explanations) {
      if (e.eliminated || !e.danger) continue;

      final probability = _normalized(e);
      final impossible = observation.likelihoodFor(e.id) <= 0;

      if (impossible && !coercibleObservation) {
        e.eliminated = true;
        e.commitment = 0;
        _logEvidence(e, 'Impossible under observation — eliminated.');
        continue;
      }

      if (probability < _config.eliminationFloor) {
        if (coercibleObservation || _manualOverride) {
          if (observation.likelihoodFor(e.id) <= 0) {
            // Impossible even though coercion-protected: keep it alive but
            // negligible rather than resurrecting it.
            e.commitment = normalizedTotal * 0.0001;
            _logEvidence(
                e,
                'Impossible under observation but coercion-protected — kept '
                'at trace level.');
          } else {
            // Keep the hypothesis alive near the coercion floor.
            e.commitment = _config.coercionFloor * normalizedTotal;
            _logEvidence(
                e,
                'Demoted to coercion floor (observation could be forced); '
                'still observing.');
          }
        } else {
          e.eliminated = true;
          e.commitment = 0;
          _logEvidence(e, 'Consistent evidence exhausted — eliminated.');
        }
      }
    }
  }

  void _updateTrendCounters(AnomalyObservation observation) {
    for (final e in _explanations) {
      if (e.eliminated) continue;
      final likelihood = observation.likelihoodFor(e.id);
      if (likelihood >= 0.5) {
        e.confirmed++;
        e.refuted = 0;
      } else if (likelihood <= 0.15) {
        e.refuted++;
        e.confirmed = 0;
        _logEvidence(
            e,
            'Contradicted by ${observation.runtimeType.toString()} '
            '(refutations ${e.refuted}).');
      }
    }
  }

  /// Decide whether to escalate, de-escalate or ask for verification.
  void _maybeEscalate() {
    if (_verifying) return; // waiting for the user's answer

    if (!_manualOverride) {
      final target = _targetLevel();
      if (_isDangerous(target) && _shouldAdvance(target)) {
        if (target.severity > _level.severity ||
            target == SafetyLevel.critical) {
          _startVerification();
        } else if (target.severity < _level.severity) {
          _setLevel(target, 'Weakened evidence — de-escalated to $target.');
        }
      } else if (_level != SafetyLevel.safe &&
          !_isDangerous(_targetLevel())) {
        _setLevel(SafetyLevel.safe, 'No live danger explanation — Safe.');
      }
      return;
    }

    // Manual override: track the would-be level for the UI but stay silent.
    final wouldBe = _targetLevel();
    if (_isDangerous(wouldBe) &&
        _shouldAdvance(wouldBe) &&
        wouldBe.severity > _level.severity) {
      _setLevel(wouldBe,
          'Override active — would escalate to $wouldBe if un-muted.');
    }
  }

  bool _isDangerous(SafetyLevel level) =>
      level == SafetyLevel.caution ||
      level == SafetyLevel.highRisk ||
      level == SafetyLevel.critical;

  /// The safety level implied by the strongest live danger explanation.
  SafetyLevel _targetLevel() {
    AnomalyExplanation? lead;
    var leadProb = 0.0;
    for (final e in _explanations) {
      if (e.eliminated || !e.danger) continue;
      final prob = _normalized(e);
      if (prob > leadProb) {
        leadProb = prob;
        lead = e;
      }
    }
    if (lead == null || leadProb < _config.cautionThreshold) {
      return SafetyLevel.safe;
    }
    if (leadProb >= _config.criticalThreshold) return SafetyLevel.critical;
    if (leadProb >= _config.highRiskThreshold) return SafetyLevel.highRisk;
    return SafetyLevel.caution;
  }

  /// The commitment-rate gate: only advance once the leading explanation has
  /// accumulated enough consistent observations, so a single GPS blip or a
  /// long silence never jumps a level on its own.
  bool _shouldAdvance(SafetyLevel target) {
    final lead = _leadingDanger();
    if (lead == null) return false;
    final targetThreshold =
        target == SafetyLevel.critical
            ? _config.criticalThreshold
            : target == SafetyLevel.highRisk
                ? _config.highRiskThreshold
                : _config.cautionThreshold;
    return lead.confirmed >= _config.minConfirmations &&
        _normalized(lead) >= targetThreshold;
  }

  AnomalyExplanation? _leadingDanger() {
    AnomalyExplanation? lead;
    var leadProb = 0.0;
    for (final e in _explanations) {
      if (e.eliminated || !e.danger) continue;
      final prob = _normalized(e);
      if (prob > leadProb) {
        leadProb = prob;
        lead = e;
      }
    }
    return lead;
  }

  /// Fire a verification prompt (check-in) and start the answer timeout.
  void _startVerification() {
    final lead = _leadingDanger();
    if (lead == null) return;
    final target = _targetLevel();

    _verifying = true;
    _verifyingFor = lead.id;
    _verifyingTarget = target;
    _lastEvent =
        'Anomaly "${lead.label}" — verifying before you go to $target.';
    _verifyTimer?.cancel();
    _verifyTimer = Timer(_config.verificationTimeout, () {
      if (_verifying) {
        // Unanswered verification = not confirmed = escalate.
        _resolveVerification(confirmed: true);
      }
    });
    notifyListeners();
    onVerificationRequired?.call(_level, lead.id);
  }

  /// The user answered a verification prompt.
  ///
  /// `safe: true` de-escalates to Safe without hard-eliminating the danger
  /// explanation (it could have been coerced). `false` escalates to the
  /// pending target, and reaching Critical triggers the SOS callback.
  Future<void> resolveVerification({required bool confirmedSafe}) async {
    _verifyTimer?.cancel();
    _verifyTimer = null;
    if (!_verifying) return;
    await _resolveVerification(confirmed: !confirmedSafe);
  }

  Future<void> _resolveVerification({required bool confirmed}) async {
    final forId = _verifyingFor;
    final target = _verifyingTarget;
    _verifying = false;
    _verifyingFor = null;
    _verifyingTarget = null;

    if (!confirmed) {
      for (final e in _explanations) {
        if (e.danger && !e.eliminated) {
          e.resetBelief();
        }
      }
      final lead = explanationFor(ExplanationId.normal);
      lead.confirmed++;
      _level = SafetyLevel.safe;
      _lastEvent = 'Verified safe — situation dismissed, back to Safe.';
      notifyListeners();
      return;
    }

    final escalatedTo = target ?? SafetyLevel.caution;
    _setLevel(
        escalatedTo,
        'Verification NOT confirmed — escalating to $escalatedTo.'
        ' Honest "help" answer routes to Critical.');
    if (_level == SafetyLevel.critical && !_criticalFired && forId != null) {
      _criticalFired = true;
      _lastEvent = 'CRITICAL — SOS required (${forId.label}).';
      await onCriticalSos?.call(forId);
    }
    notifyListeners();
  }

  /// Explicit SOS evidence (panic button / voice safe word) jumps straight to
  /// Critical regardless of override and verification.
  void _forceCritical(String reason) {
    _cancelVerification();
    _setLevel(SafetyLevel.critical, 'Explicit SOS — $reason');
    if (!_criticalFired) {
      _criticalFired = true;
      onCriticalSos?.call(ExplanationId.explicitSos);
    }
  }

  void _setLevel(SafetyLevel level, String event) {
    if (_level != level) {
      _level = level;
    }
    _lastEvent = event;
  }

  void _cancelVerification() {
    _verifyTimer?.cancel();
    _verifyTimer = null;
    _verifying = false;
    _verifyingFor = null;
    _verifyingTarget = null;
  }

  void _logEvidence(AnomalyExplanation e, String line) {
    e.evidenceLog = [line, ...e.evidenceLog];
    if (e.evidenceLog.length > 6) {
      e.evidenceLog = e.evidenceLog.sublist(0, 6);
    }
  }

  /// Leading concern for the UI (null when safe).
  AnomalyAssessment? get assessment {
    if (!_isDangerous(_level)) return null;
    final lead = _leadingDanger();
    if (lead == null) return null;
    return AnomalyAssessment(
      explanation: lead,
      probability: _normalized(lead),
      normalizedCredibility: _normalized(lead),
      confirmed: lead.confirmed,
    );
  }

  @override
  void dispose() {
    _verifyTimer?.cancel();
    super.dispose();
  }
}