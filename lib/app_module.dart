import 'dart:async';
import 'dart:io';

import 'package:window_manager/legacy.dart';

import 'dictation_controller.dart';
import 'services/audio_service.dart';
import 'services/desktop_service.dart';
import 'services/dictation_service.dart';
import 'services/diagnostic_log.dart';
import 'services/operational_monitor.dart';
import 'services/password_guard.dart';
import 'settings/settings_controller.dart';
import 'settings/settings_service.dart';
import 'settings/settings_store.dart';

// ignore_for_file: deprecated_member_use
class AppModule {
  AppModule._(this.settings, this.desktop, this.controller);
  final SettingsStore settings;
  final DesktopService desktop;
  final DictationController controller;
  String? startupError;
  SettingsController? _activeSettings;

  static Future<AppModule> create({
    List<String> launchArguments = const [],
  }) async {
    final settings = SettingsStore();
    writeDiagnosticLog('Settings initialization started');
    await settings.initialize();
    writeDiagnosticLog('Settings initialization completed');
    late final DictationController controller;
    late final AppModule module;
    var exiting = false;
    final desktop = DesktopService(
      onHotkey: () => unawaited(controller.toggle()),
      onTranslate: () => unawaited(controller.toggle(translate: true)),
      onKeyEvent: (event) => controller.dispatchShortcut(event),
      onCancel: () => controller.dispatchShortcut('cancel'),
      onSettings: () => unawaited(controller.showSettings()),
      onSettingsClosed: () => unawaited(module.closeSettings()),
      onPause: () => controller.paused = !controller.paused,
      onSuspend: () => unawaited(controller.handleSuspend()),
      onResume: () => controller.handleResume(),
      onExit: () async {
        if (exiting) return;
        exiting = true;
        try {
          try {
            await module.closeSettings();
          } finally {
            await controller.close();
          }
        } finally {
          await windowManager.destroy();
        }
      },
    );
    final passwordGuard = PasswordGuard();
    controller = DictationController(
      DictationService(
        settings,
        AudioService(),
        desktop,
        passwordCheck: Platform.isMacOS
            ? checkMacOsPasswordField
            : Platform.isWindows
            ? passwordGuard.check
            : () async => PasswordFieldStatus.unknown,
        canPaste: () => controller.canPaste,
        playgroundActive: () => controller.playgroundActive,
        insertPlayground: (text) =>
            controller.insertPlayground?.call(text) ?? false,
      ),
      settings,
      desktop,
    );
    controller.cancelAvailable.addListener(
      () => desktop.setCancelAvailable(controller.cancelAvailable.value),
    );
    module = AppModule._(settings, desktop, controller);
    writeDiagnosticLog('Desktop initialization started');
    await desktop.initialize(launchArguments: launchArguments);
    writeDiagnosticLog(
      'Desktop initialization completed: tray=${desktop.trayAvailable}, hotkeys=${desktop.hotkeysAvailable}',
    );
    final errors = <String>[];
    if (desktop.autoStartAvailable) {
      try {
        await settings.enableAutoStartByDefault(
          desktop.setAutoStart,
          isEnabled: desktop.isAutoStartEnabled,
        );
      } catch (error, stackTrace) {
        reportOperationalIssue(
          'autostart_setup_failed',
          error: error,
          stackTrace: stackTrace,
        );
        errors.add('Could not enable launch at sign-in. Check Setup.');
      }
    }
    if (desktop.hotkeysAvailable) {
      try {
        await desktop.registerShortcuts(
          settings.shortcut(),
          settings.translationShortcut(),
          settings.handsFreeKey(),
        );
      } catch (error, stackTrace) {
        reportOperationalIssue(
          'shortcut_registration_failed',
          error: error,
          stackTrace: stackTrace,
        );
        desktop.hotkeysAvailable = false;
      }
    }
    if (!desktop.hotkeysAvailable) {
      reportOperationalIssue('shortcut_unavailable');
      errors.add(desktop.hotkeyUnavailableMessage);
    }
    if (desktop.singleInstanceExpected && !desktop.singleInstanceAvailable) {
      reportOperationalIssue('single_instance_unavailable');
      errors.add(
        'Single-instance protection is unavailable. Avoid opening another copy.',
      );
    }
    if (errors.isNotEmpty) module.startupError = errors.join('\n');
    return module;
  }

  SettingsController settingsController() =>
      _activeSettings ??= SettingsController(
        store: settings,
        service: SettingsService(),
        onShortcutChanged: desktop.registerShortcuts,
        getAutoStart: desktop.autoStartAvailable
            ? desktop.isAutoStartEnabled
            : null,
        onAutoStartChanged: desktop.autoStartAvailable
            ? desktop.setAutoStart
            : null,
        initialError: startupError,
      );

  Future<void> closeSettings() async {
    try {
      await _activeSettings?.closeResources();
    } finally {
      _activeSettings = null;
      controller.playgroundFocused = false;
      controller.settingsVisible.value = false;
    }
  }
}
