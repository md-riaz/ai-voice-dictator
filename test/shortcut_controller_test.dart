import 'dart:async';

import 'package:ai_voice_dictator/dictation_controller.dart';
import 'package:ai_voice_dictator/services/desktop_service.dart';
import 'package:ai_voice_dictator/services/dictation_service.dart';
import 'package:ai_voice_dictator/services/live_transcribe_service.dart';
import 'package:ai_voice_dictator/settings/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_voice_dictator/ui/floating_hud.dart';

class SlowDictation extends FakeDictation {
  final ready = Completer<void>();
  @override
  Future<void> start({bool translate = false}) => ready.future;
}

class SlowFinish extends FakeDictation {
  final done = Completer<void>();

  @override
  Future<void> finish({void Function(String)? onChunk}) => done.future;

  @override
  void cancelProcessing() => events.add('cancelProcessing');
}

class FakeDictation implements DictationService {
  @override
  void Function(String)? onLivePreview;
  final events = <String>[];
  @override
  bool get historySaveFailed => false;
  @override
  Future<void> start({bool translate = false}) async =>
      events.add(translate ? 'translate' : 'start');
  @override
  Future<void> finish({void Function(String)? onChunk}) async =>
      events.add('finish');
  @override
  Future<void> cancel() async => events.add('cancel');
  @override
  void cancelProcessing() => events.add('cancelProcessing');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeDesktop implements DesktopService {
  int hidden = 0;
  bool foreground = true;
  Future<void>? hudUpdate;
  @override
  bool isAppForeground() => foreground;
  @override
  Future<void> updateHud(String state, String message, int seconds) async {
    await hudUpdate;
  }

  @override
  Future<void> showHud() async {}
  @override
  Future<void> hideHud() async {
    hidden++;
  }

  @override
  Future<void> setRecording(bool active) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeSettings implements SettingsStore {
  @override
  bool streamPreview() => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class LiveSettings extends FakeSettings {
  @override
  bool streamPreview() => true;
}

void main() {
  testWidgets('Escape reaches cancellation while a native stop is pending', (
    tester,
  ) async {
    final service = SlowFinish();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    final desktop = DesktopService(
      onHotkey: () {},
      onTranslate: () {},
      onSettings: () {},
      onSettingsClosed: () {},
      onPause: () => false,
      onSuspend: () {},
      onResume: () {},
      onExit: () {},
      onKeyEvent: controller.dispatchShortcut,
    );
    desktop.onKeyEvent!('holdStart');
    await tester.pump();
    desktop.onKeyEvent!('holdStop');
    await tester.pump();
    expect(controller.processing, isTrue);
    desktop.onKeyEvent!('cancel');
    await tester.pump();
    expect(service.events, ['start', 'cancelProcessing']);
    service.done.complete();
    await tester.pump();
    expect(controller.processing, isFalse);
  });

  testWidgets('a stalled start times out and returns the controller to idle', (
    tester,
  ) async {
    final service = SlowDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    final started = controller.toggle();
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    await started;
    expect(controller.hud.value, HudState.error);
    expect(controller.recording.value, isFalse);
    expect(service.events, ['cancelProcessing']);
    await controller.cancel();
  });

  testWidgets('a stalled finish times out and accepts a new recording', (
    tester,
  ) async {
    final service = SlowFinish();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    await controller.toggle();
    final finished = controller.toggle();
    await tester.pump();
    await tester.pump(const Duration(seconds: 45));
    expect(controller.processing, isTrue);
    await tester.pump(const Duration(seconds: 150));
    await finished;
    expect(controller.hud.value, HudState.error);
    expect(controller.processing, isFalse);
    expect(service.events, ['start', 'cancelProcessing']);
    await controller.toggle();
    expect(controller.recording.value, isTrue);
    await controller.cancel();
  });
  test(
    'translation enables live preview when live transcription is enabled',
    () async {
      final service = FakeDictation();
      final controller = DictationController(
        service,
        LiveSettings(),
        FakeDesktop(),
      );
      await controller.handleShortcut('translationStart');
      expect(service.onLivePreview, isNotNull);
      expect(controller.message.value, 'Connecting…');
      await controller.cancel();
      await controller.handleShortcut('holdStart');
      expect(service.onLivePreview, isNotNull);
      await controller.cancel();
    },
  );
  testWidgets('live failure keeps the HUD in the current recording phase', (
    tester,
  ) async {
    final service = SlowFinish();
    final controller = DictationController(
      service,
      LiveSettings(),
      FakeDesktop(),
    );
    await controller.toggle();
    service.onLivePreview!(LiveTranscribeService.unavailable);
    expect(controller.hud.value, HudState.listening);
    expect(controller.message.value, 'Recording… live unavailable');

    final finishing = controller.toggle();
    await tester.pump();
    service.onLivePreview!(LiveTranscribeService.unavailable);
    expect(controller.message.value, 'Finishing transcription…');
    service.onLivePreview!('Transcribing full recording…');
    expect(controller.hud.value, HudState.writing);
    expect(controller.message.value, 'Transcribing full recording…');

    service.done.complete();
    await finishing;
    expect(controller.hud.value, HudState.success);
    expect(controller.message.value, isEmpty);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a new recording can start while the success overlay is shown', (
    tester,
  ) async {
    final service = FakeDictation();
    final desktop = FakeDesktop();
    final controller = DictationController(service, FakeSettings(), desktop);
    await controller.handleShortcut('holdStart');
    await controller.handleShortcut('holdStop');
    await controller.handleShortcut('holdStart');
    expect(service.events, ['start', 'finish', 'start']);
    await tester.pump(const Duration(seconds: 2));
    expect(desktop.hidden, 0);
    await controller.cancel();
  });
  test('shows preparing until the microphone is ready', () async {
    final service = SlowDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    final pending = controller.toggle();
    await Future<void>.delayed(Duration.zero);
    expect(controller.hud.value, HudState.preparing);
    expect(controller.recording.value, false);
    service.ready.complete();
    await pending;
    expect(controller.hud.value, HudState.listening);
    await controller.cancel();
  });
  test('microphone startup does not wait for the preparing overlay', () async {
    final service = FakeDictation();
    final overlay = Completer<void>();
    final desktop = FakeDesktop()..hudUpdate = overlay.future;
    final controller = DictationController(service, FakeSettings(), desktop);
    final pending = controller.toggle();
    await Future<void>.delayed(Duration.zero);
    expect(service.events, ['start']);
    overlay.complete();
    await pending;
    await controller.cancel();
  });
  test('suspend cancels recording and blocks starts until resume', () async {
    final service = FakeDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    await controller.handleShortcut('holdStart');
    await controller.handleSuspend();
    await controller.handleShortcut('holdStart');
    expect(service.events, ['start', 'cancel']);
    expect(controller.recording.value, false);
    controller.handleResume();
    await controller.handleShortcut('holdStart');
    expect(service.events, ['start', 'cancel', 'start']);
    await controller.cancel();
  });
  test('suspend during microphone startup cancels when ready', () async {
    final service = SlowDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    final start = controller.handleShortcut('holdStart');
    await Future<void>.delayed(Duration.zero);
    final suspend = controller.handleSuspend();
    service.ready.complete();
    await start;
    await suspend;
    expect(service.events, ['cancel']);
    expect(controller.recording.value, false);
  });
  test('release during microphone startup finishes once ready', () async {
    final service = SlowDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    final start = controller.handleShortcut('holdStart');
    await Future<void>.delayed(Duration.zero);
    final stop = controller.handleShortcut('holdStop');
    service.ready.complete();
    await Future.wait([start, stop]);
    expect(service.events, ['finish']);
    expect(controller.recording.value, false);
  });
  test('hands-free promotion during startup survives hold release', () async {
    final service = SlowDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    final start = controller.handleShortcut('holdStart');
    await Future<void>.delayed(Duration.zero);
    await controller.handleShortcut('handsFree');
    await controller.handleShortcut('holdStop');
    service.ready.complete();
    await start;
    expect(controller.recording.value, true);
    await controller.handleShortcut('handsFree');
    expect(service.events, ['finish']);
  });
  test(
    'cancel during microphone startup discards recording once ready',
    () async {
      final service = SlowDictation();
      final controller = DictationController(
        service,
        FakeSettings(),
        FakeDesktop(),
      );
      final start = controller.handleShortcut('holdStart');
      await Future<void>.delayed(Duration.zero);
      final cancel = controller.handleShortcut('cancel');
      service.ready.complete();
      await Future.wait([start, cancel]);
      expect(service.events, ['cancel']);
      expect(controller.recording.value, false);
    },
  );
  test(
    'resume waits for suspended startup cleanup before another start',
    () async {
      final service = SlowDictation();
      final controller = DictationController(
        service,
        FakeSettings(),
        FakeDesktop(),
      );
      final firstStart = controller.handleShortcut('holdStart');
      await Future<void>.delayed(Duration.zero);
      final suspend = controller.handleSuspend();
      controller.handleResume();
      await controller.handleShortcut('holdStart');
      service.ready.complete();
      await firstStart;
      await suspend;
      expect(service.events, ['cancel']);
      await controller.handleShortcut('holdStart');
      expect(controller.recording.value, true);
      expect(service.events, ['cancel']);
      await controller.cancel();
    },
  );
  test('settings allows shortcuts only while playground has focus', () async {
    final service = FakeDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    controller.settingsVisible.value = true;
    await controller.handleShortcut('holdStart');
    expect(service.events, isEmpty);
    controller.playgroundFocused = true;
    await controller.handleShortcut('holdStart');
    await controller.handleShortcut('cancel');
    expect(service.events, ['start', 'cancel']);
  });
  test('shortcuts work in another app while settings stays visible', () async {
    final service = FakeDictation();
    final desktop = FakeDesktop()..foreground = false;
    final controller = DictationController(service, FakeSettings(), desktop);
    controller.settingsVisible.value = true;
    controller.playgroundFocused = true;
    expect(controller.playgroundActive, false);
    expect(controller.canPaste, true);
    await controller.handleShortcut('holdStart');
    await controller.handleShortcut('cancel');
    expect(service.events, ['start', 'cancel']);
    desktop.foreground = true;
    expect(controller.playgroundActive, true);
    controller.playgroundFocused = false;
    expect(controller.canPaste, false);
  });
  test('hold starts and release finishes', () async {
    final service = FakeDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    await controller.handleShortcut('holdStart');
    await controller.handleShortcut('holdStop');
    expect(service.events, ['start', 'finish']);
  });
  test('translation and escape cancel without sending', () async {
    final service = FakeDictation();
    final controller = DictationController(
      service,
      FakeSettings(),
      FakeDesktop(),
    );
    await controller.handleShortcut('translationStart');
    await controller.handleShortcut('cancel');
    await controller.handleShortcut('holdStop');
    expect(service.events, ['translate', 'cancel']);
  });
  test(
    'hands-free promotion ignores release and stops on next shortcut',
    () async {
      final service = FakeDictation();
      final controller = DictationController(
        service,
        FakeSettings(),
        FakeDesktop(),
      );
      await controller.handleShortcut('holdStart');
      await controller.handleShortcut('handsFree');
      await controller.handleShortcut('holdStop');
      expect(service.events, ['start']);
      await controller.handleShortcut('handsFree');
      expect(service.events, ['start', 'finish']);
    },
  );
}
