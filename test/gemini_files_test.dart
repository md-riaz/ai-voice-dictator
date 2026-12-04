import 'dart:io';

import 'package:ai_voice_dictator/guardrails.dart';
import 'package:ai_voice_dictator/services/gemini_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const host = 'generativelanguage.googleapis.com';
  const fileUri = 'https://$host/v1beta/files/audio-1';
  const deadline = Duration(seconds: 5);
  late Directory temporaryDirectory;
  late File audio;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('gemini_files');
    audio = await File('${temporaryDirectory.path}/audio.wav')
        .writeAsBytes([1, 2, 3]);
  });

  tearDown(() => temporaryDirectory.delete(recursive: true));

  test('streams a long recording to Files and deletes it after use', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.queryParameters.isEmpty) {
        expect(request.headers['x-goog-api-key'], 'fake-key');
        expect(
          request.headers['x-goog-upload-header-content-type'],
          'audio/wav',
        );
        expect(request.headers['x-goog-upload-header-content-length'], '3');
        return http.Response(
          '',
          200,
          headers: {
            'x-goog-upload-url':
                'https://$host/upload/v1beta/files?upload_id=fake',
          },
        );
      }
      expect(request.url.queryParameters['upload_id'], 'fake');
      expect(request.headers['x-goog-upload-command'], 'upload, finalize');
      expect(request.headers['x-goog-api-key'], isNull);
      expect(request.bodyBytes, [1, 2, 3]);
      return http.Response(
        '{"file":{"name":"files/audio-1","uri":"$fileUri","state":"ACTIVE"}}',
        200,
      );
    });
    final upload = await uploadGeminiAudio(client, audio, 'fake-key', deadline);
    expect(upload.uri, fileUri);
    await upload.delete(
      createClient: () => MockClient((request) async {
        requests.add(request);
        return http.Response('', 200);
      }),
    );
    expect(requests.map((r) => '${r.method} ${r.url.path}'), [
      'POST /upload/v1beta/files',
      'POST /upload/v1beta/files',
      'DELETE /v1beta/files/audio-1',
    ]);
    expect(requests.last.url.host, host);
    expect(requests.last.headers['x-goog-api-key'], 'fake-key');
  });

  test('rejects off-host upload URLs without sending the recording', () async {
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response(
        '',
        200,
        headers: {'x-goog-upload-url': 'https://example.test/audio'},
      );
    });
    await expectLater(
      uploadGeminiAudio(client, audio, 'fake-key', deadline),
      throwsA(
        isA<DictationException>().having((e) => e.code, 'code', 'audio_upload'),
      ),
    );
    expect(requests, 1);
  });
}
