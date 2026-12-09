import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_voice_dictator/services/live_transcribe_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('waits for setup, frames PCM, and drains the final segment', (
    tester,
  ) async {
    final socket = _FakeSocket();
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      languageCodes: const ['en-US'],
      customVocabulary: const ['Velora'],
      connect: () async => socket,
    );
    final events = <String>[];
    service.interim.listen((text) => events.add('interim:$text'));
    service.finalSegment.listen((text) => events.add('final:$text'));

    service.start();
    service.add(_pcm(3600, 1));
    await tester.pump();
    expect(socket.sent, [
      {
        'setup': {
          'model': 'models/gemini-3.5-transcribe-live',
          'generationConfig': {
            'responseModalities': ['TEXT'],
          },
          'inputAudioTranscription': {
            'languageCodes': ['en-US'],
            'customVocabulary': ['Velora'],
          },
        },
      },
    ]);
    socket.receive({'setupComplete': {}}, binary: true);
    await tester.pump();
    expect(socket.audio, [_pcm(3200, 1)]);
    socket.content(interim: 'hello', segment: 'hello world');

    final finishing = service.finish();
    await tester.pump();
    expect(socket.audio, [_pcm(3200, 1), _pcm(400, 1)]);
    expect(socket.sent.last, _audioEnd);
    socket.content(done: true);
    await tester.pump(const Duration(milliseconds: 750));
    expect(socket.closed, isFalse);
    socket.content(interim: 'good');
    await tester.pump(const Duration(milliseconds: 500));
    expect(socket.closed, isFalse);
    socket.content(segment: 'goodbye', endOffset: '0.1125s');
    await tester.pump();
    await finishing;

    expect(events, [
      'interim:hello',
      'final:hello world',
      'interim:good',
      'final:goodbye',
    ]);
    expect(service.failed, isFalse);
    expect(socket.closed, isTrue);
  });

  testWidgets('rotation delivers each frame and final segment once', (
    tester,
  ) async {
    final first = _FakeSocket();
    final second = _FakeSocket();
    var attempts = 0;
    const interval = Duration(seconds: 1);
    final segments = <String>[];
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      connect: () async => ++attempts == 1 ? first : second,
      rotationInterval: interval,
    );
    service.finalSegment.listen(segments.add);
    service.start();
    await tester.pump();
    expect(
      first.sent.single['setup']['inputAudioTranscription']['languageCodes'],
      isEmpty,
    );
    first.receive({'setupComplete': {}});
    await tester.pump();
    service.add(_pcm(3200, 1));
    await tester.pump(interval);

    expect(first.sent.last, _audioEnd);
    service.add(_pcm(1600, 2));
    expect(second.sent, isEmpty);
    first.content(segment: 'first', endOffset: '0.1s', done: true);
    await tester.pump();
    expect(first.closed, isTrue);
    expect(service.failed, isFalse);
    expect(second.sent, hasLength(1));
    service.add(_pcm(1600, 3));
    expect(second.audio, isEmpty);
    second.receive({'setupComplete': {}});
    await tester.pump();
    expect(first.audio, [_pcm(3200, 1)]);
    expect(second.audio, [
      [..._pcm(1600, 2), ..._pcm(1600, 3)],
    ]);

    final finishing = service.finish();
    await tester.pump();
    second.content(segment: 'second', endOffset: '0.1s', done: true);
    await tester.pump();
    await finishing;
    expect(segments, ['first', 'second']);
    expect(service.failed, isFalse);
    expect(attempts, 2);
  });

  testWidgets('HTTP 429 at upgrade is terminal', (tester) async {
    var attempts = 0;
    final audit = <String>[];
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      onAudit: audit.add,
      connect: () async {
        attempts++;
        throw const WebSocketException('rate limited', 429);
      },
    );
    service.start();
    await tester.pump();
    await service.finish();

    expect(attempts, 1);
    expect(service.quotaExceeded, isTrue);
    expect(service.failed, isTrue);
    expect(audit, contains(contains('httpStatus=429')));
    expect(audit.join(), isNot(contains('rate limited')));
  });

  testWidgets('quota closes are terminal', (tester) async {
    final socket = _FakeSocket();
    var attempts = 0;
    final statuses = <String>[];
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      onStatus: statuses.add,
      connect: () async {
        attempts++;
        return socket;
      },
    );
    service.start();
    await tester.pump();
    socket.receive({'setupComplete': {}});
    await tester.pump();
    socket.disconnect(1013, 'RESOURCE_EXHAUSTED');
    await tester.pump();
    await service.finish();

    expect(attempts, 1);
    expect(service.quotaExceeded, isTrue);
    expect(service.failed, isTrue);
    expect(statuses, [
      LiveTranscribeService.connecting,
      LiveTranscribeService.listening,
      LiveTranscribeService.unavailable,
    ]);
  });

  testWidgets('losing audio allows one reconnect and still needs recovery', (
    tester,
  ) async {
    final first = _FakeSocket();
    final second = _FakeSocket();
    var attempts = 0;
    final received = <String>[];
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      connect: () async => ++attempts == 1 ? first : second,
    );
    service.interim.listen(received.add);
    service.finalSegment.listen(received.add);
    service.start();
    await tester.pump();
    first.receive({'setupComplete': {}});
    await tester.pump();
    service.add(_pcm(3200, 1));
    first.disconnect(1006);
    await tester.pump();
    expect(service.failed, isTrue);
    service.add(_pcm(3200, 2));
    second.receive({'setupComplete': {}});
    await tester.pump();
    expect(second.audio, [_pcm(3200, 2)]);
    second.content(interim: 'preview', segment: 'unreliable');
    second.disconnect(1006);
    await tester.pump();
    await service.finish();

    expect(attempts, 2);
    expect(received, ['preview']);
    expect(service.quotaExceeded, isFalse);
  });

  testWidgets(
    'manual activity requires a fresh final and generation complete',
    (tester) async {
      final socket = _FakeSocket();
      final service = LiveTranscribeService(
        apiKey: 'test-key',
        model: 'gemini-3.5-transcribe-live',
        manualActivity: true,
        connect: () async => socket,
      );
      service.start();
      await tester.pump();
      expect(socket.sent.single['setup']['realtimeInputConfig'], {
        'automaticActivityDetection': {'disabled': true},
      });
      socket.receive({'setupComplete': {}});
      await tester.pump();
      service.add(_pcm(100, 1));
      socket.content(segment: 'earlier text', generationComplete: true);
      final finishing = service.finish();
      await tester.pump();
      expect(socket.sent[1], {
        'realtimeInput': {'activityStart': <String, Object>{}},
      });
      expect(socket.audio, [_pcm(100, 1)]);
      expect(socket.sent.last, {
        'realtimeInput': {'activityEnd': <String, Object>{}},
      });
      socket.content(segment: 'last words');
      await tester.pump();
      expect(socket.closed, isFalse);
      socket.content(generationComplete: true);
      await finishing;

      expect(socket.closed, isTrue);
      expect(service.failed, isFalse);
    },
  );

  testWidgets('keeps earlier finals when the trailing activity is empty', (
    tester,
  ) async {
    final socket = _FakeSocket();
    const drainTimeout = Duration(milliseconds: 100);
    final audit = <String>[];
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      manualActivity: true,
      connect: () async => socket,
      drainTimeout: drainTimeout,
      onAudit: audit.add,
    );
    service.start();
    await tester.pump();
    socket.receive({'setupComplete': {}});
    await tester.pump();
    socket.content(segment: 'complete sentence', generationComplete: true);
    service.add(_pcm(100, 1));

    final finishing = service.finish();
    await tester.pump();
    await tester.pump(drainTimeout);
    await finishing;

    expect(service.failed, isFalse);
    expect(audit, contains('finish accepted empty trailing activity'));
  });

  testWidgets('manual typing commits a pause, then drains remaining speech', (
    tester,
  ) async {
    final socket = _FakeSocket();
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      manualActivity: true,
      splitOnPauses: true,
      connect: () async => socket,
    );
    final finals = <String>[];
    service.finalSegment.listen(finals.add);
    service.start();
    await tester.pump();
    socket.receive({'setupComplete': {}});
    await tester.pump();
    service.add(_pcm(9600, 1));
    service.add(_pcm(19200, 0));
    expect(socket.sent.last['realtimeInput'], {'activityEnd': {}});
    service.add(_pcm(3200, 2));
    expect(socket.audio.last, _pcm(3200, 0));
    socket.content(segment: 'first', generationComplete: true);
    await tester.pump();
    expect(finals, ['first']);
    expect(socket.audio.last, _pcm(3200, 2));
    final finishing = service.finish();
    await tester.pump();
    expect(socket.sent.last['realtimeInput'], {'activityEnd': {}});
    socket.content(segment: 'second', generationComplete: true);
    await finishing;
    expect(finals, ['first', 'second']);
    expect(service.failed, isFalse);
  });

  testWidgets('a 700ms blip and a slow final keep the live socket open', (
    tester,
  ) async {
    final socket = _FakeSocket();
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      manualActivity: true,
      splitOnPauses: true,
      connect: () async => socket,
    );
    final finals = <String>[];
    service.finalSegment.listen(finals.add);
    service.start();
    await tester.pump();
    socket.receive({'setupComplete': {}});
    await tester.pump();

    service.add(_pcm(3200, 1));
    service.add(_pcm(19200, 0));
    expect(socket.sent.last['realtimeInput'], contains('audio'));
    service.add(_pcm(9600, 2));
    service.add(_pcm(19200, 0));
    expect(socket.sent.last['realtimeInput'], {'activityEnd': {}});

    service.add(_pcm(3200, 3));
    socket.content(done: true, generationComplete: true);
    await tester.pump(const Duration(seconds: 9));
    expect(socket.closed, isFalse);
    expect(service.failed, isFalse);
    socket.content(segment: 'late final');
    await tester.pump();
    expect(finals, ['late final']);
    expect(socket.audio.last, _pcm(3200, 3));

    final finishing = service.finish();
    await tester.pump();
    socket.content(segment: 'short last word', generationComplete: true);
    await finishing;
    expect(finals, ['late final', 'short last word']);
    expect(service.failed, isFalse);
  });

  testWidgets('missing finish acknowledgment requires batch recovery', (
    tester,
  ) async {
    final socket = _FakeSocket();
    const drainTimeout = Duration(milliseconds: 100);
    final audit = <String>[];
    final service = LiveTranscribeService(
      apiKey: 'test-key',
      model: 'gemini-3.5-transcribe-live',
      connect: () async => socket,
      drainTimeout: drainTimeout,
      onAudit: audit.add,
    );
    service.start();
    await tester.pump();
    socket.receive({'setupComplete': {}});
    await tester.pump();
    service.add(_pcm(100, 1));
    final finishing = service.finish();
    await tester.pump();
    expect(socket.sent.last, _audioEnd);
    socket.content(segment: 'earlier segment', endOffset: '0.001s', done: true);
    await tester.pump(drainTimeout);
    await finishing;

    expect(service.failed, isTrue);
    expect(socket.closed, isTrue);
    expect(
      audit,
      contains(
        contains('finalText=true generationComplete=false turnComplete=true'),
      ),
    );
    expect(audit, contains(contains('drain timeout socketState=1 frames=1')));
    expect(audit, contains(contains('waitingFor=finalAudioCoverage')));
    expect(audit.join(), isNot(contains('earlier segment')));
  });
}

const _audioEnd = {
  'realtimeInput': {'audioStreamEnd': true},
};

Uint8List _pcm(int length, int byte) =>
    Uint8List(length)..fillRange(0, length, byte);

class _FakeSocket extends Stream<dynamic> implements WebSocket {
  final _messages = StreamController<Object?>(sync: true);
  final sent = <Map<String, dynamic>>[];
  bool closed = false;

  @override
  int get readyState => closed ? WebSocket.closed : WebSocket.open;

  @override
  int? closeCode;

  @override
  String? closeReason;

  List<Uint8List> get audio => [
    for (final message in sent)
      if (message['realtimeInput'] case {
        'audio': {
          'data': final String data,
          'mimeType': 'audio/pcm;rate=16000',
        },
      })
        base64Decode(data),
  ];

  void receive(Map<String, Object> value, {bool binary = false}) {
    final text = jsonEncode(value);
    _messages.add(binary ? utf8.encode(text) : text);
  }

  void content({
    String? interim,
    String? segment,
    String? endOffset,
    bool done = false,
    bool generationComplete = false,
  }) {
    receive({
      'serverContent': {
        if (interim != null) 'interimInputTranscription': {'text': interim},
        if (segment != null)
          'inputTranscription': {'text': segment, 'endOffset': ?endOffset},
        if (done) 'turnComplete': true,
        if (generationComplete) 'generationComplete': true,
      },
    });
  }

  void disconnect(int code, [String? reason]) {
    closeCode = code;
    closeReason = reason;
    unawaited(_messages.close());
  }

  @override
  void add(dynamic data) =>
      sent.add(jsonDecode(data as String) as Map<String, dynamic>);

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    unawaited(_messages.close());
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _messages.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
