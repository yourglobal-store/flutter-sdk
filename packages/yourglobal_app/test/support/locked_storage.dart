import 'package:yourglobal_app/yourglobal_app.dart';

/// Storage that cannot be read for a while. A push can start an app on an iPhone that is still
/// locked, and the keychain refuses every read then.
class LockedStorage implements AppStorage {
  LockedStorage(this._phone);

  final AppStorage _phone;
  bool locked = true;

  @override
  Future<String?> read(String key) => locked ? throw const Locked() : _phone.read(key);

  @override
  Future<void> write(String key, String? value) =>
      locked ? throw const Locked() : _phone.write(key, value);
}

class Locked implements Exception {
  const Locked();
}
