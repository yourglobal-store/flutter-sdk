import 'dart:io' show Platform;

/// The operating system dart:io reports, when it is one the backend knows.
String? currentPlatformName() {
  if (Platform.isIOS) return 'ios';
  if (Platform.isAndroid) return 'android';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  return null;
}
