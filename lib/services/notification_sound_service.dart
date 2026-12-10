import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

/// Plays short, locally generated notification tones.
///
/// Generating the WAV data keeps previews available offline and avoids bundling
/// or downloading audio files. The same player is used by the settings preview
/// and foreground notifications.
class NotificationSoundService {
  NotificationSoundService._();

  static final AudioPlayer _player = AudioPlayer();
  static final Map<String, Uint8List> _toneCache = {};

  static Future<void> play(String sound) async {
    await _player.stop();
    if (sound == 'none') return;

    final bytes = _toneCache.putIfAbsent(sound, () => _createTone(sound));
    await _player.play(BytesSource(bytes, mimeType: 'audio/wav'), volume: 0.8);
  }

  static Future<void> stop() => _player.stop();

  static Uint8List _createTone(String sound) {
    const sampleRate = 44100;
    final spec = switch (sound) {
      'chime' => const _ToneSpec(
        frequencies: [659.25, 783.99, 987.77],
        noteDuration: 0.16,
        gapDuration: 0.025,
      ),
      'bell' => const _ToneSpec(
        frequencies: [880.0, 880.0],
        noteDuration: 0.24,
        gapDuration: 0.07,
        harmonics: true,
      ),
      'ding' => const _ToneSpec(
        frequencies: [1046.5],
        noteDuration: 0.42,
        gapDuration: 0,
        harmonics: true,
      ),
      'pop' => const _ToneSpec(
        frequencies: [523.25, 698.46],
        noteDuration: 0.1,
        gapDuration: 0.025,
      ),
      'sparkle' => const _ToneSpec(
        frequencies: [783.99, 1046.5, 1318.51, 1567.98],
        noteDuration: 0.11,
        gapDuration: 0.018,
        harmonics: true,
      ),
      'marimba' => const _ToneSpec(
        frequencies: [523.25, 659.25, 783.99],
        noteDuration: 0.2,
        gapDuration: 0.035,
        harmonics: true,
      ),
      'pulse' => const _ToneSpec(
        frequencies: [440.0, 440.0, 659.25],
        noteDuration: 0.12,
        gapDuration: 0.065,
      ),
      'breeze' => const _ToneSpec(
        frequencies: [587.33, 698.46, 880.0],
        noteDuration: 0.24,
        gapDuration: 0.015,
      ),
      'success' => const _ToneSpec(
        frequencies: [523.25, 659.25, 783.99, 1046.5],
        noteDuration: 0.13,
        gapDuration: 0.02,
      ),
      'alert' => const _ToneSpec(
        frequencies: [880.0, 698.46, 880.0],
        noteDuration: 0.15,
        gapDuration: 0.045,
        harmonics: true,
      ),
      'echo' => const _ToneSpec(
        frequencies: [987.77, 783.99, 659.25],
        noteDuration: 0.2,
        gapDuration: 0.08,
        harmonics: true,
      ),
      'soft' => const _ToneSpec(
        frequencies: [493.88, 587.33],
        noteDuration: 0.3,
        gapDuration: 0.04,
      ),
      _ => const _ToneSpec(
        frequencies: [784.0, 1046.5],
        noteDuration: 0.17,
        gapDuration: 0.035,
      ),
    };

    final noteSamples = (sampleRate * spec.noteDuration).round();
    final gapSamples = (sampleRate * spec.gapDuration).round();
    final sampleCount =
        spec.frequencies.length * noteSamples +
        math.max(0, spec.frequencies.length - 1) * gapSamples;
    final pcm = Int16List(sampleCount);

    var offset = 0;
    for (final frequency in spec.frequencies) {
      for (var i = 0; i < noteSamples; i++) {
        final progress = i / noteSamples;
        final attack = math.min(1.0, progress / 0.08);
        final release = math.pow(1 - progress, spec.harmonics ? 2.4 : 1.5);
        final envelope = attack * release;
        final time = i / sampleRate;
        var wave = math.sin(2 * math.pi * frequency * time);
        if (spec.harmonics) {
          wave =
              wave * 0.78 +
              math.sin(2 * math.pi * frequency * 2 * time) * 0.16 +
              math.sin(2 * math.pi * frequency * 3 * time) * 0.06;
        }
        pcm[offset + i] = (wave * envelope * 24500).round();
      }
      offset += noteSamples + gapSamples;
    }

    return _encodeWave(pcm, sampleRate);
  }

  static Uint8List _encodeWave(Int16List samples, int sampleRate) {
    final dataLength = samples.lengthInBytes;
    final bytes = ByteData(44 + dataLength);

    void writeString(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bytes.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    writeString(0, 'RIFF');
    bytes.setUint32(4, 36 + dataLength, Endian.little);
    writeString(8, 'WAVE');
    writeString(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little);
    bytes.setUint16(22, 1, Endian.little);
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    writeString(36, 'data');
    bytes.setUint32(40, dataLength, Endian.little);

    for (var i = 0; i < samples.length; i++) {
      bytes.setInt16(44 + i * 2, samples[i], Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}

class _ToneSpec {
  final List<double> frequencies;
  final double noteDuration;
  final double gapDuration;
  final bool harmonics;

  const _ToneSpec({
    required this.frequencies,
    required this.noteDuration,
    required this.gapDuration,
    this.harmonics = false,
  });
}
