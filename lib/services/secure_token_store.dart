import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Almacén seguro de tokens (Keystore/Keychain). Si el canal nativo no está
/// disponible (tests, plataformas sin plugin) usa un respaldo en memoria.
class SecureTokenStore {
  static final SecureTokenStore instance = SecureTokenStore._init();
  SecureTokenStore._init();

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  final Map<String, String> _memory = {};

  static String normalizeRut(String rut) =>
      rut.replaceAll('.', '').replaceAll('-', '').trim().toUpperCase();

  String _key(String rut, String kind) => '${kind}_${normalizeRut(rut)}';

  Future<void> _write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      _memory.remove(key);
      try {
        await _storage.delete(key: key);
      } on MissingPluginException {
        // respaldo en memoria
      } on PlatformException {
        // respaldo en memoria
      }
      return;
    }
    _memory[key] = value;
    try {
      await _storage.write(key: key, value: value);
    } on MissingPluginException {
      // respaldo en memoria
    } on PlatformException {
      // respaldo en memoria
    }
  }

  Future<String?> _read(String key) async {
    try {
      final v = await _storage.read(key: key);
      if (v != null) return v;
    } on MissingPluginException {
      // respaldo en memoria
    } on PlatformException {
      // respaldo en memoria
    }
    return _memory[key];
  }

  Future<void> saveTokens(String rut, {String? accessToken, String? refreshToken}) async {
    await _write(_key(rut, 'access_token'), accessToken);
    await _write(_key(rut, 'refresh_token'), refreshToken);
  }

  Future<String?> readAccessToken(String rut) => _read(_key(rut, 'access_token'));

  Future<String?> readRefreshToken(String rut) => _read(_key(rut, 'refresh_token'));

  Future<void> clearTokens(String rut) async {
    await _write(_key(rut, 'access_token'), null);
    await _write(_key(rut, 'refresh_token'), null);
  }
}
