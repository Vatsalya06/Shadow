import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../../data/database/database_helper.dart';
import '../../../data/models/activity_log.dart';
import '../../../data/models/voice_print.dart';
import '../sos_service.dart';
import 'dsp/dtw.dart';
import 'dsp/mfcc.dart';
import 'dsp/wave.dart';
import 'voice_input.dart';

/// Records the user saying their chosen safe word once, then triggers an SOS
/// the next time that same voice is heard saying it while listening is on.
///
/// Matching is done fully on-device: the utterance is turned into an MFCC
/// trajectory and compared with the stored fingerprint using dynamic time
/// warping. A low DTW distance means "same phrase + same voice".
class VoiceprintService extends ChangeNotifier {
  VoiceprintService._privateConstructor();
  static final VoiceprintService instance = VoiceprintService._privateConstructor();

  /// The safe word must be heard this many times (in a row) before the SOS
  /// fires. Repetition is the confirmation step, so it fires even when the
  /// user can only whisper.
  static const int requiredRepetitions = 3;

  /// Matches must happen within this window to count as one repetition
  /// sequence; a longer gap starts the count over.
  static const Duration repetitionWindow = Duration(seconds: 10);

  /// Persisted flag so background listening resumes after the activity is
  /// recreated or the app is reopened.
  static const String settingVoiceListening = 'voice_listening_enabled';

  static const MethodChannel _serviceChannel = MethodChannel('shadow/service');

  final MfccExtractor _mfcc = MfccExtractor();
  VoiceInput Function() _inputFactory = () => RecordVoiceInput();

  @visibleForTesting
  set inputFactory(VoiceInput Function() value) => _inputFactory = value;

  /// Where enrollment WAV bytes are written. Defaults to a timestamped file
  /// under Documents/voiceprints; tests inject a temp-dir path.
  @visibleForTesting
  Future<String> Function(List<int> bytes)? wavSaver;

  VoicePrint? _enrolled;

  /// Per-user admission distance learned from two enrollment takes. A real
  /// speaker varies between takes, so a fixed threshold either rejects the
  /// owner or admits strangers; this sits just above their own variation.
  double? _enrolledThreshold;

  /// Speaker-identity profile (cepstral mean/std from enrollment takes).
  /// The keyword DTW alone accepts another person saying the same word;
  /// this profile is the independent "is it the owner" gate.
  List<double>? _speakerMean;
  List<double>? _speakerStd;
  double? _identityThresholdBase;

  bool _listening = false;
  bool _enrolling = false;
  bool _testing = false;
  String _error = '';
  String _statusMessage = '';
  double? _lastScore;
  bool _lastMatched = false;
  double? _lastIdentityScore;
  bool _lastIdentityMatched = false;
  bool _busy = false;

  /// Effective identity threshold (sensitivity-scaled). Infinity when no
  /// speaker profile is enrolled (legacy enrollment before migration).
  double get identityThreshold {
    final base = _identityThresholdBase;
    if (base == null) return double.infinity;
    return base * (0.85 + (1 - _sensitivity) * 0.3);
  }

  bool get hasSpeakerProfile => _speakerMean != null;
  double? get lastIdentityScore => _lastIdentityScore;
  bool get lastIdentityMatched => _lastIdentityMatched;

  /// Scale-free distance between two speaker profiles: each vector is
  /// unit-normalized first, so the result is a direction difference in
  /// [0, 2] rather than a raw magnitude dominated by the largest MFCC
  /// coefficients. Lower = more likely the same speaker.
  static double identityDistance(
    List<double> meanA,
    List<double> stdA,
    List<double> meanB,
    List<double> stdB,
  ) {
    double normalizedSq(List<double> a, List<double> b) {
      double norm(List<double> v) {
        var s = 0.0;
        for (final x in v) {
          s += x * x;
        }
        return math.sqrt(s);
      }

      final na = norm(a);
      final nb = norm(b);
      if (na < 1e-9 || nb < 1e-9) return 0;
      var s = 0.0;
      final n = math.min(a.length, b.length);
      for (var i = 0; i < n; i++) {
        final d = a[i] / na - b[i] / nb;
        s += d * d;
      }
      return s;
    }

    return math.sqrt(
      normalizedSq(meanA, meanB) + 0.25 * normalizedSq(stdA, stdB),
    );
  }

  int _matchStreak = 0;
  DateTime? _streakStartedAt;
  List<List<double>>? _lastLiveFingerprint;

  StreamSubscription<VoiceCapture>? _sub;
  VoiceInput? _activeInput;

  /// DTW distance threshold. Lower = stricter (only the enrolled phrase),
  /// higher = more tolerant. Calibrated on real device audio (2026-09): the
  /// owner repeating the safe word scored ~2.7-3.0. The default (0.7) sits at
  /// ~3.3: tight enough that unrelated speech no longer fires the SOS, with
  /// the banded DTW keeping natural timing variation inside the gate.
  double get threshold => math.max(
        _thresholdFromSensitivity(_sensitivity),
        _enrolledThreshold ?? 0,
      );

  double _sensitivity = 0.7;

  bool get enrolled => _enrolled != null;
  VoicePrint? get enrolledPrint => _enrolled;
  String get safeWord => _enrolled?.safeWord ?? '';
  bool get listening => _listening;
  bool get enrolling => _enrolling;
  bool get testing => _testing;
  String get error => _error;
  String get statusMessage => _statusMessage;
  double? get lastScore => _lastScore;
  bool get lastMatched => _lastMatched;

  /// How many consecutive safe-word repetitions have been heard so far.
  int get matchStreak => _matchStreak;
  int get repetitionsRequired => requiredRepetitions;

  double get sensitivity => _sensitivity;

  void setSensitivity(double value) {
    _sensitivity = value.clamp(0.0, 1.0);
    notifyListeners();
  }

  double _thresholdFromSensitivity(double s) {
    // Calibrated on real device audio (2026-09): the owner repeating the safe
    // word scored ~2.7-3.0 (lower = closer match).
    //   s == 0   (loose)  -> 4.2  (forgiving: pocket/noisy room)
    //   s == 0.7 (default)-> 3.3  (rejects unrelated speech)
    //   s == 1   (strict) -> 2.9  (tightest admission, still fires owner)
    return 2.9 + ((1 - s) * 1.3);
  }

  bool _matchScore(double score) => score <= threshold;

  /// Strict owner gate: keyword must match AND (when a speaker profile
  /// exists) the live voice must match the enrolled identity profile.
  bool _ownerMatched(double? keywordScore, double? identityScore) {
    if (keywordScore == null || !_matchScore(keywordScore)) return false;
    if (identityScore == null) return true; // legacy enrollment, see initialize()
    return identityScore <= identityThreshold;
  }

  void _resetMatchStreak() {
    _matchStreak = 0;
    _streakStartedAt = null;
    _lastLiveFingerprint = null;
  }

  Future<void> initialize() async {
    try {
      final stored = await DatabaseHelper.instance.getVoicePrint();
      if (stored != null) {
        _enrolled = stored;
        final decoded = _decodeEnrollment(stored.fingerprintJson);
        _enrolledThreshold = decoded.admission;
        _speakerMean = decoded.speakerMean;
        _speakerStd = decoded.speakerStd;
        _identityThresholdBase = decoded.identityThreshold;
        if (_speakerMean == null) {
          await _migrateSpeakerProfileFromWav(stored);
        }
      }
    } catch (e) {
      _error = 'Failed to load voiceprint: $e';
    }
    notifyListeners();
  }

  /// Legacy enrollments predate the speaker profile. The first-take WAV is
  /// saved on disk at enrollment time, so derive a single-take profile from
  /// it and persist a v2 enrollment. Best-effort: on any failure the
  /// keyword-only gate keeps working until the user re-enrolls.
  Future<void> _migrateSpeakerProfileFromWav(VoicePrint stored) async {
    try {
      final file = File(stored.wavPath);
      if (!await file.exists()) return;
      final samples = decodeWavSamples(await file.readAsBytes());
      final profile = _mfcc.extractWithProfile(samples);
      if (profile.frames.length < 8 || profile.mean.isEmpty) return;
      _speakerMean = profile.mean;
      _speakerStd = profile.std;
      _identityThresholdBase = 1.0; // single-take legacy margin
      final decoded = _decodeEnrollment(stored.fingerprintJson);
      final upgraded = VoicePrint(
        id: stored.id,
        safeWord: stored.safeWord,
        wavPath: stored.wavPath,
        fingerprintJson: jsonEncode({
          'version': 2,
          'templates': decoded.templates,
          'threshold': decoded.admission,
          'speaker': {
            'mean': _speakerMean,
            'std': _speakerStd,
            'identityThreshold': _identityThresholdBase,
          },
        }),
        createdAt: stored.createdAt,
      );
      await DatabaseHelper.instance.saveVoicePrint(upgraded);
      _enrolled = upgraded;
    } catch (_) {}
  }

  void clearState() {
    _listening = false;
    _enrolled = null;
    _enrolledThreshold = null;
    _speakerMean = null;
    _speakerStd = null;
    _identityThresholdBase = null;
    _lastIdentityScore = null;
    _lastIdentityMatched = false;
    _lastScore = null;
    _lastMatched = false;
    _error = '';
    _statusMessage = '';
    _resetMatchStreak();
    notifyListeners();
  }

  /// Starts the native microphone foreground service so voice listening keeps
  /// working while the app is backgrounded or the screen is locked.
  Future<void> _setVoiceService(bool active) async {
    try {
      await _serviceChannel.invokeMethod(
        active ? 'startVoiceService' : 'stopVoiceService',
      );
    } catch (_) {}
  }

  Future<void> _persistListening(bool enabled) async {
    try {
      await DatabaseHelper.instance
          .setSetting(settingVoiceListening, enabled.toString());
    } catch (_) {}
  }

  /// Resumes background listening when the app starts or returns to the
  /// foreground, as long as the user had enabled it and a voiceprint exists.
  Future<void> resumeIfEnabled() async {
    if (_listening || !enrolled) return;
    try {
      final stored =
          await DatabaseHelper.instance.getSetting(settingVoiceListening);
      if (stored == 'true') {
        await startListening();
      }
    } catch (_) {}
  }

  /// Records one utterance and stores it together with the [safeWord].
  Future<bool> enroll(String safeWord) async {
    if (safeWord.trim().isEmpty) {
      _error = 'Choose a safe word first.';
      notifyListeners();
      return false;
    }
    if (_busy) return false;
    _busy = true;
    _enrolling = true;
    _error = '';
    _statusMessage = 'Listening… say your safe word now.';
    notifyListeners();

    try {
      final input = _inputFactory();
      _activeInput = input;
      final capture = await input.captureOne();
      if (capture == null || capture.samples.length < 2000) {
        _error = 'Could not hear a clear utterance. Try again in a quiet place.';
        return false;
      }

      final profile1 = _mfcc.extractWithProfile(capture.samples);
      final fingerprint = profile1.frames;
      if (fingerprint.length < 12) {
        _error = 'Utterance too short to analyze.';
        return false;
      }

      // A second take measures how much the owner's own delivery varies and
      // tunes the admission distance to that speaker, so normal variation is
      // accepted without opening the gate to unrelated speech.
      _statusMessage = 'Got it. Say "${safeWord.trim()}" once more to '
          'confirm (this tunes the match to your voice).';
      notifyListeners();

      final second = await _captureSecond(input);
      final templates = <List<List<double>>>[fingerprint];
      double? admission;
      // Speaker-identity profile: averaged over both takes, with the
      // identity threshold learned from how much the owner's own voice
      // moves between takes (same idea as the keyword admission above).
      var speakerMean = profile1.mean;
      var speakerStd = profile1.std;
      var identityThreshold = 1.0;
      if (second != null && second.samples.length >= 2000) {
        final profile2 = _mfcc.extractWithProfile(second.samples);
        final secondFingerprint =
            profile2.frames.length >= 8 ? profile2.frames : null;
        if (secondFingerprint != null) {
          final ratio = secondFingerprint.length / fingerprint.length;
          if (ratio >= 0.6 && ratio <= 1.6) {
            final variation = Dtw.distance(
              _withDeltas(fingerprint),
              _withDeltas(secondFingerprint),
            );
            admission =
                (variation * 1.6 + 1.2).clamp(3.1, 4.2).toDouble();
            templates.add(secondFingerprint);
            if (profile1.mean.length == profile2.mean.length &&
                profile1.mean.isNotEmpty) {
              final interTake = identityDistance(
                profile1.mean,
                profile1.std,
                profile2.mean,
                profile2.std,
              );
              identityThreshold =
                  (interTake * 2.0 + 0.25).clamp(0.35, 1.2).toDouble();
              speakerMean = [
                for (var i = 0; i < profile1.mean.length; i++)
                  (profile1.mean[i] + profile2.mean[i]) / 2,
              ];
              speakerStd = [
                for (var i = 0; i < profile1.std.length; i++)
                  (profile1.std[i] + profile2.std[i]) / 2,
              ];
            }
          }
        }
      }

      final wavBytes = encodeWav(capture.samples, sampleRate: capture.sampleRate);
      final wavPath = await _saveEnrollmentWav(wavBytes);

      final fingerprintJson = jsonEncode({
        'version': 2,
        'templates': templates,
        'threshold': admission,
        'speaker': {
          'mean': speakerMean,
          'std': speakerStd,
          'identityThreshold': identityThreshold,
        },
      });
      final print_ = VoicePrint(
        safeWord: safeWord.trim(),
        wavPath: wavPath,
        fingerprintJson: fingerprintJson,
        createdAt: DateTime.now(),
      );
      await DatabaseHelper.instance.saveVoicePrint(print_);
      _enrolled = print_;
      _enrolledThreshold = admission;
      _speakerMean = speakerMean;
      _speakerStd = speakerStd;
      _identityThresholdBase = identityThreshold;
      _statusMessage = admission != null
          ? 'Voiceprint saved and calibrated to your voice. Say '
              '"${safeWord.trim()}" 3 times within 10 seconds to trigger SOS.'
          : 'Voiceprint saved. Say "${safeWord.trim()}" 3 times within '
              '10 seconds to trigger SOS.';
      return true;
    } catch (e) {
      _error = 'Enrollment failed: $e';
      return false;
    } finally {
      await _stopActiveInput();
      _enrolling = false;
      _busy = false;
      notifyListeners();
    }
  }

  /// Captures one utterance, scores it against the enrolled print without
  /// triggering any SOS. Lets the user calibrate [sensitivity].
  Future<double?> testMatch() async {
    if (!enrolled || _busy) return null;
    _busy = true;
    _testing = true;
    _error = '';
    _statusMessage = 'Listening… say your safe word to test.';
    notifyListeners();

    try {
      final input = _inputFactory();
      _activeInput = input;
      final capture = await input.captureOne();
      if (capture == null) {
        _error = 'No utterance heard.';
        return null;
      }
      final result = _matchCapture(capture.samples);
      final score = result?.keywordScore;
      _lastScore = score;
      _lastIdentityScore = result?.identityScore;
      _lastIdentityMatched = result?.identityScore == null ||
          result!.identityScore! <= identityThreshold;
      _lastMatched = _ownerMatched(score, result?.identityScore);
      _statusMessage = _lastMatched
          ? 'Match! Keyword ${_fmt(score)} (limit ${_fmt(threshold)})'
              '${result?.identityScore != null ? ', voice identity ${_fmt(result!.identityScore)} (limit ${_fmt(identityThreshold)})' : ''}'
          : !_matchScore(score ?? double.infinity) &&
                  score != null
              ? 'No keyword match. Score ${_fmt(score)} (limit ${_fmt(threshold)})'
              : 'Right word, wrong voice. Keyword ${_fmt(score)} passed, '
                  'but identity ${_fmt(result?.identityScore)} is above '
                  'the limit ${_fmt(identityThreshold)} — SOS will not trigger for another person.';
      return score;
    } catch (e) {
      _error = 'Test failed: $e';
      return null;
    } finally {
      _testing = false;
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> setListening(bool enabled) async {
    if (enabled == _listening) return;
    if (enabled) {
      await startListening();
    } else {
      await stopListening();
    }
  }

  Future<void> startListening() async {
    if (_listening || !enrolled) return;
    _error = '';
    _resetMatchStreak();
    _statusMessage =
        'Listening for "$safeWord"… say it $requiredRepetitions times to '
        'trigger.';
    _lastScore = null;

    try {
      final input = _inputFactory();
      _activeInput = input;
      await input.start();
      await _setVoiceService(true);
      await _persistListening(true);
      _listening = true;
      notifyListeners();
      _sub = input.utterances().listen((capture) async {
        pendingCaptures++;
        try {
          final result = _matchCapture(capture.samples);
          if (result == null) {
            _resetMatchStreak();
            _lastScore = null;
            _lastIdentityScore = null;
            _lastMatched = false;
            _statusMessage = 'Could not hear a full word — say the safe word '
                'again a bit louder or clearer.';
            notifyListeners();
            return;
          }
          final fingerprint = result.frames;
          final score = result.keywordScore;
          _lastScore = score;
          _lastIdentityScore = result.identityScore;
          _lastIdentityMatched = result.identityScore == null ||
              result.identityScore! <= identityThreshold;
          _lastMatched = _ownerMatched(score, result.identityScore);
          if (score == null) {
            _resetMatchStreak();
            _statusMessage = 'That did not sound like the safe word — try '
                'again.';
            notifyListeners();
            return;
          }
          if (!_lastMatched) {
            _resetMatchStreak();
            _statusMessage = _matchScore(score) && !_lastIdentityMatched
                ? 'Safe word heard, but not in your voice — SOS not triggered.'
                : 'Heard speech, but it did not match your voiceprint.';
            notifyListeners();
            return;
          }

          // Confirmation by repetition: the safe word must be heard
          // [requiredRepetitions] times in a row. Even a whisper counts, so
          // the count (not volume) is what fires the SOS.
          final now = DateTime.now();
          final continuing = _streakStartedAt != null &&
              now.difference(_streakStartedAt!) <= repetitionWindow;

          // Repetitions must also resemble each other. This rejects random
          // noise that happens to score under the threshold once: three
          // unrelated sounds are extremely unlikely to be consistent.
          if (continuing && _lastLiveFingerprint != null) {
            final agreement = Dtw.distance(
              _withDeltas(_lastLiveFingerprint!),
              _withDeltas(fingerprint),
            );
            if (agreement > threshold * 1.8) {
              _matchStreak = 1;
              _streakStartedAt = now;
              _lastLiveFingerprint = fingerprint;
              _lastMatched = false;
              _statusMessage = 'Heard the safe word, but it differed from the '
                  'previous repetition — starting over '
                  '(1/$requiredRepetitions).';
              notifyListeners();
              return;
            }
          }

          if (!continuing) {
            _matchStreak = 1;
            _streakStartedAt = now;
          } else {
            _matchStreak++;
          }
          _lastLiveFingerprint = fingerprint;

          if (_matchStreak < requiredRepetitions) {
            _statusMessage = 'Safe word heard $_matchStreak/'
                '$requiredRepetitions — say it again '
                '(score ${_fmt(score)}).';
            notifyListeners();
            return;
          }

          _statusMessage = 'SAFE WORD HEARD $requiredRepetitions× — '
              'activating SOS (score ${_fmt(score)})';
          notifyListeners();
          await _triggerSos();
          await stopListening();
        } finally {
          pendingCaptures--;
        }
      }, onError: (Object e) {
        _error = 'Listening error: $e';
        _statusMessage = 'Voice listening stopped because microphone capture '
            'failed.';
        notifyListeners();
        unawaited(stopListening());
      });
    } catch (e) {
      _error = 'Could not start listening: $e';
      _statusMessage = 'Voice SOS could not start. Check microphone access '
          'and try again.';
      _listening = false;
      await _stopActiveInput();
      await _setVoiceService(false);
      await _persistListening(false);
      notifyListeners();
    }
  }

  Future<void> stopListening() async {
    _listening = false;
    _resetMatchStreak();
    await _sub?.cancel();
    _sub = null;
    await _stopActiveInput();
    await _setVoiceService(false);
    await _persistListening(false);
    notifyListeners();
  }

  Future<VoiceCapture?> _captureSecond(VoiceInput input) async {
    try {
      return await input.captureOne();
    } catch (_) {
      return null;
    }
  }

  Future<void> _stopActiveInput() async {
    final input = _activeInput;
    _activeInput = null;
    if (input != null) {
      try {
        await input.dispose();
      } catch (_) {}
    }
  }

  /// Scores one utterance on both gates: keyword DTW distance against the
  /// enrolled templates, and speaker-identity distance against the enrolled
  /// cepstral profile. Returns null for utterances too short to analyze.
  ({List<List<double>> frames, double? keywordScore, double? identityScore})
      ? _matchCapture(List<double> samples) {
    final profile = _mfcc.extractWithProfile(samples);
    if (profile.frames.length < 8) return null;
    final keywordScore = _scoreFingerprint(profile.frames);
    double? identityScore;
    final mean = _speakerMean;
    final std = _speakerStd;
    if (mean != null && std != null && profile.mean.length == mean.length) {
      identityScore = identityDistance(
        profile.mean,
        profile.std,
        mean,
        std,
      );
    }
    return (
      frames: profile.frames,
      keywordScore: keywordScore,
      identityScore: identityScore,
    );
  }

  /// Appends frame-to-frame MFCC deltas. Absolute coefficients describe the
  /// vowels; deltas describe how they transition, so unrelated speech (and
  /// especially reversed/played-back audio) scores much farther away without
  /// changing what is stored on disk.
  static List<List<double>> _withDeltas(List<List<double>> frames) {
    if (frames.length < 3) return frames;
    final out = <List<double>>[];
    for (var i = 0; i < frames.length; i++) {
      final prev = frames[i == 0 ? 0 : i - 1];
      final next = frames[i == frames.length - 1 ? i : i + 1];
      final row = <double>[...frames[i]];
      for (var d = 0; d < frames[i].length; d++) {
        row.add((next[d] - prev[d]) * 2.0);
      }
      out.add(row);
    }
    return out;
  }

  /// Decodes either the legacy single-template JSON (a list of MFCC frames)
  /// or the newer `{templates: [...], threshold: n}` object written by
  /// two-take enrollment.
  ({List<List<List<double>>> templates,
    double? admission,
    List<double>? speakerMean,
    List<double>? speakerStd,
    double? identityThreshold}) _decodeEnrollment(String json) {
    List<List<double>> parseTemplate(dynamic raw) => (raw as List<dynamic>)
        .map((row) => (row as List<dynamic>)
            .map((v) => (v as num).toDouble())
            .toList())
        .toList();
    List<double>? parseVector(dynamic raw) => raw is List
        ? raw.map((v) => (v as num).toDouble()).toList()
        : null;

    final decoded = jsonDecode(json);
    if (decoded is Map) {
      final rawTemplates = decoded['templates'];
      final templates = rawTemplates is List
          ? rawTemplates
              .whereType<List<dynamic>>()
              .map(parseTemplate)
              .where((t) => t.length >= 12)
              .toList()
          : <List<List<double>>>[];
      final admission = (decoded['threshold'] as num?)?.toDouble();
      final speaker = decoded['speaker'];
      return (
        templates: templates,
        admission: admission,
        speakerMean: speaker is Map ? parseVector(speaker['mean']) : null,
        speakerStd: speaker is Map ? parseVector(speaker['std']) : null,
        identityThreshold:
            speaker is Map ? (speaker['identityThreshold'] as num?)?.toDouble() : null,
      );
    }
    return (
      templates: [parseTemplate(decoded)],
      admission: null,
      speakerMean: null,
      speakerStd: null,
      identityThreshold: null,
    );
  }

  double? _scoreFingerprint(List<List<double>> fingerprint) {
    final enrolled = _enrolled;
    if (enrolled == null || fingerprint.isEmpty) return null;

    try {
      final enrollment = _decodeEnrollment(enrolled.fingerprintJson);
      if (enrollment.templates.isEmpty) return null;
      final live = _withDeltas(fingerprint);

      final scores = <double>[];
      for (final template in enrollment.templates) {
        // The safe word is short and repeatable, so a wildly different length
        // is not the safe word. Instead of a hard reject (which dropped
        // clipped/mumbled repetitions entirely), only absurd mismatches are
        // excluded here; anything moderately off still scores but is penalized
        // for its length so it needs to be clearly better on content.
        final ratio = fingerprint.length / template.length;
        if (ratio < 0.35 || ratio > 2.6) continue;

        final distance = Dtw.distance(_withDeltas(template), live);
        final deviation = ratio < 0.5
            ? (0.5 - ratio)
            : (ratio > 1.8 ? ratio - 1.8 : 0.0);
        scores.add(distance + 5.0 * deviation);
      }

      if (scores.isEmpty) return null;
      if (scores.length == 1) return scores.single;

      scores.sort();
      // Blend the best template with the median so one unusually good (or bad)
      // take cannot decide the outcome alone.
      return 0.5 * scores.first + 0.5 * _median(scores);
    } catch (_) {
      return null;
    }
  }

  static double _median(List<double> sorted) {
    if (sorted.isEmpty) return 0;
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return (sorted[mid - 1] + sorted[mid]) / 2;
  }

  Future<String> _saveEnrollmentWav(List<int> bytes) async {
    final saver = wavSaver;
    if (saver != null) return saver(bytes);

    final dir = await getApplicationDocumentsDirectory();
    final folder =
        Directory('${dir.path}${Platform.pathSeparator}voiceprints');
    await folder.create(recursive: true);
    final stamp =
        DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    final wavPath =
        '${folder.path}${Platform.pathSeparator}voiceprint_$stamp.wav';
    await File(wavPath).writeAsBytes(bytes, flush: true);
    return wavPath;
  }

  @visibleForTesting
  int pendingCaptures = 0;

  /// Stops now-pending capture processing (test quiescence). Tests wait here
  /// instead of racing fixed wall-clock delays against score/SOS side effects.
  @visibleForTesting
  Future<void> flushCaptures(
      {Duration timeout = const Duration(seconds: 2)}) async {
    final deadline = DateTime.now().add(timeout);
    while (pendingCaptures > 0) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('capture processing did not settle: '
            '$pendingCaptures still pending after $timeout');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    await stopListening();
    _enrolled = null;
    _enrolledThreshold = null;
    _speakerMean = null;
    _speakerStd = null;
    _identityThresholdBase = null;
    _lastIdentityScore = null;
    _lastIdentityMatched = false;
    _busy = false;
    _enrolling = false;
    _testing = false;
    _lastScore = null;
    _lastMatched = false;
    _error = '';
    _statusMessage = '';
    _activeInput = null;
    _resetMatchStreak();
  }

  Future<void> _triggerSos() async {
    if (SosService.instance.phase == SosPhase.activated) return;

    await SosService.instance.activateSOS(
      message: 'Voice SOS matched safe word "$safeWord"',
      quickEvidence: true,
    );
    await DatabaseHelper.instance.insertActivityLog(
      ActivityLog(
        type: 'voice_sos',
        detail: 'Voice SOS triggered by safe word "$safeWord" '
            '($requiredRepetitions repetitions)',
      ),
    );
  }

  /// Clears the enrolled print and switches the UI back to enrollment so a
  /// new safe word / voice can be recorded.
  Future<void> reEnroll() async {
    await stopListening();
    _enrolled = null;
    _enrolledThreshold = null;
    _speakerMean = null;
    _speakerStd = null;
    _identityThresholdBase = null;
    _lastIdentityScore = null;
    _lastIdentityMatched = false;
    _error = '';
    _statusMessage = '';
    _lastScore = null;
    _lastMatched = false;
    _resetMatchStreak();
    notifyListeners();
  }

  Future<void> removeEnrollment() async {
    await stopListening();
    final print_ = _enrolled;
    _enrolled = null;
    _enrolledThreshold = null;
    _speakerMean = null;
    _speakerStd = null;
    _identityThresholdBase = null;
    _lastIdentityScore = null;
    _lastIdentityMatched = false;
    _error = '';
    _statusMessage = '';
    _lastScore = null;
    _lastMatched = false;
    _resetMatchStreak();
    await DatabaseHelper.instance.clearVoicePrints();
    if (print_ != null && print_.wavPath.isNotEmpty) {
      try {
        final f = File(print_.wavPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    notifyListeners();
  }

  String _fmt(double? value) => value == null ? '-' : value.toStringAsFixed(2);

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}