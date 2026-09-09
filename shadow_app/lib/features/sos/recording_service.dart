import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:record/record.dart';

import 'sos_service.dart';

enum RecordingMedium { none, video, audio }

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

  RecordingMedium get medium => _medium;
  String? get recordingPath => _recordingPath;
  CameraController? get videoController => _videoController;
  bool get isRecording => _medium != RecordingMedium.none;
  bool get isStarting => _starting;
  String? get lastError => _error;
  CameraLensDirection get preferredLens => _preferredLens;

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

  Future<bool> startRecording() async {
    if (isRecording || _starting) return false;

    _starting = true;
    _error = null;
    notifyListeners();

    try {
      final granted = await _requestPermissions();
      if (!granted) {
        _error = 'Camera and microphone permissions are required.';
        return false;
      }

      final startedVideo = await _tryStartVideo();
      if (!startedVideo) {
        final startedAudio = await _tryStartAudio();
        if (!startedAudio) {
          _error = 'Could not start any recording on this device.';
          return false;
        }
      }
      return true;
    } finally {
      _starting = false;
      notifyListeners();
    }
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
    if (!isRecording) return null;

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

    if (resultPath != null && resultPath.isNotEmpty) {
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
    if (!isRecording) return;
    final path = _recordingPath;
    await _disposeVideoController();
    try {
      if (_medium == RecordingMedium.audio) {
        await _audioRecorder.cancel();
      }
    } catch (_) {}
    _medium = RecordingMedium.none;
    _recordingPath = null;
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    notifyListeners();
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