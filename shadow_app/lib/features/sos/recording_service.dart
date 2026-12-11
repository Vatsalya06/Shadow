import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:record/record.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/sos_log.dart';
import 'recording_delivery_service.dart';
import 'sos_service.dart';

enum RecordingMedium { none, video, audio }

/// Metadata for a just-finalized segment, used by the delivery pipeline to
/// name gallery/cloud files and persist accurate start/end timestamps.
class RecordingSegmentCapture {
  const RecordingSegmentCapture({
    required this.path,
    required this.segmentNumber,
    required this.startedAt,
    required this.endedAt,
    required this.medium,
  });

  final String path;
  final int segmentNumber;
  final DateTime startedAt;
  final DateTime endedAt;
  final RecordingMedium medium;
}

class RecordingService extends ChangeNotifier {
  RecordingService._privateConstructor();
  static final RecordingService instance = RecordingService._privateConstructor();

  CameraController? _videoController;
  final AudioRecorder _audioRecorder = AudioRecorder();
  RecordingMedium _medium = RecordingMedium.none;
  String? _recordingPath;
  bool _starting = false;
  String? _error;
  CameraLensDirection _preferredLens = CameraLensDirection.front;
  static const MethodChannel _serviceChannel = MethodChannel('shadow/service');

  // Auto-segmentation: every [segmentDuration] the live recording is
  // finalized (saved) and a fresh segment starts automatically, so long
  // recordings never get lost as one monolithic file.
  // 5 minutes for every segment: at the recording bitrate a 10-minute
  // segment can exceed the 50 MB cloud bucket file limit and never upload.
  static const Duration defaultSegmentDuration = Duration(minutes: 5);
  Duration segmentDuration = defaultSegmentDuration;

  /// First SOS segment duration so the cloud link SMS (2nd SMS) goes out after
  /// 5 minutes of recording by default.
  Duration firstLinkSegmentDuration = const Duration(minutes: 5);

  /// Duration of the first segment when a quick-evidence SOS asks for the
  /// video link as fast as possible (missed check-in / voice trigger).
  Duration quickFirstSegmentDuration = const Duration(seconds: 15);
  bool _quickFirstSegment = false;
  Duration? _nextSegmentDurationOverride;
  Timer? _segmentTimer;
  int _segmentNumber = 1;
  DateTime? _segmentStartedAt;
  RecordingSegmentCapture? _lastCompletedSegment;
  bool _rollingOver = false;
  Future<void> Function(String savedPath)? onSegmentSaved;

  // Native recorder mode (Phase 3): ShadowRecordingService records in a
  // foreground service independent of this activity's lifecycle.
  bool _nativeMode = false;
  bool get nativeMode => _nativeMode;
  Timer? _nativePollTimer;
  String? _nativeDir;
  Duration _nativeFirstDuration = const Duration(minutes: 5);
  final Set<String> _deliveredNativePaths = {};

  RecordingMedium get medium => _medium;
  String? get recordingPath => _recordingPath;
  CameraController? get videoController => _videoController;
  bool get isRecording => _medium != RecordingMedium.none;
  bool get isStarting => _starting;
  String? get lastError => _error;
  CameraLensDirection get preferredLens => _preferredLens;
  int get segmentNumber => _segmentNumber;
  DateTime? get segmentStartedAt => _segmentStartedAt;
  RecordingSegmentCapture? get lastCompletedSegment => _lastCompletedSegment;

  Future<CameraLensDirection> flipCamera() async {
    _preferredLens = _preferredLens == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    notifyListeners();

    if (_medium == RecordingMedium.video && !_starting) {
      await stopRecording();
      await startRecording();
    }
    return _preferredLens;
  }

  Future<void> initializePermissions() async {
    await _requestPermissions();
  }

  Future<bool> _requestPermissions() async {
    final cameraStatus = await ph.Permission.camera.request();
    final micStatus = await ph.Permission.microphone.request();
    return cameraStatus.isGranted && micStatus.isGranted;
  }

  Future<String> _newRecordingPath(String extension) async {
    final dir = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    return _joinPath(dir.path, 'sos_recording_$stamp.$extension');
  }

  String _joinPath(String dir, String file) =>
      '$dir${Platform.pathSeparator}$file';

  /// Test seam: emulates an audio session without a camera/microphone so the
  /// auto-segmentation logic is unit testable on the host.
  @visibleForTesting
  bool debugSessionOverride = false;

  /// Test seam: shortens [segmentDuration] so rollover fires without waiting.
  @visibleForTesting
  Duration? testSegmentDuration;

  /// Test seam: tears down a (possibly fake) session for the next test.
  @visibleForTesting
  Future<void> resetSessionForTest() async {
    _segmentTimer?.cancel();
    _segmentTimer = null;
    _segmentStartedAt = null;
    _segmentNumber = 1;
    _medium = RecordingMedium.none;
    _recordingPath = null;
    _lastCompletedSegment = null;
    _rollingOver = false;
    _quickFirstSegment = false;
    _nextSegmentDurationOverride = null;
    _starting = false;
  }

  Future<bool> startRecording() async {
    if (isRecording || _starting) return false;

    _starting = true;
    _error = null;
    notifyListeners();

    try {
      if (debugSessionOverride) {
        _medium = RecordingMedium.audio;
        _recordingPath = await _newRecordingPath('m4a');
        _segmentStartedAt = DateTime.now();
        _armSegmentTimer();
        return true;
      }

      final granted = await _requestPermissions();
      if (!granted) {
        _error = 'Camera and microphone permissions are required.';
        return false;
      }

      if (await _tryStartNative()) {
        return true;
      }

      final startedVideo = await _tryStartVideo();
      if (!startedVideo) {
        final startedAudio = await _tryStartAudio();
        if (!startedAudio) {
          _error = 'Could not start any recording on this device.';
          return false;
        }
      }
      _segmentStartedAt = DateTime.now();
      _armSegmentTimer();
      await _setNativeRecordingActive(true);
      return true;
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  Duration _takeFirstDuration() {
    final quick = _quickFirstSegment;
    _quickFirstSegment = false;
    final override = _nextSegmentDurationOverride;
    _nextSegmentDurationOverride = null;
    return quick
        ? quickFirstSegmentDuration
        : (override ?? (_segmentNumber == 1
            ? firstLinkSegmentDuration
            : segmentDuration));
  }

  Future<bool> _tryStartNative() async {
    if (debugSessionOverride) return false;
    try {
      final external = await getExternalStorageDirectory();
      final dirPath = external != null
          ? '${external.path}${Platform.pathSeparator}sos_recordings'
          : '${(await getApplicationDocumentsDirectory()).path}'
              '${Platform.pathSeparator}sos_recordings';
      final dir = Directory(dirPath);
      await dir.create(recursive: true);
      // Fresh SOS: clear previous native segments (already delivered).
      for (final entity in dir.listSync()) {
        if (entity is File && entity.path.contains('segment_')) {
          try {
            entity.deleteSync();
          } catch (_) {}
        }
      }
      _deliveredNativePaths.clear();
      _nativeFirstDuration = _takeFirstDuration();
      final ok = await _serviceChannel.invokeMethod<bool>(
        'startRecordingService',
        {
          'dir': dirPath,
          'firstMs': _nativeFirstDuration.inMilliseconds,
          'segmentMs': segmentDuration.inMilliseconds,
        },
      );
      if (ok != true) return false;
      // Give the native side a moment to open the camera and create the
      // first (in-progress) segment file; otherwise fall back to Dart.
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final hasSegment = dir.listSync().any(
            (e) =>
                e is File &&
                (e.path.endsWith('.tmp.mp4') || e.path.endsWith('.mp4')),
          );
      if (!hasSegment) {
        try {
          await _serviceChannel.invokeMethod<bool>('stopRecordingService');
        } catch (_) {}
        return false;
      }
      _nativeMode = true;
      _nativeDir = dirPath;
      _medium = RecordingMedium.video;
      _recordingPath = dirPath;
      _segmentStartedAt = DateTime.now();
      _startNativePoll();
      notifyListeners();
      return true;
    } catch (_) {
      _nativeMode = false;
      return false;
    }
  }

  void _startNativePoll() {
    _nativePollTimer?.cancel();
    _nativePollTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _scanNativeSegments(),
    );
  }

  int _nativeSegmentNumber(String path) {
    final match = RegExp(r'segment_(\d+)').firstMatch(path);
    return match == null ? 1 : int.parse(match.group(1)!);
  }

  List<File> _nativeSegmentFiles() {
    final dirPath = _nativeDir;
    if (dirPath == null) return const [];
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.mp4') && !f.path.endsWith('.tmp.mp4'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  Future<void> _scanNativeSegments() async {
    if (!_nativeMode) return;
    for (final file in _nativeSegmentFiles()) {
      if (_deliveredNativePaths.contains(file.path)) continue;
      _deliveredNativePaths.add(file.path);
      final number = _nativeSegmentNumber(file.path);
      final ended = await file.lastModified();
      final duration =
          number == 1 ? _nativeFirstDuration : segmentDuration;
      _lastCompletedSegment = RecordingSegmentCapture(
        path: file.path,
        segmentNumber: number,
        startedAt: ended.subtract(duration),
        endedAt: ended,
        medium: RecordingMedium.video,
      );
      try {
        await onSegmentSaved?.call(file.path);
      } catch (_) {}
    }
  }

  /// Delivers native segment files left behind by a previous app session
  /// (app was closed mid-SOS) against the still-activated SOS log in the DB.
  Future<void> scanNativeSegmentsOnLaunch() async {
    try {
      final external = await getExternalStorageDirectory();
      final dirPath = external != null
          ? '${external.path}${Platform.pathSeparator}sos_recordings'
          : null;
      if (dirPath == null) return;
      _nativeDir = dirPath;
      final dir = Directory(dirPath);
      if (!dir.existsSync()) return;
      final logs = await DatabaseHelper.instance.getAllSosLogs();
      SosLog? active;
      for (final log in logs) {
        if (log.status == SosStatus.activated) {
          active = log;
          break;
        }
      }
      if (active?.id == null) return;
      final existing = await DatabaseHelper.instance
          .getRecordingSegmentsForSos(active!.id!);
      final known = existing.map((s) => s.stagingPath).toSet();
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.mp4') && !f.path.endsWith('.tmp.mp4'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final file in files) {
        if (known.contains(file.path)) {
          _deliveredNativePaths.add(file.path);
          continue;
        }
        final number = _nativeSegmentNumber(file.path);
        final ended = await file.lastModified();
        _deliveredNativePaths.add(file.path);
        await RecordingDeliveryService.instance.deliverSegment(
          file.path,
          segmentNumber: number,
          startedAt: ended.subtract(segmentDuration),
          endedAt: ended,
          allowCompleted: true,
          sosLogIdOverride: active.id,
        );
      }
    } catch (_) {}
  }

  /// Ensures recording is running for an active SOS — called when a phone
  /// call ends and on app resume. Native mode keeps recording on its own;
  /// Dart mode restarts here.
  Future<void> ensureSosRecording() async {
    if (SosService.instance.phase != SosPhase.activated) return;
    if (_nativeMode || isRecording) return;
    await startRecording();
  }

  Future<String?> _stopNativeRecording() async {
    _nativePollTimer?.cancel();
    _nativePollTimer = null;
    _nativeMode = false;
    try {
      await _serviceChannel.invokeMethod<bool>('stopRecordingService');
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 800));
    _medium = RecordingMedium.none;
    final files = _nativeSegmentFiles();
    if (files.isEmpty) {
      _recordingPath = null;
      notifyListeners();
      return null;
    }
    // Deliver everything except the last file here; the caller (SOS
    // completion) delivers the last segment itself.
    for (final file in files.sublist(0, files.length - 1)) {
      if (_deliveredNativePaths.contains(file.path)) continue;
      _deliveredNativePaths.add(file.path);
      final number = _nativeSegmentNumber(file.path);
      final ended = await file.lastModified();
      _lastCompletedSegment = RecordingSegmentCapture(
        path: file.path,
        segmentNumber: number,
        startedAt: ended
            .subtract(number == 1 ? _nativeFirstDuration : segmentDuration),
        endedAt: ended,
        medium: RecordingMedium.video,
      );
      try {
        await onSegmentSaved?.call(file.path);
      } catch (_) {}
    }
    final last = files.last;
    final lastNumber = _nativeSegmentNumber(last.path);
    final lastEnded = await last.lastModified();
    _lastCompletedSegment = RecordingSegmentCapture(
      path: last.path,
      segmentNumber: lastNumber,
      startedAt: lastEnded
          .subtract(lastNumber == 1 ? _nativeFirstDuration : segmentDuration),
      endedAt: lastEnded,
      medium: RecordingMedium.video,
    );
    _recordingPath = last.path;
    notifyListeners();
    return last.path;
  }

  /// Asks the recorder to finalize a short first segment so the guardian
  /// video link is sent within seconds. If a recording is already running the
  /// current segment timer is shortened; otherwise the next
  /// [startRecording] uses [quickFirstSegmentDuration] for its first segment.
  void requestQuickFirstSegment() {
    _quickFirstSegment = true;
    if (isRecording) {
      _armSegmentTimer();
    }
    notifyListeners();
  }

  /// Finalizes the first SOS segment after [duration] (default 5 minutes) so
  /// the cloud link SMS is sent while the SOS continues recording.
  void requestTimedFirstSegment({
    Duration duration = const Duration(minutes: 5),
  }) {
    _nextSegmentDurationOverride = duration;
    notifyListeners();
  }

  void _armSegmentTimer() {
    _segmentTimer?.cancel();
    final quick = _quickFirstSegment;
    _quickFirstSegment = false;
    final override = _nextSegmentDurationOverride;
    _nextSegmentDurationOverride = null;
    final duration = testSegmentDuration ??
        (quick
            ? quickFirstSegmentDuration
            : (override ?? (_segmentNumber == 1
                ? firstLinkSegmentDuration
                : segmentDuration)));
    _segmentTimer = Timer(duration, () {
      try {
        _rolloverSegment();
      } catch (_) {}
    });
  }

  /// Saves the current segment, notifies [onSegmentSaved], then (if SOS is
  /// still active) immediately starts the next segment. Called by the
  /// segment timer so long SOS sessions rotate into 5-10 min files.
  Future<void> _rolloverSegment() async {
    if (!isRecording || _starting) return;

    _rollingOver = true;
    String? savedPath;
    try {
      savedPath = await stopRecording();
      _segmentTimer?.cancel();
      if (savedPath != null && savedPath.isNotEmpty) {
        final callback = onSegmentSaved;
        if (callback != null) {
          // Do not await delivery (gallery+upload+SMS can take minutes):
          // the next segment must start recording immediately, with no gap.
          // The capture metadata for this segment is already frozen in
          // _lastCompletedSegment, and delivery runs concurrently.
          unawaited(
            callback(savedPath).catchError((_) {}),
          );
        }
      }

      if (SosService.instance.phase != SosPhase.activated) return;
      _segmentNumber++;
      await startRecording();
    } finally {
      _rollingOver = false;
      if (!isRecording) {
        await _setNativeRecordingActive(false);
      }
    }
    notifyListeners();
  }

  Future<bool> _tryStartVideo() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return false;

      final target = cameras.firstWhere(
        (c) => c.lensDirection == _preferredLens,
        orElse: () => cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
          orElse: () => cameras.first,
        ),
      );

      final controller = CameraController(
        target,
        ResolutionPreset.medium,
        enableAudio: true,
      );
      await controller.initialize();
      await controller.prepareForVideoRecording();

      await controller.startVideoRecording();

      _videoController = controller;
      _medium = RecordingMedium.video;
      _recordingPath = await _newRecordingPath('mp4');
      return true;
    } catch (_) {
      await _disposeVideoController();
      return false;
    }
  }

  Future<bool> _tryStartAudio() async {
    try {
      if (!await _audioRecorder.hasPermission()) return false;

      final config = const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 44100,
      );
      final path = await _newRecordingPath('m4a');
      await _audioRecorder.start(config, path: path);

      _medium = RecordingMedium.audio;
      _recordingPath = path;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> stopRecording() async {
    if (_nativeMode) return _stopNativeRecording();
    if (!isRecording) return null;

    final completedNumber = _segmentNumber;
    final completedStartedAt = _segmentStartedAt ?? DateTime.now();
    final completedMedium = _medium;
    final completedAt = DateTime.now();

    if (debugSessionOverride && _medium == RecordingMedium.audio) {
      _segmentTimer?.cancel();
      _segmentTimer = null;
      _segmentStartedAt = null;
      final path = _recordingPath;
      _medium = RecordingMedium.none;
      _recordingPath = null;
      if (path != null && path.isNotEmpty) {
        _lastCompletedSegment = RecordingSegmentCapture(
          path: path,
          segmentNumber: completedNumber,
          startedAt: completedStartedAt,
          endedAt: completedAt,
          medium: completedMedium,
        );
      }
      notifyListeners();
      return path;
    }

    _segmentTimer?.cancel();
    _segmentTimer = null;
    _segmentStartedAt = null;

    String? resultPath = _recordingPath;
    switch (_medium) {
      case RecordingMedium.video:
        try {
          final file = await _videoController!.stopVideoRecording();
          resultPath = file.path;
        } on PlatformException catch (_) {
          resultPath = _recordingPath;
        }
        await _disposeVideoController();
      case RecordingMedium.audio:
        try {
          resultPath = await _audioRecorder.stop();
        } catch (_) {
          resultPath = _recordingPath;
        }
      case RecordingMedium.none:
        break;
    }

    if (resultPath != null && resultPath.isNotEmpty) {
      resultPath = await _promoteToDocuments(resultPath);
    }

    _recordingPath = resultPath;
    _medium = RecordingMedium.none;
    if (!_rollingOver) {
      await _setNativeRecordingActive(false);
    }

    if (resultPath != null && resultPath.isNotEmpty) {
      _lastCompletedSegment = RecordingSegmentCapture(
        path: resultPath,
        segmentNumber: completedNumber,
        startedAt: completedStartedAt,
        endedAt: completedAt,
        medium: completedMedium,
      );
      await SosService.instance.setRecordingPath(resultPath);
    }

    notifyListeners();
    return resultPath;
  }

  Future<String> _promoteToDocuments(String sourcePath) async {
    try {
      final source = File(sourcePath);
      if (!await source.exists()) return sourcePath;

      final docsDir = await getApplicationDocumentsDirectory();
      final recordingsDir = Directory('${docsDir.path}'
          '${Platform.pathSeparator}sos_recordings');
      await recordingsDir.create(recursive: true);

      final name = sourcePath.split(Platform.pathSeparator).last;
      final targetPath = '${recordingsDir.path}'
          '${Platform.pathSeparator}$name';
      if (sourcePath == targetPath) return targetPath;

      await source.copy(targetPath);
      await source.delete();
      return targetPath;
    } catch (_) {
      return sourcePath;
    }
  }

  Future<void> cancelRecording() async {
    if (_nativeMode) {
      _nativePollTimer?.cancel();
      _nativePollTimer = null;
      _nativeMode = false;
      _segmentTimer?.cancel();
      try {
        await _serviceChannel.invokeMethod<bool>('stopRecordingService');
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final dirPath = _nativeDir;
      if (dirPath != null) {
        final dir = Directory(dirPath);
        if (dir.existsSync()) {
          for (final entity in dir.listSync()) {
            if (entity is File && entity.path.contains('segment_')) {
              try {
                entity.deleteSync();
              } catch (_) {}
            }
          }
        }
      }
      _medium = RecordingMedium.none;
      _recordingPath = null;
      _segmentStartedAt = null;
      notifyListeners();
      return;
    }
    if (!isRecording) return;
    _segmentTimer?.cancel();
    _segmentTimer = null;
    _segmentStartedAt = null;
    final path = _recordingPath;
    await _disposeVideoController();
    try {
      if (_medium == RecordingMedium.audio) {
        await _audioRecorder.cancel();
      }
    } catch (_) {}
    _medium = RecordingMedium.none;
    _recordingPath = null;
    await _setNativeRecordingActive(false);
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    notifyListeners();
  }

  /// The native recorder service is started/stopped explicitly by the
  /// native-mode paths above; the old Dart-mode shell toggles must not
  /// start it while the Dart camera owns the device.
  Future<void> _setNativeRecordingActive(bool active) async {
    // No-op: see note above — native mode manages its service explicitly,
    // and Dart fallback must not start the competing native recorder.
  }

  Future<void> _disposeVideoController() async {
    final controller = _videoController;
    _videoController = null;
    if (controller != null) {
      try {
        await controller.dispose();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposeVideoController();
    _audioRecorder.dispose();
    super.dispose();
  }
}