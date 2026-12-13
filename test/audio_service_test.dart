import 'dart:io';
import 'dart:typed_data';

import 'package:ai_voice_dictator/guardrails.dart';
import 'package:ai_voice_dictator/services/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List wav({bool silent = false}) {
  final bytes = Uint8List(44 + 32000);
  final data = ByteData.sublistView(bytes);
  void tag(int at, String value) =>
      bytes.setRange(at, at + value.length, value.codeUnits);
  tag(0, 'RIFF');
  data.setUint32(4, bytes.length - 8, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 16000, Endian.little);
  data.setUint32(28, 32000, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, 32000, Endian.little);
  if (!silent) {
    for (var i = 6000; i < 10000; i++) {
      data.setInt16(44 + 2 * i, 1000, Endian.little);
    }
  }
  return bytes;
}

void main() {
  test(
    'recreates a missing recording directory before opening PCM output',
    () async {
      final root = await Directory.systemTemp.createTemp('recording_dir_test_');
      addTearDown(() => root.delete(recursive: true));
      final directory = Directory('${root.path}/missing/nested');
      final file = await createRecordingFile(directory);
      final sink = file.openWrite();
      sink.add([0, 1]);
      await sink.close();
      expect(await file.readAsBytes(), [0, 1]);
    },
  );

  test('finalizes a live WAV past the inline request limit in place', () async {
    final directory = await Directory.systemTemp.createTemp('live_wav_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/audio.wav');
    const duration = Duration(minutes: 11);
    final pcmLength = duration.inSeconds * 32000;
    final handle = await file.open(mode: FileMode.write);
    await handle.truncate(44 + pcmLength);
    await handle.setPosition(44);
    await handle.writeByte(42);
    await handle.close();

    await finalizePcmWav(file, pcmLength);

    expect(await normalizedWavDuration(file), duration);
    final input = await file.open();
    expect(await input.length(), pcmLength + 44);
    await input.setPosition(44);
    expect(await input.readByte(), 42);
    await input.close();
  });

  test(
    'debug copy retains original audio after source is changed or deleted',
    () async {
      final dir = await Directory.systemTemp.createTemp('debug_audio_test_');
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/recording.wav');
      final original = wav();
      await source.writeAsBytes(original);
      final copy = await preserveDebugRecording(source, dir);
      await source.delete();
      expect(await copy.readAsBytes(), original);
      expect(copy.parent.path, endsWith('ai_voice_dictator_debug_audio'));
    },
  );
  test(
    'measures captured and submitted PCM durations from sample counts',
    () async {
      final dir = await Directory.systemTemp.createTemp('audio_duration_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/audio.wav');
      await file.writeAsBytes(wav());
      final result = await normalizeRecordedWav(file);
      expect(result.captured, const Duration(seconds: 1));
      expect(result.submitted, await normalizedWavDuration(file));
      expect(result.submitted <= result.captured, isTrue);
    },
  );
  test('accepts extensible PCM WAV produced by Windows', () async {
    final dir = await Directory.systemTemp.createTemp('audio_test_');
    try {
      final original = wav();
      final bytes = Uint8List(original.length + 24);
      bytes.setRange(0, 44, original);
      bytes.setRange(68, bytes.length, original, 44);
      final data = ByteData.sublistView(bytes);
      data.setUint32(4, bytes.length - 8, Endian.little);
      data.setUint32(16, 40, Endian.little);
      data.setUint16(20, 0xfffe, Endian.little);
      data.setUint16(36, 22, Endian.little);
      data.setUint16(38, 16, Endian.little);
      bytes.setRange(44, 60, [
        1,
        0,
        0,
        0,
        0,
        0,
        16,
        0,
        128,
        0,
        0,
        170,
        0,
        56,
        155,
        113,
      ]);
      bytes.setRange(60, 64, 'data'.codeUnits);
      data.setUint32(64, original.length - 44, Endian.little);
      final file = File('${dir.path}/test.wav');
      await file.writeAsBytes(bytes);
      await normalizeRecordedWav(file);
      expect(
        ByteData.sublistView(await file.readAsBytes())
            .getUint16(20, Endian.little),
        1,
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('accepts the negotiated 48 kHz stereo PCM format', () async {
    final dir = await Directory.systemTemp.createTemp('audio_test_');
    try {
      final bytes = Uint8List(44 + 48000 * 4);
      final data = ByteData.sublistView(bytes);
      bytes.setRange(0, 4, 'RIFF'.codeUnits);
      data.setUint32(4, bytes.length - 8, Endian.little);
      bytes.setRange(8, 16, 'WAVEfmt '.codeUnits);
      data.setUint32(16, 16, Endian.little);
      data.setUint16(20, 1, Endian.little);
      data.setUint16(22, 2, Endian.little);
      data.setUint32(24, 48000, Endian.little);
      data.setUint32(28, 192000, Endian.little);
      data.setUint16(32, 4, Endian.little);
      data.setUint16(34, 16, Endian.little);
      bytes.setRange(36, 40, 'data'.codeUnits);
      data.setUint32(40, bytes.length - 44, Endian.little);
      for (var frame = 20000; frame < 28000; frame++) {
        data.setInt16(44 + frame * 4, 1000, Endian.little);
      }
      final file = File('${dir.path}/test.wav');
      await file.writeAsBytes(bytes);
      await normalizeRecordedWav(file);
      final result = ByteData.sublistView(await file.readAsBytes());
      expect(result.getUint16(22, Endian.little), 2);
      expect(result.getUint32(24, Endian.little), 48000);
      expect(result.getInt16(44 + 20000 * 4, Endian.little), 4000);
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('preserves quiet edges and applies bounded gain', () async {
    final dir = await Directory.systemTemp.createTemp('audio_test_');
    try {
      final file = File('${dir.path}/test.wav');
      final original = wav();
      ByteData.sublistView(original).setInt16(44 + 10 * 2, 100, Endian.little);
      await file.writeAsBytes(original);
      await normalizeRecordedWav(file);
      final output = await file.readAsBytes();
      expect(output.length, 32044);
      expect(
        ByteData.sublistView(output).getInt16(44 + 10 * 2, Endian.little),
        400,
      );
      expect(
        ByteData.sublistView(output).getInt16(44 + 6000 * 2, Endian.little),
        4000,
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('trims long silence while retaining quiet audio near speech', () async {
    final dir = await Directory.systemTemp.createTemp('audio_test_');
    try {
      final original = wav();
      ByteData.sublistView(original)
          .setInt16(44 + 5000 * 2, 100, Endian.little);
      final padded = Uint8List(44 + 32000 * 3);
      padded.setRange(0, 44, original);
      padded.setRange(44 + 32000, 44 + 64000, original, 44);
      final data = ByteData.sublistView(padded);
      data.setInt16(44 + 10 * 2, 1000, Endian.little);
      data.setUint32(4, padded.length - 8, Endian.little);
      data.setUint32(40, padded.length - 44, Endian.little);
      final file = File('${dir.path}/test.wav');
      await file.writeAsBytes(padded);
      await normalizeRecordedWav(file);
      final output = await file.readAsBytes();
      expect(output.length, lessThan(44 + 32000 * 2));
      final samples = ByteData.sublistView(output);
      expect(
        List.generate(
          (output.length - 44) ~/ 2,
          (i) => samples.getInt16(44 + i * 2, Endian.little),
        ),
        contains(400),
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('rejects a silent recording with an isolated loud click', () async {
    final dir = await Directory.systemTemp.createTemp('audio_test_');
    try {
      final bytes = wav(silent: true);
      ByteData.sublistView(bytes).setInt16(44 + 8000 * 2, 10000, Endian.little);
      final file = File('${dir.path}/click.wav');
      await file.writeAsBytes(bytes);
      await expectLater(
        normalizeRecordedWav(file),
        throwsA(isA<DictationException>()),
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('rejects silence', () async {
    final dir = await Directory.systemTemp.createTemp('audio_test_');
    try {
      final file = File('${dir.path}/test.wav');
      await file.writeAsBytes(wav(silent: true));
      await expectLater(
        normalizeRecordedWav(file),
        throwsA(isA<DictationException>()),
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
