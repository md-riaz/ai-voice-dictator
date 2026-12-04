import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:record/record.dart';

import 'settings_store.dart';

typedef ModelCatalog = ({
  int statusCode,
  List<String> batchModels,
  List<String> liveModels,
});

class SettingsService {
  SettingsService({AudioRecorder? recorder, http.Client? client})
    : _recorder = recorder ?? AudioRecorder(),
      _client = client ?? http.Client();
  final AudioRecorder _recorder;
  final http.Client _client;
  Future<List<InputDevice>> listDevices() => _recorder.listInputDevices();
  Future<bool> hasPermission() => _recorder.hasPermission();
  Future<Stream<Uint8List>> startMic(InputDevice? device) =>
      _recorder.startStream(
        RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          numChannels: 1,
          sampleRate: 16000,
          device: device,
        ),
      );
  Stream<Amplitude> levels() =>
      _recorder.onAmplitudeChanged(const Duration(milliseconds: 100));
  Future<String?> stopMic() => _recorder.stop();
  Future<ModelCatalog> validateKey(String key) async {
    final response = await _client
        .get(
          Uri.https('generativelanguage.googleapis.com', '/v1beta/models', {
            'pageSize': '1000',
          }),
          headers: {'x-goog-api-key': key},
        )
        .timeout(const Duration(seconds: 15));
    final batch = <String>{};
    final live = <String>{};
    if (response.statusCode == 200) {
      Object? body;
      try {
        body = jsonDecode(response.body);
      } on FormatException {
        // Key status remains usable if the model listing is malformed.
      }
      if (body case {'models': final List<dynamic> models}) {
        for (final model in models) {
          if (model case {
            'name': final String name,
            'supportedGenerationMethods': final List<dynamic> methods,
          }) {
            if (!name.startsWith('models/')) continue;
            final id = name.substring('models/'.length);
            if (!SettingsStore.validModel(id)) continue;
            // Models.list reports API methods, without the input modalities.
            if (methods.contains('generateContent') &&
                SettingsStore.knownBatchModels.contains(id)) {
              batch.add(id);
            }
            if (methods.whereType<String>().any(
              (method) => method.toLowerCase() == 'bidigeneratecontent',
            )) {
              live.add(id);
            }
          }
        }
      }
    }
    return (
      statusCode: response.statusCode,
      batchModels: batch.toList()..sort(),
      liveModels: live.toList()..sort(),
    );
  }

  Future<void> dispose() async {
    _client.close();
    await _recorder.dispose();
  }
}
