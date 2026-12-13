import 'package:ai_voice_dictator/services/desktop_platform.dart';
import 'package:ai_voice_dictator/services/desktop_service.dart';
import 'package:flutter_test/flutter_test.dart';

DesktopService _service(DesktopPlatformBoundary platform) => DesktopService(
  onHotkey: () {},
  onTranslate: () {},
  onSettings: () {},
  onSettingsClosed: () {},
  onPause: () => false,
  onSuspend: () {},
  onResume: () {},
  onExit: () {},
  platform: platform,
);

void main() {
  test('application telemetry keeps only the executable name', () {
    expect(
      safeApplicationName(r'C:\Users\person\Apps\WhatsApp.exe'),
      'WhatsApp.exe',
    );
    expect(safeApplicationName('/Applications/WhatsApp.app'), 'WhatsApp.app');
  });

  test('close-to-tray is enabled only when a tray is configured', () {
    for (final platform in [
      const WindowsDesktopPlatform(),
      const MacOsDesktopPlatform(),
      const UnsupportedDesktopPlatform(),
    ]) {
      final config = desktopConfigForPlatform(platform, const []);
      expect(config.closeToTray, platform.supportsWindowsInput);
      expect(config.tray != null, config.closeToTray);
    }
  });

  test('macOS boundary keeps shared runtime away from Win32', () {
    final service = _service(const MacOsDesktopPlatform());

    expect(service.captureTarget(), 0);
    expect(service.isAppForeground(), isFalse);
  });

  test('platform clipboard line endings stay native', () {
    expect(
      const WindowsDesktopPlatform().normalizeClipboardText('a\nb'),
      'a\r\nb',
    );
    expect(
      const MacOsDesktopPlatform().normalizeClipboardText('a\r\nb'),
      'a\nb',
    );
  });

  test('macOS boundary enables native shortcuts and text delivery', () {
    const platform = MacOsDesktopPlatform();

    expect(platform.supportsNativeKeyChannel, isTrue);
    expect(platform.supportsMacOsInput, isTrue);
    expect(platform.supportsWindowsInput, isFalse);
    expect(platform.supportsSingleInstance, isFalse);
    expect(platform.supportsAutoStart, isFalse);
  });

  test('unsupported boundary does not inherit macOS integrations', () {
    const platform = UnsupportedDesktopPlatform();

    expect(platform.supportsNativeKeyChannel, isFalse);
    expect(platform.supportsMacOsInput, isFalse);
  });
}
