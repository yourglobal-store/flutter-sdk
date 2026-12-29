/// Where the package keeps the install token, the visitor reference and the session between runs.
///
/// The app supplies it (shared preferences, secure storage, a file), so the package depends on no
/// plugin. Values are short strings.
abstract class AppStorage {
  Future<String?> read(String key);

  /// Writes [value], or removes the key when it is null.
  Future<void> write(String key, String? value);
}

/// Storage that forgets everything when the app stops. For tests, and for an app that wants no
/// state.
class MemoryStorage implements AppStorage {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }
}
