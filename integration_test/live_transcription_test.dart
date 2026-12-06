import 'dart:io';
import 'dart:typed_data';

import 'package:ai_voice_dictator/services/live_transcribe_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final key = Platform.environment['GEMINI_API_KEY']?.trim();
  final pcmPath = Platform.environment['GEMINI_LIVE_TEST_PCM'];

  testWidgets(
    'Gemini Live transcribes synthetic speech and confirms finalization',
    (tester) async {
      const bytesPerSecond = 32000;
      const frameBytes = bytesPerSecond ~/ 10;
      final audio = await File(pcmPath!).readAsBytes();
      expect(
        audio.isNotEmpty &&
            audio.length <= 30 * bytesPerSecond &&
            audio.length.isEven,
        isTrue,
        reason: 'Use up to 30 seconds of 16 kHz mono s16le PCM.',
      );

      var connected = false;
      final service = LiveTranscribeService(
        apiKey: key!,
        model: 'gemini-3.5-transcribe-live',
        languageCodes: const ['en-US'],
        manualActivity: true,
        splitOnPauses: true,
        onStatus: (status) {
          connected |= status == LiveTranscribeService.listening;
        },
      );
      final transcript = StringBuffer();
      final subscription = service.finalSegment.listen(transcript.writeln);
      try {
        service.start();
        final clock = Stopwatch()..start();
        for (var offset = 0; offset < audio.length; offset += frameBytes) {
          final nextOffset = offset + frameBytes;
          final end = nextOffset < audio.length ? nextOffset : audio.length;
          final remainingUs =
              end * Duration.microsecondsPerSecond ~/ bytesPerSecond -
              clock.elapsedMicroseconds;
          if (remainingUs > 0) {
            await Future<void>.delayed(Duration(microseconds: remainingUs));
          }
          if (service.failed) break;
          service.add(Uint8List.sublistView(audio, offset, end));
        }
        expect(
          RegExp(
            r'\bpurple\s+elephant\b',
            caseSensitive: false,
          ).hasMatch(transcript.toString()),
          isTrue,
          reason: 'Expected the first phrase to be delivered before stop.',
        );
        await service.finish();
        expect(
          connected || service.quotaExceeded,
          isTrue,
          reason: 'Gemini Live did not complete WebSocket setup.',
        );
        expect(
          service.failed,
          isFalse,
          reason: service.quotaExceeded
              ? 'Gemini Live quota exceeded.'
              : 'Gemini Live did not confirm the end of the audio.',
        );
        for (final phrase in [
          r'\bpurple\s+elephant\b',
          r'\bsilver\s+bicycle\b',
        ]) {
          expect(
            RegExp(
              phrase,
              caseSensitive: false,
            ).hasMatch(transcript.toString()),
            isTrue,
            reason:
                'The final transcript did not contain both expected phrases.',
          );
        }
      } finally {
        service.stop();
        await subscription.cancel();
      }
    },
    skip: key == null || key.isEmpty || pcmPath == null || pcmPath.isEmpty,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
