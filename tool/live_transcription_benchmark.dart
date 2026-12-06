import 'dart:io';
import 'dart:typed_data';

import 'package:ai_voice_dictator/services/live_transcribe_service.dart';

const _bytesPerSecond = 32000;
const _chunkBytes = _bytesPerSecond ~/ 10;
const _maxBytes = _bytesPerSecond * 30;

Future<void> main(List<String> args) async {
  if (args.length < 2 || args.length > 3) {
    stderr.writeln(
      'Usage: dart tool/live_transcription_benchmark.dart '
      '<synthetic.pcm> <live-model> [language-code]',
    );
    exitCode = 64;
    return;
  }
  final key = Platform.environment['GEMINI_API_KEY']?.trim();
  if (key == null || key.isEmpty) {
    stderr.writeln('Set GEMINI_API_KEY to a separate test key before running.');
    exitCode = 64;
    return;
  }

  final Uint8List audio;
  try {
    final input = await File(args.first).open();
    try {
      audio = await input.read(_maxBytes + 1);
    } finally {
      await input.close();
    }
  } on FileSystemException {
    stderr.writeln('Could not read the synthetic PCM file.');
    exitCode = 66;
    return;
  }
  if (audio.isEmpty || audio.length > _maxBytes || audio.length.isOdd) {
    stderr.writeln('Supply up to 30 seconds of raw 16 kHz mono s16le PCM.');
    exitCode = 65;
    return;
  }

  final live = LiveTranscribeService(
    apiKey: key,
    model: args[1],
    languageCodes: args.length == 3 ? [args[2]] : const [],
  );
  final clock = Stopwatch();
  int? firstTextMs;
  var sawFinalText = false;
  void recordFirstText(String text) {
    if (text.trim().isNotEmpty) firstTextMs ??= clock.elapsedMilliseconds;
  }

  live.interim.listen(recordFirstText);
  live.finalSegment.listen((text) {
    recordFirstText(text);
    sawFinalText = true;
  });

  try {
    clock.start();
    live.start();
    for (var offset = 0; offset < audio.length; offset += _chunkBytes) {
      final nextOffset = offset + _chunkBytes;
      final end = nextOffset < audio.length ? nextOffset : audio.length;
      final dueUs = end * Duration.microsecondsPerSecond ~/ _bytesPerSecond;
      final remainingUs = dueUs - clock.elapsedMicroseconds;
      if (remainingUs > 0) {
        await Future<void>.delayed(Duration(microseconds: remainingUs));
      }
      if (live.failed) break;
      live.add(Uint8List.sublistView(audio, offset, end));
    }
    final stopUs = clock.elapsedMicroseconds;
    await live.finish();
    final finalReadyMs = (clock.elapsedMicroseconds - stopUs) ~/ 1000;
    if (live.failed || !sawFinalText) {
      stderr.writeln(
        live.quotaExceeded
            ? 'Gemini quota exceeded; no latency result.'
            : 'Live transcription did not finalize; no latency result.',
      );
      exitCode = 1;
      return;
    }
    stdout.writeln('Audio start to first text: $firstTextMs ms');
    stdout.writeln('Stop to confirmed final transcript: $finalReadyMs ms');
  } finally {
    live.stop();
  }
}
