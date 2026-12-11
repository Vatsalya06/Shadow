import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';
import 'package:shadow_safety/features/sos/voiceprint/voice_input.dart';
import 'package:shadow_safety/features/sos/voiceprint/voiceprint_service.dart';

/// Voice SOS service tests. All audio is synthetic (see [_phrase]), so the
/// suite is deterministic and offline — no mic, no network, no plugin.
void main() {
  late Directory tempDir;
  final savedEnrollmentWavs = <List<int>>[];

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = Directory.systemTemp.createTempSync('shadow_voiceprint_test');
    DatabaseHelper.databasePathOverride = tempDir.path;
  });

  setUp(() {
    savedEnrollmentWavs.clear();
    final service = VoiceprintService.instance;
    service.inputFactory = () => FakeVoiceInput(const []);
    service.wavSaver = (bytes) async {
      savedEnrollmentWavs.add(bytes);
      return '${tempDir.path}/enroll.wav';
    };
  });

  tearDown(() async {
    await VoiceprintService.instance.resetForTest();
    SosService.instance.reset();
    await DatabaseHelper.instance.deleteDatabase();
  });

  VoiceCapture cap(List<double> samples) => VoiceCapture(
        samples: samples,
        sampleRate: 16000,
        duration: Duration(milliseconds: samples.length * 1000 ~/ 16000),
      );

  /// A 10%-slower delivery of the same phrase (timing variation).
  VoiceCapture warpedSame() => cap(_resample(_phrase(0), 0.9));

  /// Reversed phrase: same sounds, different order.
  VoiceCapture foreignPhrase() => cap(_phrase(0).reversed.toList());

  /// Unrelated broadband noise — never the safe word, whatever the speaker.
  VoiceCapture noiseCapture() {
    final rng = math.Random(7);
    return cap(
      List<double>.generate(16000, (_) => (rng.nextDouble() - 0.5) * 0.5),
    );
  }

  /// The same phrase with low-level background noise added, as heard in a
  /// noisy room. Each seed varies the noise so repetitions are not identical.
  VoiceCapture noisySame(int noiseSeed) {
    final rng = math.Random(noiseSeed);
    final base = _phrase(0);
    return cap(
      List<double>.generate(
        base.length,
        (i) => base[i] + (rng.nextDouble() - 0.5) * 0.08,
      ),
    );
  }

  group('enrollment', () {
    test('records the utterance, saves the wav and persists a fingerprint',
        () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);

      final ok = await service.enroll('open sesame');
      expect(ok, isTrue);
      expect(service.enrolled, isTrue);
      expect(service.safeWord, 'open sesame');

      // WAV bytes were handed to the saver.
      expect(savedEnrollmentWavs, hasLength(1));
      final wav = savedEnrollmentWavs.single;
      expect(wav.sublist(44), isNotEmpty);
      expect(wav.length,
          greaterThan(44 + 2 * (_phrase(0).length ~/ 2)));

      // Survives a reload: stored on disk, not just in memory.
      await service.resetForTest();
      await service.initialize();
      expect(service.enrolled, isTrue);
      expect(service.safeWord, 'open sesame');
    });

    test('rejects an empty safe word', () async {
      final service = VoiceprintService.instance;
      final ok = await service.enroll('   ');
      expect(ok, isFalse);
      expect(service.error, isNotEmpty);
      expect(service.enrolled, isFalse);
    });
  });

  group('matching score', () {
    test('the same phrase (even spoken a bit slower) matches, even strict',
        () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');

      final savedSensitivity = service.sensitivity;
      service.setSensitivity(1.0); // strictest gate
      addTearDown(() => service.setSensitivity(savedSensitivity));

      service.inputFactory = () => FakeVoiceInput([warpedSame()]);
      final score = await service.testMatch();
      expect(score, isNotNull);
      expect(score, lessThanOrEqualTo(service.threshold),
          reason: 'enrolled phrase must clear even the strictest threshold');
      expect(service.lastMatched, isTrue, reason: 'score=$score');
    });

    test('an unrelated phrase is rejected at the default sensitivity',
        () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');
      service.setSensitivity(0.7);

      service.inputFactory = () => FakeVoiceInput([noiseCapture()]);
      final score = await service.testMatch();

      expect(service.lastMatched, isFalse,
          reason: 'score=$score threshold=${service.threshold}');
    });

    test('the same phrase still matches with background noise added', () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');
      service.setSensitivity(0.7);

      service.inputFactory = () => FakeVoiceInput([noisySame(11)]);
      final score = await service.testMatch();

      expect(score, isNotNull);
      expect(service.lastMatched, isTrue,
          reason: 'score=$score threshold=${service.threshold}');
    });

    test('a different phrase scores farther than the safe word', () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');
      service.setSensitivity(0.7);

      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      final same = await service.testMatch();

      service.inputFactory = () => FakeVoiceInput([foreignPhrase()]);
      final diff = await service.testMatch();

      expect(same, isNotNull);
      expect(diff, isNotNull);
      expect(diff!, greaterThan(same!),
          reason: 'same=$same diff=$diff');
    });

    test('identity distance is zero for the same profile and large for a '
        'different one', () {
      final d = VoiceprintService.identityDistance;
      expect(
        d([1, 2, 3], [0.5, 0.5, 0.5], [2, 4, 6], [1, 1, 1]),
        closeTo(0, 1e-9),
        reason: 'scaled copies of the same profile are the same identity',
      );
      expect(
        d([1, 0, 0], [1, 0, 0], [0, 1, 0], [0, 1, 0]),
        greaterThan(1.0),
        reason: 'orthogonal profiles are different speakers',
      );
    });

    test('lastMatched is consistent with the threshold at any sensitivity',
        () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');

      for (final s in [0.0, 0.5, 1.0]) {
        service.setSensitivity(s);
        service.inputFactory = () => FakeVoiceInput([foreignPhrase()]);
        final score = await service.testMatch();
        expect(
          service.lastMatched,
          score != null && score <= service.threshold,
          reason: 's=$s score=$score threshold=${service.threshold}',
        );
      }
    });
  });

  group('listening for the safe word', () {
    test('repetitions must land within 10 seconds', () {
      expect(VoiceprintService.repetitionWindow, const Duration(seconds: 10));
    });

    test('microphone startup failure does not report listening as active',
        () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');

      service.inputFactory = () => FailingVoiceInput();
      await service.startListening();

      expect(service.listening, isFalse);
      expect(service.error, contains('Could not start listening'));
    });

    test('the safe word must be repeated 3 times before SOS fires', () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');
      SosService.instance.locationProvider = () async => null;

      final input = ControllableVoiceInput();
      service.inputFactory = () => input;
      await service.startListening();
      expect(service.listening, isTrue);

      // First two repetitions only advance the count.
      input.emit(warpedSame());
      await service.flushCaptures();
      expect(service.matchStreak, 1);
      expect(SosService.instance.phase, isNot(SosPhase.activated));
      expect(service.listening, isTrue);

      input.emit(warpedSame());
      await service.flushCaptures();
      expect(service.matchStreak, 2);
      expect(SosService.instance.phase, isNot(SosPhase.activated));
      expect(service.listening, isTrue);

      // Third repetition fires immediately and stops listening.
      input.emit(warpedSame());
      await service.flushCaptures();
      expect(service.listening, isFalse,
          reason: '3 clear safe-word hears must fire and stop');
      expect(service.lastMatched, isTrue);
      expect(SosService.instance.phase, SosPhase.activated);
      expect(service.statusMessage, contains('activating SOS'));

      final activities =
          await DatabaseHelper.instance.getActivityLogsByType('voice_sos');
      expect(activities, isNotEmpty);
      expect(activities.first.detail, contains('activate shadow'));
    });

    test('three noisy repetitions still fire the SOS', () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');
      SosService.instance.locationProvider = () async => null;

      final input = ControllableVoiceInput();
      service.inputFactory = () => input;
      await service.startListening();

      input.emit(noisySame(21));
      await service.flushCaptures();
      expect(service.matchStreak, 1);
      expect(SosService.instance.phase, isNot(SosPhase.activated));

      input.emit(noisySame(22));
      await service.flushCaptures();
      expect(service.matchStreak, 2,
          reason: 'noisy repetitions must still agree');
      expect(SosService.instance.phase, isNot(SosPhase.activated));

      input.emit(noisySame(23));
      await service.flushCaptures();
      expect(service.listening, isFalse);
      expect(SosService.instance.phase, SosPhase.activated);
    });

    test('an utterance outside the length band is ignored and never fires',
        () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('activate shadow');
      SosService.instance.locationProvider = () async => null;

      // 30% length of the safe word -> below the 0.5x ratio guard, so it
      // cannot be scored and must be ignored (mumbled/rambling speech).
      service.inputFactory =
          () => FakeVoiceInput([cap(_resample(_phrase(0), 0.3))]);
      await service.startListening();
      // Drain any leftover processing from earlier tests, then wait for this
      // utterance to be scored before asserting on the outcome.
      await service.flushCaptures();
      await service.flushCaptures();

      expect(SosService.instance.phase, isNot(SosPhase.activated));
      expect(service.listening, isTrue); // still listening for the word
    });
  });

  group('lifecycle', () {
    test('re-enroll clears memory and the next enrollment overwrites the row',
        () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('one');

      await service.reEnroll();
      expect(service.enrolled, isFalse);

      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('two');
      final stored = await DatabaseHelper.instance.getVoicePrint();
      expect(stored, isNotNull);
      expect(stored!.safeWord, 'two');
    });

    test('removeEnrollment deletes the row and the saved wav', () async {
      final service = VoiceprintService.instance;
      service.inputFactory = () => FakeVoiceInput([cap(_phrase(0))]);
      await service.enroll('two-off');

      final wavPath = await service.wavSaver!(savedEnrollmentWavs.isEmpty
          ? const [0, 1, 2, 3]
          : savedEnrollmentWavs.last);
      await File(wavPath).writeAsBytes(savedEnrollmentWavs.last);

      await service.removeEnrollment();
      expect(service.enrolled, isFalse);
      expect(await DatabaseHelper.instance.getVoicePrint(), isNull);
      expect(await File(wavPath).exists(), isFalse);
    });
  });
}

/// VoiceCapture source that replays a fixed list of captured utterances.
class FakeVoiceInput implements VoiceInput {
  FakeVoiceInput(List<VoiceCapture> queue) : _queue = List.of(queue);

  final List<VoiceCapture> _queue;
  int _index = 0;

  @override
  Future<void> start() async {}

  @override
  Future<VoiceCapture?> captureOne() async {
    if (_index >= _queue.length) return null;
    return _queue[_index++];
  }

  @override
  Stream<VoiceCapture> utterances() async* {
    while (_index < _queue.length) {
      yield _queue[_index++];
    }
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

/// VoiceCapture source whose utterances are pushed one at a time by the
/// test, so timing between hears can be controlled precisely. Delivered
/// synchronously so pendingCaptures reflects every hear immediately.
class ControllableVoiceInput implements VoiceInput {
  final StreamController<VoiceCapture> _ctrl =
      StreamController<VoiceCapture>.broadcast(sync: true);

  @override
  Future<void> start() async {}

  @override
  Future<VoiceCapture?> captureOne() async => null;

  @override
  Stream<VoiceCapture> utterances() => _ctrl.stream;

  void emit(VoiceCapture capture) => _ctrl.add(capture);

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

class FailingVoiceInput implements VoiceInput {
  @override
  Future<void> start() async {
    throw StateError('microphone unavailable');
  }

  @override
  Future<VoiceCapture?> captureOne() async => null;

  @override
  Stream<VoiceCapture> utterances() => const Stream.empty();

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

/// Synthetic "voice": syllable-count/parity and formants vary by [seed] (see
/// voiceprint_dsp_test.dart for the same generator), built with two-pole
/// formant resonators so the spectrum is broad and vowel-like.
List<double> _phrase(int seed) {
  const sr = 16000;
  final rng = math.Random(seed);
  final syllables = List.generate((seed % 2) + 3, (_) {
    final f0s = 120 + rng.nextInt(70);
    final f0e = f0s + 20 + rng.nextInt(60);
    final f1 = 350 + rng.nextInt(550);
    final f2 = 1200 + rng.nextInt(1000);
    return [f0s.toDouble(), f0e.toDouble(), f1.toDouble(), f2.toDouble()];
  });

  final total = (sr * 1.3).round();
  final source = List<double>.filled(total, 0);
  final out = List<double>.filled(total, 0);

  for (var i = 0; i < total; i++) {
    final t = i / total;
    final n = syllables.length;
    final sIdx = (t * n).floor().clamp(0, n - 1);
    final local = (t * n - sIdx).clamp(0.0, 1.0);
    final s = syllables[sIdx];

    final f0 = s[0] + (s[1] - s[0]) * local;
    var v = 0.0;
    for (var h = 1; h <= 8; h++) {
      v += (0.7 / h) * math.sin(2 * math.pi * h * f0 * i / sr);
    }
    v *= math.sin(math.pi * local) * math.sin(math.pi * t);
    source[i] = v * 0.4;
  }

  var y1 = 0.0, y2 = 0.0, z1 = 0.0, z2 = 0.0;
  var prevF1 = syllables[0][2], prevF2 = syllables[0][3];
  for (var i = 0; i < total; i++) {
    final t = i / total;
    final n = syllables.length;
    final sIdx = (t * n).floor().clamp(0, n - 1);
    final s = syllables[sIdx];
    final blend = (t * n - sIdx).clamp(0.0, 1.0);
    final f1 = prevF1 + (s[2] - prevF1) * blend;
    final f2 = prevF2 + (s[3] - prevF2) * blend;
    prevF1 = s[2];
    prevF2 = s[3];

    final r1 = math.exp(-math.pi * 90.0 / sr);
    final a11 = -2 * r1 * math.cos(2 * math.pi * f1 / sr);
    final a12 = r1 * r1;
    final r2 = math.exp(-math.pi * 110.0 / sr);
    final a21 = -2 * r2 * math.cos(2 * math.pi * f2 / sr);
    final a22 = r2 * r2;

    y1 = source[i] - a11 * y1 - a12 * y2;
    final stage1 = y1;
    y2 = stage1;
    z1 = stage1 - a21 * z1 - a22 * z2;
    final stage2 = z1;
    z2 = stage2;
    out[i] = stage2 * 0.9;
  }
  return out;
}

/// Linear resample to a different length.
List<double> _resample(List<double> src, double rate) {
  final out = <double>[];
  final step = 1 / rate;
  var pos = 0.0;
  while (pos < src.length - 1) {
    final i = pos.floor();
    final frac = pos - i;
    out.add(src[i] * (1 - frac) + src[i + 1] * frac);
    pos += step;
  }
  return out;
}