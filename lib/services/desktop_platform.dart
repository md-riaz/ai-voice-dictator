import 'dart:io';

abstract interface class DesktopPlatformBoundary {
  bool get supportsNativeKeyChannel;
  bool get supportsWindowsInput;
  bool get supportsMacOsInput;
  bool get supportsSingleInstance;
  bool get supportsAutoStart;
  bool get assumesAppForeground;
  String get hotkeyUnavailableMessage;
  String normalizeClipboardText(String text);
}

DesktopPlatformBoundary currentDesktopPlatform() =>
    desktopPlatformFor(Platform.operatingSystem);

DesktopPlatformBoundary desktopPlatformFor(String operatingSystem) =>
    switch (operatingSystem) {
      'windows' => const WindowsDesktopPlatform(),
      'macos' => const MacOsDesktopPlatform(),
      _ => const UnsupportedDesktopPlatform(),
    };

class WindowsDesktopPlatform implements DesktopPlatformBoundary {
  const WindowsDesktopPlatform();

  @override
  bool get assumesAppForeground => false;
  @override
  String get hotkeyUnavailableMessage =>
      'Global shortcuts could not be started. Restart the app.';
  @override
  bool get supportsAutoStart => true;
  @override
  bool get supportsNativeKeyChannel => true;
  @override
  bool get supportsSingleInstance => true;
  @override
  bool get supportsWindowsInput => true;
  @override
  bool get supportsMacOsInput => false;

  @override
  String normalizeClipboardText(String text) => text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\n', '\r\n');
}

class MacOsDesktopPlatform implements DesktopPlatformBoundary {
  const MacOsDesktopPlatform();

  @override
  bool get assumesAppForeground => false;
  @override
  String get hotkeyUnavailableMessage =>
      'Global shortcuts need Accessibility permission. Enable it in System Settings, then restart the app.';
  @override
  bool get supportsAutoStart => false;
  @override
  bool get supportsNativeKeyChannel => true;
  @override
  bool get supportsSingleInstance => false;
  @override
  bool get supportsWindowsInput => false;
  @override
  bool get supportsMacOsInput => true;

  @override
  String normalizeClipboardText(String text) =>
      text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}

class UnsupportedDesktopPlatform extends MacOsDesktopPlatform {
  const UnsupportedDesktopPlatform();

  @override
  bool get assumesAppForeground => false;
  @override
  bool get supportsMacOsInput => false;
  @override
  bool get supportsNativeKeyChannel => false;
  @override
  String get hotkeyUnavailableMessage =>
      'Global shortcuts are not supported on this platform.';
}
