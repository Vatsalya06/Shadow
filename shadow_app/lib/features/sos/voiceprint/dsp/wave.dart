/// 16-bit mono WAV encode/decode helpers (PCM, no compression).
///
/// Enrollment audio is stored as a small WAV file so it can be played back
/// or inspected, and every live utterance gets decoded from the same format.
library;

import 'dart:math' as math;

/// Decodes a 16-bit mono WAV file into samples normalized to [-1, 1].
List<double> decodeWavSamples(List<int> bytes, {int expectSampleRate = 0}) {
  if (bytes.length < 44) {
    throw ArgumentError('Not a valid WAV file (too short)');
  }
  final riff = String.fromCharCodes(bytes.sublist(0, 4));
  final wave = String.fromCharCodes(bytes.sublist(8, 12));
  if (riff != 'RIFF' || wave != 'WAVE') {
    throw ArgumentError('Not a RIFF/WAVE header');
  }
  final audioFormat = _u16(bytes, 20);
  final numChannels = _u16(bytes, 22);
  final sampleRate = _u32(bytes, 24);
  final bitsPerSample = _u16(bytes, 34);
  if (expectSampleRate != 0 && sampleRate != expectSampleRate) {
    throw ArgumentError('Unexpected sample rate: $sampleRate');
  }
  if (audioFormat != 1) {
    throw ArgumentError('Only PCM WAV is supported');
  }
  if (numChannels != 1) {
    throw ArgumentError('Only mono WAV is supported');
  }
  if (bitsPerSample != 16) {
    throw ArgumentError('Only 16-bit WAV is supported');
  }

  // Walk chunks to find 'data' (safe against LIST/extra chunks).
  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final size = _u32(bytes, offset + 4);
    if (id == 'data') {
      final dataBytes =
          bytes.sublist(offset + 8, offset + 8 + math.min(size, bytes.length - offset - 8));
      final samples = List<double>.filled(dataBytes.length ~/ 2, 0);
      for (var i = 0; i < samples.length; i++) {
        final lo = dataBytes[i * 2];
        final hi = dataBytes[i * 2 + 1];
        final value = (hi << 8) | (lo & 0xff);
        final signed = value >= 32768 ? value - 65536 : value;
        samples[i] = signed / 32768.0;
      }
      return samples;
    }
    // Chunks are word-aligned.
    offset += 8 + size + (size % 2);
  }
  throw ArgumentError('No data chunk found in WAV');
}

/// Encodes [samples] (in [-1, 1]) into a 16-bit mono PCM WAV (1 channel).
List<int> encodeWav(List<double> samples, {int sampleRate = 16000}) {
  final dataSize = samples.length * 2;
  final out = List<int>.filled(44 + dataSize, 0);
  _ascii(out, 0, 'RIFF');
  _writeU32(out, 4, 36 + dataSize);
  _ascii(out, 8, 'WAVE');
  _ascii(out, 12, 'fmt ');
  _writeU32(out, 16, 16); // fmt chunk size
  _writeU16(out, 20, 1); // PCM
  _writeU16(out, 22, 1); // mono
  _writeU32(out, 24, sampleRate);
  _writeU32(out, 28, sampleRate * 2); // byte rate
  _writeU16(out, 32, 2); // block align
  _writeU16(out, 34, 16); // bits per sample
  _ascii(out, 36, 'data');
  _writeU32(out, 40, dataSize);

  for (var i = 0; i < samples.length; i++) {
    final v = (samples[i].clamp(-1.0, 1.0) * 32767).round();
    final value = v < 0 ? v + 65536 : v;
    out[44 + i * 2] = value & 0xff;
    out[44 + i * 2 + 1] = (value >> 8) & 0xff;
  }
  return out;
}

int _u16(List<int> bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);

int _u32(List<int> bytes, int offset) =>
    bytes[offset] |
    (bytes[offset + 1] << 8) |
    (bytes[offset + 2] << 16) |
    (bytes[offset + 3] << 24);

void _writeU16(List<int> out, int offset, int value) {
  out[offset] = value & 0xff;
  out[offset + 1] = (value >> 8) & 0xff;
}

void _writeU32(List<int> out, int offset, int value) {
  out[offset] = value & 0xff;
  out[offset + 1] = (value >> 8) & 0xff;
  out[offset + 2] = (value >> 16) & 0xff;
  out[offset + 3] = (value >> 24) & 0xff;
}

void _ascii(List<int> out, int offset, String s) {
  for (var i = 0; i < s.length; i++) {
    out[offset + i] = s.codeUnitAt(i);
  }
}