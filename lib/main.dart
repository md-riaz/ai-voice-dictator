import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:velora/velora.dart';
import 'package:velora_ui/velora_ui.dart' as ui;

import 'app_module.dart';
import 'services/diagnostic_log.dart';
import 'settings/settings_view.dart';
import 'ui/floating_hud.dart';
import 'ui/store_update_alert.dart';

const _voiceTheme = ui.VeloraThemePreset(
  name: 'AI Voice Dictator',
  seed: Color(0xFF4F46E5),
);

ThemeData buildVoiceTheme(Brightness brightness) {
  final theme = ui.buildVeloraTheme(
    preset: _voiceTheme,
    brightness: brightness,
  );
  final dark = brightness == Brightness.dark;
  final colors = theme.colorScheme.copyWith(
    primary: dark ? const Color(0xFFC4B5FD) : const Color(0xFF4F46E5),
    onPrimary: dark ? const Color(0xFF312E81) : Colors.white,
    primaryContainer: dark ? const Color(0xFF3730A3) : const Color(0xFFEEF2FF),
    onPrimaryContainer: dark
        ? const Color(0xFFEEF2FF)
        : const Color(0xFF3730A3),
    onSurface: dark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
    onSurfaceVariant: dark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B),
    outlineVariant: dark ? const Color(0xFF475569) : const Color(0xFFE2E8F0),
    secondary: dark ? const Color(0xFFC7D2FE) : const Color(0xFF3730A3),
    onSecondary: dark ? const Color(0xFF1E1B4B) : Colors.white,
    tertiary: dark ? const Color(0xFFB9D7C1) : const Color(0xFF356A4B),
    onTertiary: dark ? const Color(0xFF003820) : Colors.white,
    error: dark ? const Color(0xFFFFB4AB) : const Color(0xFFBA1A1A),
    onError: dark ? const Color(0xFF690005) : Colors.white,
    surface: dark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
    surfaceContainerLowest: dark
        ? const Color(0xFF0B1120)
        : const Color(0xFFFFFFFF),
    surfaceContainerLow: dark
        ? const Color(0xFF1E293B)
        : const Color(0xFFF1F5F9),
    surfaceContainer: dark ? const Color(0xFF273449) : const Color(0xFFEEF2FF),
    surfaceContainerHigh: dark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0),
    surfaceContainerHighest: dark
        ? const Color(0xFF475569)
        : const Color(0xFFCBD5E1),
  );
  final tokens = theme.extension<ui.VeloraTokens>()!.copyWith(
    radiusMd: 6,
    radiusLg: 12,
    success: dark ? const Color(0xFF91E0AD) : const Color(0xFF10B981),
    onSuccess: dark ? const Color(0xFF00391E) : const Color(0xFF052E16),
    warning: dark ? const Color(0xFFFFC56B) : const Color(0xFF805000),
    onWarning: dark ? const Color(0xFF452B00) : Colors.white,
    info: dark ? const Color(0xFFC7D2FE) : const Color(0xFF3730A3),
    onInfo: dark ? const Color(0xFF00315F) : Colors.white,
  );
  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: color, width: width),
      );
  return theme.copyWith(
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    extensions: [tokens],
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(
      fillColor: colors.surfaceContainerLowest,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: inputBorder(colors.outlineVariant),
      focusedBorder: inputBorder(colors.primary, 2),
      errorBorder: inputBorder(colors.error),
      focusedErrorBorder: inputBorder(colors.error, 2),
    ),
  );
}

const _sentryDsn = String.fromEnvironment('SENTRY_DSN');

Future<void> main(List<String> args) async {
  if (_sentryDsn.isEmpty) {
    await _runApplication(args);
    return;
  }
  await SentryFlutter.init(
    (options) => options
      ..dsn = _sentryDsn
      ..tracesSampleRate = 0.01
      ..enableAutoSessionTracking = false
      ..sendDefaultPii = false
      ..attachScreenshot = false
      ..attachViewHierarchy = false,
    appRunner: () => _runApplication(args),
  );
}

Future<void> _runApplication(List<String> args) async {
  await runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      final sentryFlutterError = FlutterError.onError;
      FlutterError.onError = (details) {
        writeDiagnosticLog(
          'Flutter framework error',
          error: details.exception,
          stack: details.stack,
        );
        if (sentryFlutterError != null) {
          sentryFlutterError(details);
        } else {
          FlutterError.presentError(details);
        }
      };
      final sentryPlatformError = PlatformDispatcher.instance.onError;
      PlatformDispatcher.instance.onError = (error, stack) {
        writeDiagnosticLog(
          'Unhandled platform error',
          error: error,
          stack: stack,
        );
        return sentryPlatformError?.call(error, stack) ?? false;
      };
      await _startApp(args);
    },
    (error, stack) {
      writeDiagnosticLog('Unhandled startup error', error: error, stack: stack);
      if (_sentryDsn.isNotEmpty) {
        unawaited(Sentry.captureException(error, stackTrace: stack));
      }
    },
  );
}

Future<void> _startApp(List<String> args) async {
  writeDiagnosticLog('Application startup: ${Platform.operatingSystem}');
  final storeUpdate = checkStoreUpdate();
  writeDiagnosticLog('Velora boot started');
  await Velora.boot(
    config: const VeloraConfig(
      appName: 'AI Voice Dictator',
      apiBaseUrl: 'https://generativelanguage.googleapis.com',
    ),
  );
  writeDiagnosticLog('Velora boot completed');
  final module = await AppModule.create(launchArguments: args);
  writeDiagnosticLog('App module created');
  runApp(DictatorApp(module: module, storeUpdate: storeUpdate));
  writeDiagnosticLog('Flutter app mounted');
  if (kDebugMode ||
      !args.contains('--autostart') ||
      module.startupError != null ||
      !module.desktop.trayAvailable ||
      (await module.settings.apiKey()).isEmpty) {
    await module.controller.showSettings();
  }
  writeDiagnosticLog('Settings visibility resolved');
  await module.desktop.requestMicrophonePermission();
  writeDiagnosticLog('Microphone permission request completed');
}

class DictatorApp extends StatelessWidget {
  const DictatorApp({
    super.key,
    required this.module,
    required this.storeUpdate,
  });
  final AppModule module;
  final Future<Uri?> storeUpdate;

  @override
  Widget build(BuildContext context) {
    final controller = module.controller;
    return MaterialApp(
      title: 'AI Voice Dictator',
      debugShowCheckedModeBanner: false,
      theme: buildVoiceTheme(Brightness.light),
      darkTheme: buildVoiceTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: Obx(
        () => controller.settingsVisible.value
            ? SettingsView(
                controller: module.settingsController(),
                dictation: controller,
                storeUpdate: storeUpdate,
              )
            : FloatingHudOverlay(
                state: controller.hud.value,
                message: controller.message.value,
                durationSeconds: controller.seconds.value,
              ),
      ),
    );
  }
}
