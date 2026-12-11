import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_voice_dictator/services/audio_service.dart';
import 'package:ai_voice_dictator/guardrails.dart';
import 'package:ai_voice_dictator/services/desktop_service.dart';
import 'package:ai_voice_dictator/services/dictation_service.dart';
import 'package:ai_voice_dictator/services/gemini_service.dart';
import 'package:ai_voice_dictator/services/live_transcribe_service.dart';
import 'package:ai_voice_dictator/services/password_guard.dart';
import 'package:ai_voice_dictator/settings/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSettings implements SettingsStore {
  final events = <String>[];
  List<String> technicalDetails = const [];
  String transcriptionLanguage = 'auto';
  @override
  Future<String> apiKey() async => 'test';
  @override
  String? deviceId() => null;
  @override
  String language() => transcriptionLanguage;
  @override
  String targetLanguage() => 'English';
  @override
  String model() => SettingsStore.defaultModel;
  @override
  String? systemPrompt() => null;
  @override
  bool typeText() => false;
  @override
  bool restoreClipboard() => false;
  @override
  bool streamPreview() => false;
  @override
  Future<int> addHistory(
    String text,
    Duration duration, {
    Duration? capturedAudio,
    Duration? submittedAudio,
    Duration? afterStop,
    Duration? geminiRequest,
    List<String> technicalDetails = const [],
    String? mode,
  }) async {
    events.add('history:$text');
    this.technicalDetails = technicalDetails;
    return 1;
  }

  @override
  Future<void> updateTechnicalDetails(int id, List<String> details) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeAudio implements AudioService {
  FakeAudio(this.file);
  final File file;
  @override
  Future<void> start({String? deviceId}) async {}
  @override
  Future<void> startLive(
    void Function(Uint8List data) onData, {
    String? deviceId,
  }) async {
    onData(Uint8List(1000 * 32));
  }

  @override
  Future<RecordedAudioResult?> stop() async =>
      RecordedAudioResult(file: file, durationMs: 1000);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class EmptyAudio extends FakeAudio {
  EmptyAudio(super.file);
  @override
  Future<RecordedAudioResult?> stop() async => null;
}

class FailingHistorySettings extends FakeSettings {
  @override
  Future<int> addHistory(
    String text,
    Duration duration, {
    Duration? capturedAudio,
    Duration? submittedAudio,
    Duration? afterStop,
    Duration? geminiRequest,
    List<String> technicalDetails = const [],
    String? mode,
  }) async => throw StateError('disk full');
}

class FakeDesktop implements DesktopService {
  FakeDesktop(this.events);
  final List<String> events;
  int target = 42;
  @override
  int captureTarget() => target;
  @override
  Future<String?> targetApplication(int target) async => 'TestApp.exe';
  bool copyFails = false;
  bool typingFails = false;
  bool? allowedHeldModifiers;
  @override
  Future<void> copyTranscript(String text) async {
    if (copyFails) throw StateError('Clipboard unavailable');
    events.add('copy:$text');
  }

  @override
  Future<void> typeText(
    String text,
    int target, {
    bool Function()? active,
    void Function(String)? onAudit,
    bool allowHeldModifiers = false,
  }) async {
    allowedHeldModifiers = allowHeldModifiers;
    events.add('type:$text');
    onAudit?.call('fake dispatch complete');
    if (typingFails) throw StateError('Typing failed');
  }

  @override
  Future<void> paste(
    String text,
    int target, {
    bool restoreClipboard = false,
    bool Function()? active,
  }) async {
    events.add('paste:$text:$target');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeLiveTransport extends LiveTranscribeService {
  FakeLiveTransport(this.segments, {this.failed = false})
    : super(apiKey: 'fake', model: SettingsStore.defaultLiveModel);
  final List<String> segments;
  @override
  final bool failed;
  final _interim = StreamController<String>.broadcast();
  final _final = StreamController<String>();
  @override
  Stream<String> get interim => _interim.stream;
  @override
  Stream<String> get finalSegment => _final.stream;
  void emitInterim(String text) => _interim.add(text);
  void emitFinal(String text) => _final.add(text);
  @override
  void start() {}
  @override
  void add(Uint8List bytes) {}
  @override
  Future<void> finish() async {
    for (final segment in segments) {
      _final.add(segment);
    }
    await Future.wait([_final.close(), _interim.close()]);
  }
}

void main() {
  test('cancelling a pending transcription prevents late delivery', () async {
    final dir = await Directory.systemTemp.createTemp('cancel_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FakeSettings();
    final started = Completer<void>();
    final response = Completer<String>();
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      transcribe: (_, _, _, _, _, _, _) {
        started.complete();
        return response.future;
      },
    );
    await service.start();
    final operation = service.finish();
    await started.future;
    service.cancelProcessing();
    response.complete('late response');
    await expectLater(operation, throwsA(isA<DictationException>()));
    expect(settings.events, isEmpty);
    expect(await file.exists(), isFalse);
  });

  test('password or unknown field blocks recording', () async {
    final settings = FakeSettings();
    for (final status in [
      PasswordFieldStatus.password,
      PasswordFieldStatus.unknown,
    ]) {
      final service = DictationService(
        settings,
        FakeAudio(File('unused')),
        FakeDesktop(settings.events),
        passwordCheck: () async => status,
      );
      await expectLater(service.start(), throwsA(isA<DictationException>()));
    }
  });

  test(
    'password detected before upload deletes audio without sending',
    () async {
      final dir = await Directory.systemTemp.createTemp('dictation_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/audio.wav');
      await file.writeAsBytes(List.filled(9000, 1));
      final settings = FakeSettings();
      var checks = 0;
      var sent = false;
      final service = DictationService(
        settings,
        FakeAudio(file),
        FakeDesktop(settings.events),
        passwordCheck: () async => ++checks == 1
            ? PasswordFieldStatus.other
            : PasswordFieldStatus.password,
        transcribe: (file, seconds, key, mode, target, model, language) async {
          sent = true;
          return 'Hello';
        },
      );
      await service.start();
      await expectLater(service.finish(), throwsA(isA<DictationException>()));
      expect(sent, isFalse);
      expect(await file.exists(), isFalse);
    },
  );

  test('password detected after transcription blocks insertion', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FakeSettings();
    var checks = 0;
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      passwordCheck: () async => ++checks < 3
          ? PasswordFieldStatus.other
          : PasswordFieldStatus.password,
      transcribe: (_, _, _, _, _, _, _) async => 'Hello',
    );
    await service.start();
    await expectLater(service.finish(), throwsA(isA<DictationException>()));
    expect(settings.events, ['copy:Hello', 'history:Hello']);
  });

  test('history failure does not block paste or discard clipboard', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FailingHistorySettings();
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      transcribe: (_, _, _, _, _, _, _) async => 'Hello',
    );
    await service.start();
    await service.finish();
    expect(service.historySaveFailed, isTrue);
    expect(settings.events, ['copy:Hello', 'paste:Hello:42']);
    expect(await file.exists(), isFalse);
  });
  test('explains when no audio was captured', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final settings = FakeSettings();
    final service = DictationService(
      settings,
      EmptyAudio(File('${dir.path}/audio.wav')),
      FakeDesktop(settings.events),
    );
    await service.start();
    await expectLater(
      service.finish(),
      throwsA(
        isA<DictationException>().having((e) => e.code, 'code', 'audio_empty'),
      ),
    );
  });
  test('uses confirmed live text when the recording disappears', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/missing.wav');
    final settings = FakeSettings();
    var audioRequests = 0;
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      createLiveTransport: (_) => FakeLiveTransport(['Hello'], failed: true),
      transcribe: (_, _, _, _, _, _, _) async {
        audioRequests++;
        return 'from audio';
      },
    )..onLivePreview = (_) {};
    await service.start();
    await expectLater(
      service.finish(),
      throwsA(
        isA<DictationException>().having(
          (error) => error.code,
          'code',
          'live_delivery_fallback',
        ),
      ),
    );
    expect(audioRequests, 0);
    expect(settings.events, ['type:Hello', 'copy:Hello', 'history:Hello']);
  });
  test(
    'reports a safe error when the recording disappears without text',
    () async {
      final dir = await Directory.systemTemp.createTemp('dictation_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/missing.wav');
      final settings = FakeSettings();
      final service = DictationService(
        settings,
        FakeAudio(file),
        FakeDesktop(settings.events),
      );
      await service.start();
      await expectLater(
        service.finish(),
        throwsA(
          isA<DictationException>()
              .having((error) => error.code, 'code', 'audio_missing')
              .having(
                (error) => error.message,
                'message',
                isNot(contains(file.path)),
              ),
        ),
      );
      expect(settings.events, isEmpty);
    },
  );
  test('keeps transcript in history when playground focus is lost', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FakeSettings();
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      canPaste: () => false,
      transcribe: (_, _, _, _, _, _, _) async => 'Hello',
    );
    await service.start();
    await expectLater(
      service.finish(),
      throwsA(
        isA<DictationException>()
            .having((e) => e.code, 'code', 'clipboard_fallback')
            .having(
              (e) => e.message,
              'message',
              contains(
                'Could not paste automatically. Your text is copied to clipboard!',
              ),
            ),
      ),
    );
    expect(settings.events, ['copy:Hello', 'history:Hello']);
    expect(await file.exists(), false);
  });
  test('saves transcript before paste and deletes temporary audio', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FakeSettings();
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      transcribe: (file, seconds, key, mode, target, model, language) async {
        expect(mode, DictationLanguageMode.translate);
        return 'Hello';
      },
    );
    await service.start(translate: true);
    await service.finish();
    expect(settings.events, ['copy:Hello', 'history:Hello', 'paste:Hello:42']);
    expect(await file.exists(), false);
  });
  test('deletes temporary audio when transcription fails', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FakeSettings();
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      transcribe: (_, _, _, _, _, _, _) async => throw StateError('failed'),
    );
    await service.start();
    await expectLater(service.finish(), throwsStateError);
    expect(settings.events, isEmpty);
    expect(await file.exists(), false);
  });

  test('skips full recovery when live dictation had no speech', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 0));
    final settings = FakeSettings();
    var fullTranscribeCalled = false;
    final service = DictationService(
      settings,
      FakeAudio(file),
      FakeDesktop(settings.events),
      createLiveTransport: (_) => FakeLiveTransport([]),
      transcribe: (file, seconds, key, mode, target, model, language) async {
        fullTranscribeCalled = true;
        return 'Hello';
      },
    );
    service.onLivePreview = (_) {};
    await service.start();
    await expectLater(
      service.finish(),
      throwsA(
        isA<DictationException>().having((e) => e.code, 'code', 'audio_silent'),
      ),
    );
    expect(fullTranscribeCalled, isFalse);
    expect(settings.events, isEmpty);
    expect(await file.exists(), isFalse);
  });

  test('previews interim text but types only final segments without a follow-up request', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FakeSettings();
    final preview = <String>[];
    final transport = FakeLiveTransport(['world?']);
    final desktop = FakeDesktop(settings.events);
    final service = DictationService(
      settings,
      FakeAudio(file),
      desktop,
      createLiveTransport: (_) => transport,
      formatTranscript: (text, {targetLanguage}) async {
        fail('Live dictation must not send a text request.');
      },
      transcribe: (_, _, _, _, _, _, _) async {
        fail('Successful live dictation must not send batch audio.');
      },
    )..onLivePreview = preview.add;
    await service.start();
    transport.emitInterim('Helo');
    transport.emitInterim('Hello');
    await Future<void>.delayed(Duration.zero);
    expect(preview, [LiveTranscribeService.listening, 'Helo', 'Hello']);
    expect(settings.events, isEmpty);

    transport.emitFinal('Hello,');
    await Future<void>.delayed(Duration.zero);
    expect(preview.last, LiveTranscribeService.listening);
    expect(settings.events, ['type:Hello,']);
    expect(desktop.allowedHeldModifiers, isTrue);

    transport.emitInterim('world');
    await service.finish();
    expect(preview, [
      LiveTranscribeService.listening,
      'Helo',
      'Hello',
      LiveTranscribeService.listening,
    ]);
    expect(settings.events, [
      'type:Hello,',
      'type: world?',
      'copy:Hello, world?',
      'history:Hello, world?',
    ]);
    expect(
      settings.technicalDetails,
      contains(contains('typing #1 fake dispatch complete')),
    );
  });

  for (final translationFails in [false, true]) {
    test(
      'live translation forces preview and recovers from audio on failure $translationFails',
      () async {
        final dir = await Directory.systemTemp.createTemp('dictation_test');
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/audio.wav');
        await file.writeAsBytes(List.filled(9000, 1));
        final settings = FakeSettings()..transcriptionLanguage = 'bn-BD';
        final preview = <String>[];
        var audioRequests = 0;
        final service = DictationService(
          settings,
          FakeAudio(file),
          FakeDesktop(settings.events),
          createLiveTransport: (_) => FakeLiveTransport(['Bonjour']),
          formatTranscript: (text, {targetLanguage}) async {
            expect(text, 'Bonjour');
            expect(targetLanguage, 'English');
            if (translationFails) throw TimeoutException('late');
            return 'Hello.';
          },
          transcribe: (_, _, _, mode, target, _, language) async {
            audioRequests++;
            expect(mode, DictationLanguageMode.translate);
            expect(target, 'English');
            expect(language, 'auto');
            return 'Hello from audio.';
          },
        )..onLivePreview = preview.add;
        await service.start(translate: true);
        await service.finish();
        expect(preview, [
          LiveTranscribeService.listening,
          'Bonjour',
          'Translating…',
          if (translationFails) 'Transcribing full recording…',
        ]);
        expect(audioRequests, translationFails ? 1 : 0);
        final text = translationFails ? 'Hello from audio.' : 'Hello.';
        expect(settings.events, [
          'copy:$text',
          'history:$text',
          'paste:$text:42',
        ]);
      },
    );
  }

  test('does not insert live typing into a different window at stop', () async {
    final dir = await Directory.systemTemp.createTemp('dictation_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/audio.wav');
    await file.writeAsBytes(List.filled(9000, 1));
    final settings = FakeSettings();
    final desktop = FakeDesktop(settings.events);
    final service = DictationService(
      settings,
      FakeAudio(file),
      desktop,
      createLiveTransport: (_) => FakeLiveTransport(['hello']),
    )..onLivePreview = (_) {};
    await service.start();
    desktop.target = 43;
    await expectLater(
      service.finish(),
      throwsA(
        isA<DictationException>().having(
          (error) => error.message,
          'message',
          'Full transcript copied to clipboard.',
        ),
      ),
    );
    expect(settings.events, ['copy:hello', 'history:hello']);
  });

  test(
    'retains the full recovered transcript when live typing and clipboard fail',
    () async {
      final dir = await Directory.systemTemp.createTemp('dictation_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/audio.wav');
      await file.writeAsBytes(List.filled(9000, 1));
      final settings = FakeSettings()..transcriptionLanguage = 'en-US';
      final desktop = FakeDesktop(settings.events)
        ..copyFails = true
        ..typingFails = true;
      final service = DictationService(
        settings,
        FakeAudio(file),
        desktop,
        createLiveTransport: (_) => FakeLiveTransport(['Hello'], failed: true),
        transcribe: (_, _, _, _, _, _, language) async {
          expect(language, 'en-US');
          return 'Hello world.';
        },
      )..onLivePreview = (_) {};
      await service.start();
      settings.transcriptionLanguage = 'auto';
      await expectLater(
        service.finish(),
        throwsA(
          isA<DictationException>().having(
            (error) => error.message,
            'message',
            'Full transcript saved to history only.',
          ),
        ),
      );
      expect(settings.events, ['type:Hello', 'history:Hello world.']);
    },
  );
}
