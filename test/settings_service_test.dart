import 'package:ai_voice_dictator/settings/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:record/record.dart';

class UnusedRecorder implements AudioRecorder {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the model listing powers both capability-specific selectors', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/v1beta/models');
      expect(request.headers['x-goog-api-key'], 'fake');
      return http.Response('''
{"models":[
  {"name":"models/gemini-batch","supportedGenerationMethods":["generateContent"]},
  {"name":"models/gemini-live","supportedGenerationMethods":["bidiGenerateContent"]},
  {"name":"models/gemini-embed","supportedGenerationMethods":["embedContent"]},
  {"name":"models/invalid/path","supportedGenerationMethods":["generateContent"]}
]}''', 200);
    });
    addTearDown(client.close);

    final result = await SettingsService(
      client: client,
      recorder: UnusedRecorder(),
    ).validateKey('fake');

    expect(calls, 1);
    expect(result.statusCode, 200);
    expect(result.batchModels, ['gemini-batch']);
    expect(result.liveModels, ['gemini-live']);
  });
}
