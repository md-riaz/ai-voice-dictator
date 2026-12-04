import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../guardrails.dart';

const _host = 'generativelanguage.googleapis.com';
const _uploadError = DictationException(
  'audio_upload',
  'Gemini could not prepare the long recording for transcription.',
);
final _fileName = RegExp(r'^files/[a-zA-Z0-9-]+$');

class GeminiAudioUpload {
  GeminiAudioUpload._(this.uri, this._name, this._key);

  final String uri;
  final String _name;
  final String _key;

  Future<void> delete({http.Client Function()? createClient}) async {
    final cleanup = createClient?.call() ?? http.Client();
    try {
      final response = await cleanup
          .send(
            http.Request('DELETE', Uri.https(_host, '/v1beta/$_name'))
              ..followRedirects = false
              ..headers['x-goog-api-key'] = _key,
          )
          .timeout(const Duration(seconds: 5));
      await response.stream.drain<void>().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Gemini expires uploaded files automatically if cleanup fails.
    } finally {
      cleanup.close();
    }
  }
}

Future<GeminiAudioUpload> uploadGeminiAudio(
  http.Client client,
  File file,
  String key,
  Duration timeout,
) async {
  final elapsed = Stopwatch()..start();
  Duration remaining() => timeout - elapsed.elapsed;

  Future<http.Response> send(http.BaseRequest request) async {
    request.followRedirects = false;
    final response = await client.send(request).timeout(remaining());
    final body = await http.Response.fromStream(response).timeout(remaining());
    if (body.statusCode == 429) {
      throw const DictationException(
        'quota_exceeded',
        'Gemini quota or rate limit reached (HTTP 429). Check your API quota.',
      );
    }
    if (body.statusCode != 200) throw _uploadError;
    return body;
  }

  GeminiAudioUpload? upload;
  try {
    final size = await file.length();
    final start = await send(
      http.Request('POST', Uri.https(_host, '/upload/v1beta/files'))
        ..headers.addAll({
          'x-goog-api-key': key,
          'content-type': 'application/json',
          'x-goog-upload-protocol': 'resumable',
          'x-goog-upload-command': 'start',
          'x-goog-upload-header-content-length': '$size',
          'x-goog-upload-header-content-type': 'audio/wav',
        })
        ..body = '{"file":{"displayName":"Dictation audio"}}',
    );
    final url = Uri.tryParse(start.headers['x-goog-upload-url'] ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.host != _host ||
        url.userInfo.isNotEmpty ||
        url.port != 443) {
      throw _uploadError;
    }

    final request = _AudioRequest(url, file)
      ..contentLength = size
      ..headers.addAll({
        'x-goog-upload-offset': '0',
        'x-goog-upload-command': 'upload, finalize',
      });
    final response = await send(request);
    final body = jsonDecode(response.body);
    if (body
        case {
          'file': {
            'name': final String name,
            'uri': final String uri,
            'state': final String initialState,
          },
        }
        when _fileName.hasMatch(name) &&
            Uri.tryParse(uri) == Uri.https(_host, '/v1beta/$name')) {
      upload = GeminiAudioUpload._(uri, name, key);
      var state = initialState;
      while (state == 'PROCESSING' && remaining() > Duration.zero) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (remaining() <= Duration.zero) throw _uploadError;
        final status = await send(
          http.Request('GET', Uri.https(_host, '/v1beta/$name'))
            ..headers['x-goog-api-key'] = key,
        );
        final body = jsonDecode(status.body);
        state = body is Map<String, dynamic> && body['state'] is String
            ? body['state'] as String
            : 'FAILED';
      }
      if (state == 'ACTIVE') return upload;
    }
    throw _uploadError;
  } on DictationException {
    await upload?.delete();
    rethrow;
  } catch (_) {
    await upload?.delete();
    throw _uploadError;
  }
}

class _AudioRequest extends http.BaseRequest {
  _AudioRequest(Uri url, this.file) : super('POST', url);

  final File file;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(file.openRead());
  }
}
