import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'native.dart';

/// API keys and tokens. Android keeps them where it always has (Android
/// Keystore-encrypted, through NativeBridge), so nothing is migrated and there
/// is one store; iOS (and any other platform) uses the Keychain through
/// flutter_secure_storage. Never written to settings.json or backups.
class SecretStore {
  static const _other = FlutterSecureStorage(
    // Readable once the phone has been unlocked after boot, so generation
    // running with the screen off can still read its key.
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static bool get _android => Platform.isAndroid;

  static Future<String?> read(String key) async {
    if (_android) return Native.secureGet(key);
    return _other.read(key: key);
  }

  static Future<void> write(String key, String? value) async {
    if (_android) return Native.secureSet(key, value);
    if (value == null || value.isEmpty) {
      await _other.delete(key: key);
    } else {
      await _other.write(key: key, value: value);
    }
  }
}
