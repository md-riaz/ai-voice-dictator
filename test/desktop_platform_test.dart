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
  test('macOS boundary keeps shared runtime away from Win32', () async {
    final service = _service(const MacOsDesktopPlatform());

    expect(service.captureTarget(), 0);
    expect(service.isAppForeground(), isTrue);
    await expectLater(
      service.typeText('hello', 0),
      throwsA(isA<UnsupportedError>()),
    );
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

  test('macOS first slice disables unfinished integrations', () {
    const platform = MacOsDesktopPlatform();

    expect(platform.supportsNativeKeyChannel, isFalse);
    expect(platform.supportsWindowsInput, isFalse);
    expect(platform.supportsSingleInstance, isFalse);
    expect(platform.supportsAutoStart, isFalse);
  });
}
