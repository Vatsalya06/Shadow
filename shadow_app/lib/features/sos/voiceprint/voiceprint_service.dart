import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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

  final MfccExtractor _mfcc = MfccExtractor();
  VoiceInput Function() _inputFactory = () => RecordVoiceInput();

  @visibleForTesting
  set inputFactory(VoiceInput Function() value) => _inputFactory = value;

  /// Where enrollment WAV bytes are written. Defaults to a timestamped file
  /// under Documents/voiceprints; tests inject a temp-dir path.
  @visibleForTesting
  Future<String> Function(List<int> bytes)? wavSaver;

  VoicePrint? _enrolled;
  bool _listening = false;
  bool _enrolling = false;
  bool _testing = false;
  String _error = '';
  String _statusMessage = '';
  double? _lastScore;
  bool _lastMatched = false;
  bool _busy = false;

  StreamSubscription<VoiceCapture>? _sub;
  VoiceInput? _activeInput;

  /// DTW distance threshold. Lower = stricter (only the enrolled voice),
  /// higher = more tolerant. Calibrated on real device audio (2026-09): the
  /// owner repeating the safe word scored ~2.7-3.0, so the default 0.5
  /// (threshold ~3.7) fires the SOS on a single clear hear while still
  /// tolerating pockets/noisy rooms.
  double get threshold => _thresholdFromSensitivity(_sensitivity);

  double _sensitivity = 0.5;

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

  double get sensitivity => _sensitivity;

  void setSensitivity(double value) {
    _sensitivity = value.clamp(0.0, 1.0);
    notifyListeners();
  }

  double _thresholdFromSensitivity(double s) {
    // Calibrated on real device audio (2026-09): the owner repeating the safe
    // word scored ~2.7-3.0 (lower = closer match). A single clear hear at the
    // default threshold ~3.7 reliably fires; strict (3.0) is the tightest
    // admission that still fires the owner.
    //   s == 0 (loose)  -> 4.4  (forgiving: pocket/noisy room)
    //   s == 1 (strict) -> 3.0  (tightest admission, still fires owner)
    return 3.0 + ((1 - s) * 1.4);
  }

  bool _matchScore(double score) => score <= threshold;

  Future<void> initialize() async {
    try {
      final stored = await DatabaseHelper.instance.getVoicePrint();
      if (stored != null) {
        _enrolled = stored;
      }
    } catch (e) {
      _error = 'Failed to load voiceprint: $e';
    }
    notifyListeners();
  }

  void clearState() {
    _listening = false;
    _enrolled = null;
    _lastScore = null;
    _lastMatched = false;
    _error = '';
    _statusMessage = '';
    notifyListeners();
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

      final fingerprint = _mfcc.extract(capture.samples);
      if (fingerprint.length < 4) {
        _error = 'Utterance too short to analyze.';
        return false;
      }

      final wavBytes = encodeWav(capture.samples, sampleRate: capture.sampleRate);
      final wavPath = await _saveEnrollmentWav(wavBytes);

      final print_ = VoicePrint(
        safeWord: safeWord.trim(),
        wavPath: wavPath,
        fingerprintJson: jsonEncode(fingerprint),
        createdAt: DateTime.now(),
      );
      await DatabaseHelper.instance.saveVoicePrint(print_);
      _enrolled = print_;
      _statusMessage =
          'Voiceprint saved. Say "${safeWord.trim()}" once to trigger SOS.';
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
      final score = _scoreAgainst(capture.samples);
      _lastScore = score;
      _lastMatched = score != null && _matchScore(score);
      _statusMessage = _lastMatched
          ? 'Match! Score ${_fmt(score)} (below ${_fmt(threshold)})'
          : 'No match. Score ${_fmt(score)} (above ${_fmt(threshold)})';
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
    _statusMessage =
        'Listening for your safe word… say it once to trigger.';
    _lastScore = null;
    _listening = true;
    notifyListeners();

    try {
      final input = _inputFactory();
      _activeInput = input;
      _sub = input.utterances().listen((capture) async {
        pendingCaptures++;
        try {
          final score = _scoreAgainst(capture.samples);
          _lastScore = score;
          _lastMatched = score != null && _matchScore(score);
          if (score == null) {
            _statusMessage = 'Utterance ignored (too quiet/short).';
            notifyListeners();
            return;
          }
          if (!_lastMatched) {
            _statusMessage = 'Heard speech, but it did not match your voiceprint.';
            notifyListeners();
            return;
          }

          // Simple trigger: one clear safe-word match fires the SOS.
          _statusMessage =
              'SAFE WORD HEARD — activating SOS (score ${_fmt(score)})';
          notifyListeners();
          await _triggerSos();
          await stopListening();
        } finally {
          pendingCaptures--;
        }
      }, onError: (Object e) {
        _error = 'Listening error: $e';
        notifyListeners();
      });
    } catch (e) {
      _error = 'Could not start listening: $e';
      _listening = false;
      notifyListeners();
    }
  }

  Future<void> stopListening() async {
    _listening = false;
    await _sub?.cancel();
    _sub = null;
    await _stopActiveInput();
    notifyListeners();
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

  double? _scoreAgainst(List<double> samples) {
    final enrolled = _enrolled;
    if (enrolled == null) return null;

    final fingerprint = _mfcc.extract(samples);
    if (fingerprint.length < 4) return null;

    try {
      final stored = (jsonDecode(enrolled.fingerprintJson) as List<dynamic>)
          .map((row) => (row as List<dynamic>).map((v) => (v as num).toDouble()).toList())
          .toList();
      // Ignore very short/long utterances (someone mumbling or rambling).
      if (stored.isEmpty || fingerprint.isEmpty) return null;
      final ratio = fingerprint.length / stored.length;
      if (ratio < 0.4 || ratio > 2.5) return null;
      return Dtw.distance(stored, fingerprint);
    } catch (_) {
      return null;
    }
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
    _busy = false;
    _enrolling = false;
    _testing = false;
    _lastScore = null;
    _lastMatched = false;
    _error = '';
    _statusMessage = '';
    _activeInput = null;
  }

  Future<void> _triggerSos() async {
    if (SosService.instance.phase == SosPhase.activated) return;

    await SosService.instance.activateSOS(
      message: 'Voice SOS matched safe word "$safeWord"',
    );
    await DatabaseHelper.instance.insertActivityLog(
      ActivityLog(
        type: 'voice_sos',
        detail: 'Voice SOS triggered by safe word "$safeWord"',
      ),
    );
  }

  /// Clears the enrolled print and switches the UI back to enrollment so a
  /// new safe word / voice can be recorded.
  Future<void> reEnroll() async {
    await stopListening();
    _enrolled = null;
    _error = '';
    _statusMessage = '';
    _lastScore = null;
    _lastMatched = false;
    notifyListeners();
  }

  Future<void> removeEnrollment() async {
    await stopListening();
    final print_ = _enrolled;
    _enrolled = null;
    _error = '';
    _statusMessage = '';
    _lastScore = null;
    _lastMatched = false;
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