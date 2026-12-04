import 'dart:io';

import 'package:flutter/foundation.dart';

import '../guardrails.dart';
import '../settings/settings_store.dart';
import 'audio_service.dart';
import 'pause_trimmer.dart';
import 'desktop_service.dart';
import 'gemini_service.dart';
import 'live_preview.dart';
import 'password_guard.dart';

typedef Transcribe = Future<String> Function(
  File file,
  int durationSeconds,
  String apiKey,
  DictationLanguageMode mode,
  String targetLanguage,
  String model,
);

class DictationService {
  DictationService(
    this.settings,
    this.audio,
    this.desktop, {
    Transcribe? transcribe,
    this.canPaste,
    this.playgroundActive,
    this.insertPlayground,
    this.passwordCheck,
  }) : _transcribe = transcribe; // ignore: prefer_initializing_formals
  final SettingsStore settings;
  final AudioService audio;
  final DesktopService desktop;
  final Transcribe? _transcribe;
  final bool Function()? canPaste;
  final bool Function()? playgroundActive;
  final bool Function(String)? insertPlayground;
  final Future<PasswordFieldStatus> Function()? passwordCheck;
  bool _translate = false;
  bool historySaveFailed = false;
  void Function(String)? onLivePreview;
  LivePreview? _livePreview;
  LivePreview? _finishingLive;
  GeminiDictationService? _gemini;
  int _generation = 0;

  void cancelProcessing() {
    _generation++;
    _livePreview?.stop();
    _finishingLive?.stop();
    _gemini?.cancel();
    _livePreview = null;
    _finishingLive = null;
    _gemini = null;
  }

  void _checkCancelled(int generation) {
    if (generation != _generation) {
      throw const DictationException('cancelled', 'Dictation cancelled.');
    }
  }

  final List<String> _audit = [];
  void _recordAudit(String event) {
    if (_audit.length < 500) _audit.add(event);
  }

  Future<void> start({bool translate = false}) async {
    final generation = ++_generation;
    _audit.clear();
    final startupClock = Stopwatch()..start();
    _recordAudit('Recording: setup started 0ms');
    await _checkPasswordField();
    _checkCancelled(generation);
    historySaveFailed = false;
    final key = await settings.apiKey();
    _checkCancelled(generation);
    if (key.isEmpty) {
      throw const DictationException(
        'key_missing',
        'Please set your Gemini API key in Settings.',
      );
    }
    _recordAudit(
      'Recording: setup checks complete ${startupClock.elapsedMilliseconds}ms',
    );
    _translate = translate;
    final preview = translate ? null : onLivePreview;
    if (preview == null) {
      await audio.start(deviceId: settings.deviceId());
      await _checkCapture(generation);
      _recordAudit(
        'Recording: microphone started ${startupClock.elapsedMilliseconds}ms',
      );
    } else {
      final service = GeminiDictationService(
        key,
        model: settings.model(),
        systemPrompt: settings.systemPrompt(),
        onAudit: (event) {
          if (generation == _generation) _recordAudit(event);
        },
      );
      _gemini = service;
      final playground = playgroundActive?.call() == true;
      final target = playground ? 0 : desktop.captureTarget();
      if (!playground && target == 0) {
        throw StateError('No active text window.');
      }
      late final LivePreview live;
      live = LivePreview(
        onStatus: preview,
        onAudit: (event) {
          if (generation == _generation) _recordAudit(event);
        },
        transcribe: (file, seconds, context, update) => service.transcribe(
          file,
          seconds,
          mode: DictationLanguageMode.auto,
          targetLanguage: settings.targetLanguage(),
          previousText: context,
          onChunk: update,
          live: true,
        ),
        deliver: (delta, accumulated) async {
          await _checkPasswordField();
          if (!live.active) return;
          if (canPaste != null && !canPaste!()) {
            throw StateError('Text field lost focus.');
          }
          if (playground) {
            if (playgroundActive?.call() != true ||
                insertPlayground?.call(delta) != true) {
              throw StateError('Playground lost focus.');
            }
          } else {
            if (desktop.captureTarget() != target) {
              throw StateError('Target window changed.');
            }
            await desktop.typeText(
              delta,
              target,
              active: () => live.active && generation == _generation,
            );
          }
          preview(accumulated);
        },
      );
      _livePreview = live;
      try {
        await audio.startLive(live.add, deviceId: settings.deviceId());
        await _checkCapture(generation);
        _recordAudit(
          'Recording: microphone started ${startupClock.elapsedMilliseconds}ms',
        );
      } catch (_) {
        live.stop();
        if (identical(_livePreview, live)) _livePreview = null;
        if (identical(_gemini, service)) _gemini = null;
        rethrow;
      }
    }
  }

  Future<void> _checkCapture(int generation) async {
    if (generation == _generation) return;
    final recording = await audio.stop();
    if (recording != null) await recording.file.delete();
    _checkCancelled(generation);
  }

  Future<void> finish({void Function(String)? onChunk}) async {
    final generation = _generation;
    final afterStopClock = Stopwatch()..start();
    void audit(String stage) {
      final message =
          'After stop: $stage ${afterStopClock.elapsedMilliseconds}ms';
      if (generation == _generation) _recordAudit(message);
      if (kDebugMode) debugPrint(message);
    }

    audit('begin');
    historySaveFailed = false;
    final live = _livePreview;
    _finishingLive = live;
    _livePreview = null;
    RecordedAudioResult? recording;
    int? historyId;
    try {
      recording = await audio.stop();
      audit('audio stopped');
      _checkCancelled(generation);
      await live?.finish();
      _checkCancelled(generation);
      audit('live queue complete');
    } catch (_) {
      live?.stop();
      if (generation == _generation) {
        _finishingLive = null;
        _gemini = null;
      }
      if (recording != null && await recording.file.exists()) {
        await recording.file.delete();
      }
      rethrow;
    }
    if (recording == null) {
      throw const DictationException(
        'audio_empty',
        'No audio captured. Wait for “Speak now”, then try again.',
      );
    }
    try {
      _checkCancelled(generation);
      await _checkPasswordField();
      _checkCancelled(generation);
      DictationGuardrails.validateAudio(recording.file, recording.durationMs);
      if (live != null && !live.failed && !live.hasSpeech) {
        audit('live silent');
        throw const DictationException(
          'audio_silent',
          'No speech detected. Speak louder or check your microphone.',
        );
      }
      final liveComplete =
          live != null && !live.failed && live.text.trim().isNotEmpty;
      audit(liveComplete ? 'live complete' : 'full recovery needed');
      if (!liveComplete) await shortenInternalPauses(recording.file);
      audit('audio preparation complete');
      var submittedAudio = recording.submittedAudio;
      if (submittedAudio != null) {
        try {
          submittedAudio = await normalizedWavDuration(recording.file);
        } catch (_) {
          submittedAudio = null;
        }
      }
      final mode = _translate
          ? DictationLanguageMode.translate
          : DictationLanguageMode.auto;
      final transcribe =
          _transcribe ??
          (file, duration, key, mode, target, model) {
            final service = GeminiDictationService(
              key,
              model: model,
              systemPrompt: settings.systemPrompt(),
              onAudit: (event) {
                if (generation == _generation) _recordAudit(event);
              },
            );
            _checkCancelled(generation);
            _gemini = service;
            return service.transcribe(
              file,
              duration,
              mode: mode,
              targetLanguage: target,
              onChunk: onChunk,
            );
          };
      Duration? geminiRequest;
      final String text;
      if (liveComplete) {
        text = live.text.trim();
      } else {
        final apiKey = await settings.apiKey();
        _checkCancelled(generation);
        final requestClock = Stopwatch()..start();
        audit('full request start');
        text = await transcribe(
          recording.file,
          recording.durationSec,
          apiKey,
          mode,
          settings.targetLanguage(),
          settings.model(),
        );
        geminiRequest = requestClock.elapsed;
        audit('full request complete');
      }
      _checkCancelled(generation);
      final afterStop = afterStopClock.elapsed;
      final restoreClipboard = settings.restoreClipboard();
      bool active() => generation == _generation;
      var clipboardSaved = false;
      Future<bool> saveClipboard() async {
        if (clipboardSaved) return true;
        _checkCancelled(generation);
        try {
          await desktop.copyTranscript(text);
          clipboardSaved = true;
        } catch (_) {
          clipboardSaved = false;
        }
        return clipboardSaved;
      }

      Future<DictationException>
      clipboardFallback() async => DictationException(
        'clipboard_fallback',
        await saveClipboard()
            ? 'Could not paste automatically. Your text is copied to clipboard!'
            : 'Transcript saved in history. Clipboard unavailable.',
      );

      if (!restoreClipboard) await saveClipboard();
      _checkCancelled(generation);
      try {
        historyId = await settings.addHistory(
          text,
          Duration(milliseconds: recording.durationMs),
          capturedAudio: recording.capturedAudio,
          submittedAudio: submittedAudio,
          afterStop: afterStop,
          geminiRequest: geminiRequest,
          technicalDetails: List.of(_audit),
          mode: _translate ? 'translate' : 'dictate',
        );
      } catch (_) {
        if (generation == _generation) historySaveFailed = true;
      }
      _checkCancelled(generation);
      audit('history attempted');
      if (historySaveFailed) {
        await saveClipboard();
        _checkCancelled(generation);
      }
      if (liveComplete) return;
      if (live?.deliveryAttempted == true) {
        final copied = await saveClipboard();
        _checkCancelled(generation);
        throw StateError(
          copied
              ? 'Live typing was interrupted. The complete transcript is on the clipboard.'
              : historySaveFailed
              ? 'Live typing was interrupted. The complete transcript could not be saved.'
              : 'Live typing was interrupted. The complete transcript is in history. Clipboard unavailable.',
        );
      }
      await _checkPasswordField();
      _checkCancelled(generation);
      if (canPaste != null && !canPaste!()) {
        throw await clipboardFallback();
      }
      if (playgroundActive?.call() == true) {
        if (insertPlayground?.call(text) != true) {
          throw await clipboardFallback();
        }
      } else {
        final target = desktop.captureTarget();
        if (target == 0) {
          throw await clipboardFallback();
        }
        if (settings.typeText() || (!restoreClipboard && !clipboardSaved)) {
          await desktop.typeText(text, target, active: active);
        } else {
          try {
            await desktop.paste(
              text,
              target,
              restoreClipboard: restoreClipboard && !historySaveFailed,
              active: active,
            );
          } on PasteNotDispatched {
            await desktop.typeText(text, target, active: active);
          }
        }
      }
    } catch (error) {
      audit('delivery or processing failed: ${error.runtimeType}');
      rethrow;
    } finally {
      if (generation == _generation) {
        _finishingLive = null;
        _gemini = null;
      }
      audit('processing finished');
      if (historyId != null && generation == _generation) {
        try {
          await settings.updateTechnicalDetails(historyId, List.of(_audit));
        } catch (_) {
          if (generation == _generation) historySaveFailed = true;
        }
      }
      if (await recording.file.exists()) await recording.file.delete();
      audit('complete');
    }
  }

  Future<void> _checkPasswordField() async {
    final status = await passwordCheck?.call().timeout(
      const Duration(seconds: 5),
      onTimeout: () => PasswordFieldStatus.unknown,
    );
    if (status == PasswordFieldStatus.password) {
      throw const DictationException(
        'password_field',
        'Voice input is unavailable in password fields.',
      );
    }
    if (status == PasswordFieldStatus.unknown) {
      throw const DictationException(
        'focus_check_unavailable',
        'Could not check the focused field. Try again.',
      );
    }
  }

  Future<void> cancel() async {
    cancelProcessing();
    final recording = await audio.stop();
    if (recording != null && await recording.file.exists()) {
      await recording.file.delete();
    }
  }

  Future<void> dispose() {
    _livePreview?.stop();
    return audio.dispose();
  }
}
