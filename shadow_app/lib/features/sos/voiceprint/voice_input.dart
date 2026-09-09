import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:record/record.dart';

/// A single captured utterance of the enrolled speaker.
class VoiceCapture {
  const VoiceCapture({
    required this.samples,
    required this.sampleRate,
    required this.duration,
  });

  final List<double> samples;
  final int sampleRate;
  final Duration duration;
}

/// Source of voice captures (mic in production, injected in tests).
abstract class VoiceInput {
  /// Records until one clean utterance has been spoken, then returns it.
  Future<VoiceCapture?> captureOne();

  /// Continuously delivers captureOne-style utterances.
  Stream<VoiceCapture> utterances();

  Future<void> stop();
  Future<void> dispose();
}

class VadConfig {
  const VadConfig({
    this.frameMs = 30,
    this.minSpeechMs = 200,
    this.silenceEndMs = 450,
    this.maxUtteranceMs = 4000,
    this.absoluteThreshold = 0.008,
    this.leadingPadMs = 160,
  });

  final int frameMs;
  final int minSpeechMs;
  final int silenceEndMs;
  final int maxUtteranceMs;
  final double absoluteThreshold;
  final int leadingPadMs;
}

/// Frame-by-frame voice activity detector.
///
/// Watches a running PCM stream and, once a burst of voiced energy
/// (louder than the ambient floor) is followed by quiet, returns the
/// utterance samples — including a short leading pad so the MFCC window
/// matches the enrollment even if the user starts a moment earlier/later.
class VoiceActivityDetector {
  VoiceActivityDetector({
    this.sampleRate = 16000,
    VadConfig? config,
  }) : config = config ??
            const VadConfig(
              frameMs: 30,
              minSpeechMs: 200,
              silenceEndMs: 450,
              maxUtteranceMs: 4000,
              absoluteThreshold: 0.008,
              leadingPadMs: 160,
            );

  final int sampleRate;
  final VadConfig config;

  int get _frameSamples => (sampleRate * config.frameMs / 1000).round();
  int get _minSpeechSamples => (sampleRate * config.minSpeechMs / 1000).round();
  int get _silenceEndSamples => (sampleRate * config.silenceEndMs / 1000).round();
  int get _maxUtteranceSamples =>
      (sampleRate * config.maxUtteranceMs / 1000).round();
  int get _leadingPadSamples => (sampleRate * config.leadingPadMs / 1000).round();

  final List<double> _pending = [];
  final List<double> _silentPad = [];
  final List<double> _speechBuffer = [];
  bool _inSpeech = false;
  int _silenceSamples = 0;
  double _noiseFloor = 0;

  bool get inSpeech => _inSpeech;

  /// Ingest incoming PCM samples. Returns the completed utterance, if any.
  VoiceCapture? addSamples(List<double> samples) {
    _pending.addAll(samples);

    VoiceCapture? result;
    while (_pending.length >= _frameSamples) {
      final frame = _pending.sublist(0, _frameSamples);
      _pending.removeRange(0, _frameSamples);

      final rms = _rms(frame);
      _updateNoiseFloor(rms);
      final threshold =
          math.max(_noiseFloor * 3.0, config.absoluteThreshold);
      final voiced = rms > threshold;

      if (!_inSpeech) {
        if (voiced) {
          // Speech just started: carry the preceding quiet samples as a pad.
          _speechBuffer
            ..clear()
            ..addAll(_silentPad)
            ..addAll(frame);
          _silentPad.clear();
          _inSpeech = true;
          _silenceSamples = 0;
        } else {
          _silentPad.addAll(frame);
          if (_silentPad.length > _leadingPadSamples) {
            _silentPad.removeRange(0, _silentPad.length - _leadingPadSamples);
          }
        }
        continue;
      }

      if (voiced) {
        _speechBuffer.addAll(frame);
        _silenceSamples = 0;
      } else {
        _speechBuffer.addAll(frame);
        _silenceSamples += _frameSamples;
      }

      final longEnough = _speechBuffer.length >= _minSpeechSamples;
      final tooLong = _speechBuffer.length >= _maxUtteranceSamples;
      final ended = _silenceSamples >= _silenceEndSamples;

      if ((ended || tooLong) && longEnough) {
        result = VoiceCapture(
          samples: List.of(_speechBuffer),
          sampleRate: sampleRate,
          duration:
              Duration(milliseconds: _speechBuffer.length * 1000 ~/ sampleRate),
        );
        _resetUtterance();
        break;
      } else if ((ended || tooLong) && !longEnough) {
        _resetUtterance();
      }
    }
    return result;
  }

  void _resetUtterance() {
    _inSpeech = false;
    _speechBuffer.clear();
    _silentPad.clear();
    _silenceSamples = 0;
  }

  void _updateNoiseFloor(double rms) {
    if (rms > _noiseFloor) {
      _noiseFloor += (rms - _noiseFloor) * 0.02;
    } else {
      _noiseFloor += (rms - _noiseFloor) * 0.002;
    }
  }

  static double _rms(List<double> frame) {
    var sum = 0.0;
    for (final s in frame) {
      sum += s * s;
    }
    return math.sqrt(sum / frame.length);
  }
}

/// PCM from the device microphone via the `record` plugin streaming API.
class RecordVoiceInput implements VoiceInput {
  RecordVoiceInput({this.sampleRate = 16000});

  final int sampleRate;

  final AudioRecorder _recorder = AudioRecorder();
  final VoiceActivityDetector _vad = VoiceActivityDetector(
    sampleRate: 16000,
  );
  final StreamController<VoiceCapture> _utteranceCtrl =
      StreamController.broadcast();
  StreamSubscription<Uint8List>? _sub;
  Completer<VoiceCapture?>? _oneShot;
  bool _streaming = false;

  @override
  Future<VoiceCapture?> captureOne() async {
    await _ensureStreaming();
    _oneShot = Completer<VoiceCapture?>();
    final capture = await _oneShot!.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => null,
    );
    await stop();
    return capture;
  }

  @override
  Stream<VoiceCapture> utterances() {
    _ensureStreaming();
    return _utteranceCtrl.stream;
  }

  Future<void> _ensureStreaming() async {
    if (_streaming) return;
    if (!await _recorder.hasPermission()) {
      throw Exception('Microphone permission not granted');
    }

    final stream = await _recorder.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
      ),
    );
    _streaming = true;
    _sub = stream.listen(_onChunk);
  }

  void _onChunk(Uint8List bytes) {
    final samples = List<double>.filled(bytes.length ~/ 2, 0);
    for (var i = 0; i < samples.length; i++) {
      final lo = bytes[i * 2];
      final hi = bytes[i * 2 + 1];
      final value = (hi << 8) | (lo & 0xff);
      final signed = value >= 32768 ? value - 65536 : value;
      samples[i] = signed / 32768.0;
    }

    final capture = _vad.addSamples(samples);
    if (capture != null) {
      _utteranceCtrl.add(capture);
      final oneShot = _oneShot;
      if (oneShot != null && !oneShot.isCompleted) {
        oneShot.complete(capture);
      }
    }
  }

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    if (_streaming) {
      try {
        await _recorder.stop();
      } catch (_) {}
      _streaming = false;
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _utteranceCtrl.close();
    await _recorder.dispose();
  }
}