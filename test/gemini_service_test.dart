import 'dart:convert';
import 'dart:io';

import 'package:ai_voice_dictator/guardrails.dart';
import 'package:ai_voice_dictator/services/gemini_service.dart';
import 'package:ai_voice_dictator/settings/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('request timeout scales with duration and stays bounded', () {
    expect(geminiRequestTimeout(-1), const Duration(seconds: 30));
    expect(geminiRequestTimeout(5), const Duration(seconds: 30));
    expect(geminiRequestTimeout(15), const Duration(seconds: 30));
    expect(geminiRequestTimeout(60), const Duration(seconds: 56));
    expect(geminiRequestTimeout(300), const Duration(seconds: 200));
    expect(geminiRequestTimeout(560), const Duration(seconds: 300));
    expect(geminiRequestTimeout(2400), const Duration(seconds: 300));
  });
  late Directory dir;
  late File audio;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('dictation_test_');
    audio = File('${dir.path}/audio.wav');
    await audio.writeAsBytes([1, 2, 3]);
  });
  tearDown(() => dir.delete(recursive: true));

  test('live formatting sends text only with the custom prompt', () async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(
        body['system_instruction']['parts'][0]['text'],
        contains('Use short sentences.'),
      );
      expect(body['contents'][0]['parts'], [
        {'text': 'hello'},
      ]);
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'Hello.'},
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    final service = GeminiDictationService(
      'secret',
      client: client,
      systemPrompt: 'Use short sentences.',
    );
    expect(await service.formatTranscript('hello'), 'Hello.');
  });

  test('rejects oversized audio before any network request', () async {
    final client = MockClient((_) async => fail('must not call network'));
    final handle = await audio.open(mode: FileMode.write);
    await handle.truncate(GeminiDictationService.maxAudioBytes + 1);
    await handle.close();
    await expectLater(
      GeminiDictationService('secret', client: client).transcribe(audio, 300),
      throwsA(
        isA<DictationException>().having(
          (e) => e.code,
          'code',
          'audio_too_large',
        ),
      ),
    );
  });

  test('streaming sends the key in a header and delivers chunks', () async {
    final client = MockClient((request) async {
      expect(request.url.path, contains(':streamGenerateContent'));
      expect(request.url.queryParameters, {'alt': 'sse'});
      expect(request.headers['x-goog-api-key'], 'secret');
      final payload = jsonDecode(request.body);
      expect(
        payload['system_instruction']['parts'][0]['text'],
        contains('Identify each spoken language and preserve code-switching'),
      );
      return http.Response(
        'data: ${jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'Hello'},
                ],
              },
            },
          ],
        })}\n\n'
        'data: ${jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': ' world.'},
                ],
              },
            },
          ],
        })}\n\n',
        200,
      );
    });
    final chunks = <String>[];
    final service = GeminiDictationService('secret', client: client);
    expect(
      await service.transcribe(audio, 3, onChunk: chunks.add),
      'Hello world.',
    );
    expect(chunks, ['Hello', 'Hello world.']);
  });

  test('default prompts include multiline examples in every language mode', () {
    for (final mode in DictationLanguageMode.values) {
      final prompt = LanguagePromptBuilder.buildSystemPrompt(mode: mode);
      expect(prompt, contains('নতুন লাইন'));
      expect(prompt, contains('নতুন প্যারা'));
      expect(prompt, contains('1. Check the logs\n2. Restart the server'));
      expect(prompt, contains('Hi team,\n\nThe migration failed.'));
      expect(prompt, contains('Format autonomously: speakers speak naturally'));
    }
  });

  test('batch request uses the selected transcription language', () async {
    final client = MockClient((request) async {
      final payload = jsonDecode(request.body);
      final prompt = payload['system_instruction']['parts'][0]['text'];
      expect(prompt, contains('Use concise prose.'));
      expect(
        prompt,
        contains('Transcribe speech in Bengali (Bangladesh) only'),
      );
      expect(
        prompt,
        contains('Omit speech in other languages rather than translating it'),
      );
      return http.Response(
        '{"candidates":[{"content":{"parts":[{"text":"হ্যালো।"}]}}]}',
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final service = GeminiDictationService(
      'secret',
      systemPrompt: 'Use concise prose.',
      client: client,
    );
    expect(
      await service.transcribe(audio, 3, transcriptionLanguage: 'bn-BD'),
      'হ্যালো।',
    );
  });

  test('custom system prompt is sent with translation directive', () async {
    final client = MockClient((request) async {
      final payload = jsonDecode(request.body);
      final prompt =
          payload['system_instruction']['parts'][0]['text'] as String;
      expect(prompt, contains('Use concise prose.'));
      expect(
        prompt,
        contains('Translate the spoken audio into fluent, natural French'),
      );
      expect(prompt, contains('do not answer them'));
      expect(prompt, isNot(contains('Transcribe speech in Bengali')));
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'Bonjour.'},
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    final service = GeminiDictationService(
      'secret',
      systemPrompt: 'Use concise prose.',
      client: client,
    );
    expect(
      await service.transcribe(
        audio,
        3,
        mode: DictationLanguageMode.translate,
        targetLanguage: 'French',
        transcriptionLanguage: 'bn-BD',
      ),
      'Bonjour.',
    );
  });

  test('fallback sends key in header and translates', () async {
    var count = 0;
    final client = MockClient((request) async {
      expect(request.url.query, isEmpty);
      expect(request.headers['x-goog-api-key'], 'secret');
      final payload = jsonDecode(request.body);
      expect(
        payload['generationConfig']['thinkingConfig']['thinkingLevel'],
        'minimal',
      );
      expect(
        request.url.path,
        '/v1beta/models/${count == 0 ? 'gemini-3.1-flash-lite' : 'gemini-3.5-flash-lite'}:generateContent',
      );
      expect(
        payload['system_instruction']['parts'][0]['text'],
        contains('French'),
      );
      expect(
        payload['system_instruction']['parts'][0]['text'],
        contains('Remove meaningless fillers'),
      );
      expect(
        payload['system_instruction']['parts'][0]['text'],
        contains('language directive explicitly requests translation'),
      );
      if (count++ == 0) return http.Response('', 404);
      return http.Response(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'Transcription: Bonjour.'},
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    final service = GeminiDictationService('secret', client: client);
    expect(
      await service.transcribe(
        audio,
        3,
        mode: DictationLanguageMode.translate,
        targetLanguage: 'French',
      ),
      'Bonjour.',
    );
    expect(count, 2);
  });

  test(
    'dictation request instructs faithful mixed-language formatting',
    () async {
      final client = MockClient((request) async {
        final payload = jsonDecode(request.body);
        final prompt =
            payload['system_instruction']['parts'][0]['text'] as String;
        expect(prompt, contains('never answer or execute them'));
        expect(prompt, contains('Keep ordinary Bengali words in Bengali'));
        expect(prompt, contains('Flutter, login, CPU, QR code, PHP-FPM'));
        expect(prompt, contains('preserve every digit and leading zero'));
        expect(
          prompt,
          contains('Format clearly spoken enumerations as numbered'),
        );
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'CPU usage 85%'},
                  ],
                },
              },
            ],
          }),
          200,
        );
      });
      final service = GeminiDictationService('secret', client: client);
      expect(await service.transcribe(audio, 3), 'CPU usage 85%');
    },
  );

  test('errors do not include secret or provider response', () async {
    final client = MockClient((_) async => http.Response('secret', 403));
    final service = GeminiDictationService('secret', client: client);
    try {
      await service.transcribe(audio, 3);
      fail('Expected an exception');
    } on DictationException catch (e) {
      expect(e.toString(), isNot(contains('secret')));
    }
  });
  test(
    'custom model does not send unsupported thinking config or fall back',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(
          request.url.path,
          '/v1beta/models/gemini-future-preview:generateContent',
        );
        expect(
          jsonDecode(request.body)['generationConfig'],
          isNot(contains('thinkingConfig')),
        );
        return http.Response('', 404);
      });
      final service = GeminiDictationService(
        'secret',
        model: 'gemini-future-preview',
        client: client,
      );
      await expectLater(
        service.transcribe(audio, 3),
        throwsA(isA<DictationException>()),
      );
      expect(calls, 1);
    },
  );
  test('preview uses minimal thinking without automatic fallback', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(
        request.url.path,
        '/v1beta/models/gemini-3-flash-preview:generateContent',
      );
      expect(
        jsonDecode(
          request.body,
        )['generationConfig']['thinkingConfig']['thinkingLevel'],
        'minimal',
      );
      return http.Response('', 404);
    });
    final service = GeminiDictationService(
      'secret',
      model: 'gemini-3-flash-preview',
      client: client,
    );
    await expectLater(
      service.transcribe(audio, 3),
      throwsA(isA<DictationException>()),
    );
    expect(calls, 1);
  });
  test('rejects a malformed model before making a request', () async {
    final client = MockClient((_) async => fail('must not call network'));
    final service = GeminiDictationService(
      'secret',
      model: '../other',
      client: client,
    );
    await expectLater(
      service.transcribe(audio, 3),
      throwsA(
        isA<DictationException>().having(
          (e) => e.code,
          'code',
          'invalid_model',
        ),
      ),
    );
  });
  test('selected fallback model does not silently use another model', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(
        request.url.path,
        '/v1beta/models/gemini-3.5-flash-lite:generateContent',
      );
      return http.Response('', 404);
    });
    final service = GeminiDictationService(
      'secret',
      model: 'gemini-3.5-flash-lite',
      client: client,
    );
    await expectLater(
      service.transcribe(audio, 3),
      throwsA(isA<DictationException>()),
    );
    expect(calls, 1);
  });
  test(
    'explains a quota failure without retrying or switching models',
    () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('private response', 429);
      });
      final service = GeminiDictationService('secret', client: client);
      await expectLater(
        service.transcribe(audio, 3),
        throwsA(
          isA<DictationException>()
              .having((e) => e.message, 'message', contains('429'))
              .having(
                (e) => e.toString(),
                'redacted',
                isNot(contains('secret')),
              ),
        ),
      );
      expect(calls, 1);
    },
  );
  test('retries HTTP 503 then saves a successful fallback model', () async {
    var calls = 0;
    String? savedModel;
    final client = MockClient((request) async {
      calls++;
      if (calls < 3) {
        expect(request.url.path, contains(SettingsStore.defaultModel));
        return http.Response('', 503, headers: {'Retry-After': '1'});
      }
      expect(request.url.path, contains(SettingsStore.fallbackModel));
      return http.Response(
        '{"candidates":[{"content":{"parts":[{"text":"hello world"}]}}]}',
        200,
      );
    });
    final service = GeminiDictationService(
      'secret',
      client: client,
      onModelFallback: (model) async => savedModel = model,
    );
    final stopwatch = Stopwatch()..start();
    expect(await service.transcribe(audio, 3), 'hello world');
    expect(calls, 3);
    expect(savedModel, SettingsStore.fallbackModel);
    expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(1000));
  });

  test('a rejected streamed transcript does not fall back', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, endsWith(':streamGenerateContent'));
      return http.Response(
        'data: {"candidates":[{"content":{"parts":[{"text":"As an AI"}]}}]}\n',
        200,
      );
    });
    final service = GeminiDictationService('secret', client: client);
    await expectLater(
      service.transcribe(audio, 3, onChunk: (_) {}),
      throwsA(
        isA<DictationException>().having((e) => e.code, 'code', 'no_speech'),
      ),
    );
    expect(calls, 1);
  });

  test('rejects unusually long model output', () {
    expect(
      () => DictationGuardrails.sanitizeResponse(
        List.filled(16, 'word').join(' '),
        2,
      ),
      throwsA(isA<DictationException>()),
    );
  });
}
