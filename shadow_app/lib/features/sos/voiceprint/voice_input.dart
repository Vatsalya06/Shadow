import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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
  /// Starts microphone capture and completes only when the stream is ready.
  Future<void> start();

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
    this.silenceEndMs = 600,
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
              silenceEndMs: 600,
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

  /// How much silence is kept after the last voiced frame so the MFCC window
  /// does not clip the final consonant.
  static const int _tailMs = 50;

  bool get inSpeech => _inSpeech;

  /// Ingest incoming PCM samples. Returns the completed utterance, if any.
  VoiceCapture? addSamples(List<double> samples) {
    _pending.addAll(samples);

    VoiceCapture? result;
    while (_pending.length >= _frameSamples) {
      final frame = _pending.sublist(0, _frameSamples);
      _pending.removeRange(0, _frameSamples);

      final rms = _rms(frame);

      // The ambient floor is only learned from non-speech frames; otherwise a
      // long, loud utterance would drag the floor up and the tail of the same
      // word would read as silence.
      if (!_inSpeech) _updateNoiseFloor(rms);

      // Hysteresis: it is harder to start an utterance than to keep it going,
      // so a dip mid-word (a natural pause between syllables) does not chop
      // the utterance in two, while steady background noise does not start one.
      final startThreshold =
          math.max(_noiseFloor * 2.5, config.absoluteThreshold);
      final continueThreshold =
          math.max(_noiseFloor * 1.5, config.absoluteThreshold * 0.6);
      final threshold = _inSpeech ? continueThreshold : startThreshold;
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
        // Drop the long run of trailing silence the end-of-speech rule waited
        // for, keeping only a short tail.
        final trimmed = _trimTrailingSilence(_speechBuffer);
        result = VoiceCapture(
          samples: trimmed,
          sampleRate: sampleRate,
          duration:
              Duration(milliseconds: trimmed.length * 1000 ~/ sampleRate),
        );
        _resetUtterance();
        break;
      } else if ((ended || tooLong) && !longEnough) {
        _resetUtterance();
      }
    }
    return result;
  }

  /// Trims trailing frames that never rise above the speech-continuation
  /// threshold, keeping a small [ _tailMs] pad of the last voiced frame.
  List<double> _trimTrailingSilence(List<double> buffer) {
    final tail = (sampleRate * _tailMs / 1000).round();
    final continueThreshold =
        math.max(_noiseFloor * 1.5, config.absoluteThreshold * 0.6);

    var lastVoicedEnd = buffer.length;
    for (var end = buffer.length; end > 0; end -= _frameSamples) {
      final start = math.max(0, end - _frameSamples);
      if (_rms(buffer.sublist(start, end)) > continueThreshold) {
        lastVoicedEnd = end;
        break;
      }
    }

    final keep = math.min(buffer.length, lastVoicedEnd + tail);
    if (keep >= buffer.length) return List.of(buffer);
    return buffer.sublist(0, keep);
  }

  void _resetUtterance() {
    _inSpeech = false;
    _speechBuffer.clear();
    _silentPad.clear();
    _silenceSamples = 0;
  }

  void _updateNoiseFloor(double rms) {
    // Rise quickly toward louder ambience, fall slowly so a brief lull does
    // not collapse the floor and let room tone back in as "speech".
    if (rms > _noiseFloor) {
      _noiseFloor += (rms - _noiseFloor) * 0.05;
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
  RecordVoiceInput({this.sampleRate = 16000, int? captureRate})
      : _captureRate = captureRate ?? sampleRate,
        _decoder = PcmStreamDecoder(
          inputRate: captureRate ?? sampleRate,
          outputRate: sampleRate,
        ) {
    _vad = VoiceActivityDetector(
      sampleRate: sampleRate,
      config: _lowVoiceConfig,
    );
  }

  /// Delivery rate of the captures handed to the VAD / matcher (always the
  /// rate the MFCC extractor is calibrated for).
  final int sampleRate;

  /// Rate the microphone stream is actually configured for. Some devices
  /// ignore the requested rate and stream at 44.1/48 kHz; input is resampled
  /// from here to [sampleRate] before analysis.
  final int _captureRate;

  /// Quieter speech must still be captured so the safe word works even when
  /// whispered: the absolute floor is lowered and the frame minimum is kept
  /// short. It is not lowered all the way to the old 0.003 floor because that
  /// let room hum/rustle through as "speech" and produced false matches. The
  /// ambient noise floor still gates real silence (2.5x start rule).
  static const VadConfig _lowVoiceConfig = VadConfig(
    absoluteThreshold: 0.005,
    minSpeechMs: 180,
    silenceEndMs: 600,
  );

  final AudioRecorder _recorder = AudioRecorder();
  late final VoiceActivityDetector _vad;
  final PcmStreamDecoder _decoder;
  final StreamController<VoiceCapture> _utteranceCtrl =
      StreamController.broadcast();
  StreamSubscription<Uint8List>? _sub;
  Completer<VoiceCapture?>? _oneShot;
  bool _streaming = false;

  @override
  Future<void> start() => _ensureStreaming();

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
  Stream<VoiceCapture> utterances() => _utteranceCtrl.stream;

  Future<void> _ensureStreaming() async {
    if (_streaming) return;
    if (!await _recorder.hasPermission()) {
      throw Exception('Microphone permission not granted');
    }

    final stream = await _recorder.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _captureRate,
        numChannels: 1,
      ),
    );
    _streaming = true;
    _sub = stream.listen(_onChunk);
  }

  void _onChunk(Uint8List bytes) {
    final samples = _decoder.decode(bytes);
    if (samples.isEmpty) return;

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

/// Decodes little-endian PCM16 chunks into normalized mono doubles, carrying
/// any odd trailing byte into the next chunk and resampling to [outputRate].
///
/// The `record` plugin delivers audio in arbitrary byte chunks, so a sample
/// can straddle two chunks. Dropping that leftover byte (the old behaviour)
/// shifted every following sample by one byte and garbled the stream — the
/// main reason a clean utterance could score far from the enrollment.
@visibleForTesting
class PcmStreamDecoder {
  PcmStreamDecoder({required this.inputRate, required this.outputRate});

  final int inputRate;
  final int outputRate;
  int? _pendingLowByte;

  /// True while a high byte is buffered waiting for its partner.
  @visibleForTesting
  bool get hasPendingByte => _pendingLowByte != null;

  List<double> decode(Uint8List bytes) {
    var data = bytes;
    final pending = _pendingLowByte;
    if (pending != null) {
      data = Uint8List(bytes.length + 1);
      data[0] = pending;
      data.setRange(1, data.length, bytes);
      _pendingLowByte = null;
    }

    final sampleCount = data.length ~/ 2;
    if (data.length.isOdd) {
      _pendingLowByte = data[data.length - 1];
    }

    final samples = List<double>.filled(sampleCount, 0);
    for (var i = 0; i < sampleCount; i++) {
      final lo = data[i * 2];
      final hi = data[i * 2 + 1];
      final value = (hi << 8) | (lo & 0xff);
      final signed = value >= 32768 ? value - 65536 : value;
      samples[i] = signed / 32768.0;
    }

    if (inputRate == outputRate) return samples;
    return resampleLinear(samples, inputRate, outputRate);
  }
}

/// Linear-interpolation resampler used when the mic streams at a rate other
/// than the 16 kHz the MFCC extractor expects.
@visibleForTesting
List<double> resampleLinear(List<double> input, int fromRate, int toRate) {
  if (fromRate == toRate || input.isEmpty) return List.of(input);
  final outLen = (input.length * toRate / fromRate).round();
  if (outLen <= 0) return const <double>[];

  final out = List<double>.filled(outLen, 0);
  final step = fromRate / toRate;
  final last = input.length - 1;
  for (var i = 0; i < outLen; i++) {
    final srcPos = i * step;
    final idx = srcPos.floor();
    final frac = srcPos - idx;
    final a = input[idx < 0 ? 0 : (idx > last ? last : idx)];
    final nextIdx = idx + 1;
    final b = input[nextIdx < 0 ? 0 : (nextIdx > last ? last : nextIdx)];
    out[i] = a + (b - a) * frac;
  }
  return out;
}