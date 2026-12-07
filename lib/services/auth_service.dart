import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import '../core/constants/api_constants.dart';
import '../core/database/database_helper.dart';
import '../models/user_model.dart';
import 'secure_token_store.dart';

class RemoteAuthRejectedException implements Exception {
  final String message;
  RemoteAuthRejectedException(this.message);
  @override
  String toString() => message;
}

class AuthService {
  static final AuthService instance = AuthService._init();
  AuthService._init();

  static const String _pbkdf2Prefix = 'pbkdf2_sha256';
  static const int _pbkdf2Iterations = 10000;
  static const int _pbkdf2KeyLength = 32;
  static const int _saltLength = 16;
  static const int _maxOfflineAttempts = 5;
  static const Duration _offlineLockDuration = Duration(minutes: 5);

  static final Map<String, int> _offlineFailures = {};
  static final Map<String, DateTime> _offlineLocks = {};

  UserModel? _currentUser;
  UserModel? get currentUser => _currentUser;

  bool get hasRemoteSession =>
      _currentUser?.token != null && _currentUser!.token!.isNotEmpty;

  Map<String, String> get authHeaders {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (_currentUser?.token != null && _currentUser!.token!.isNotEmpty) {
      headers['Authorization'] = 'Bearer ${_currentUser!.token}';
    }
    return headers;
  }

  /// RUT sin puntos ni guiones, en mayúsculas.
  String normalizeRut(String rut) =>
      rut.replaceAll('.', '').replaceAll('-', '').trim().toUpperCase();

  static String _toHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static List<int> _fromHex(String hex) {
    final out = <int>[];
    for (var i = 0; i + 1 < hex.length; i += 2) {
      out.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    return out;
  }

  Uint8List _pbkdf2(List<int> password, List<int> salt, int iterations, int length) {
    final hmac = Hmac(sha256, password);
    final blocks = (length / 32).ceil();
    final result = BytesBuilder();
    for (var block = 1; block <= blocks; block++) {
      final blockIdx = [
        (block >> 24) & 0xff,
        (block >> 16) & 0xff,
        (block >> 8) & 0xff,
        block & 0xff,
      ];
      var u = hmac.convert([...salt, ...blockIdx]).bytes;
      final t = List<int>.from(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      result.add(t);
    }
    return Uint8List.fromList(result.toBytes().sublist(0, length));
  }

  List<int> _material(String cleanRut, String pin) =>
      utf8.encode('${normalizeRut(cleanRut)}:$pin');

  /// Genera 'pbkdf2_sha256$10000$<saltHex>$<hashHex>' con salt aleatorio.
  String hashLocalPin(String cleanRut, String pin) {
    final rnd = Random.secure();
    final salt = List<int>.generate(_saltLength, (_) => rnd.nextInt(256));
    final dk = _pbkdf2(_material(cleanRut, pin), salt, _pbkdf2Iterations, _pbkdf2KeyLength);
    return '$_pbkdf2Prefix\$$_pbkdf2Iterations\$${_toHex(salt)}\$${_toHex(dk)}';
  }

  /// Verifica el PIN contra un hash almacenado (comparación en tiempo constante).
  bool verifyLocalPin(String cleanRut, String pin, String? storedHash) {
    if (storedHash == null) return false;
    final parts = storedHash.split('\$');
    if (parts.length != 4 || parts[0] != _pbkdf2Prefix) return false;
    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations <= 0) return false;
    try {
      final salt = _fromHex(parts[2]);
      final expected = _fromHex(parts[3]);
      if (expected.isEmpty) return false;
      final dk = _pbkdf2(_material(cleanRut, pin), salt, iterations, expected.length);
      var diff = dk.length ^ expected.length;
      for (var i = 0; i < dk.length && i < expected.length; i++) {
        diff |= dk[i] ^ expected[i];
      }
      return diff == 0;
    } catch (_) {
      return false;
    }
  }

  Future<UserModel> loginAsGuest() async {
    final guestUser = UserModel.guest();
    _currentUser = guestUser;
    return guestUser;
  }

  // Iniciar sesión con RUT y PIN de 6 dígitos
  Future<UserModel> loginWithRutAndPin({
    required String rut,
    required String pin,
  }) async {
    final cleanRut = normalizeRut(rut);

    // 1. Intentar autenticación remota con FastAPI para obtener JWT válido
    try {
      final response = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}${ApiConstants.login}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'rut': cleanRut,
              'pin': pin,
            }),
          )
          .timeout(const Duration(seconds: 7));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final user = UserModel.fromJson(data);
        _currentUser = user;
        _offlineFailures.remove(cleanRut);
        _offlineLocks.remove(cleanRut);

        await SecureTokenStore.instance.saveTokens(
          user.rut,
          accessToken: user.token,
          refreshToken: user.refreshToken,
        );

        // Guardar sesión en SQLite (PIN hasheado, sin tokens) para operación offline posterior
        final db = await DatabaseHelper.instance.database;
        final existing = await db.query('usuarios');
        for (final row in existing) {
          final r = row['rut']?.toString() ?? '';
          if (normalizeRut(r) == cleanRut && r != user.rut) {
            await db.delete('usuarios', where: 'rut = ?', whereArgs: [r]);
          }
        }
        await db.insert(
          'usuarios',
          {
            'rut': user.rut,
            'nombre': user.nombre,
            'rol': user.rol,
            'pin_hash': hashLocalPin(cleanRut, pin),
            'token': null,
            'refresh_token': null,
            'isGuest': 0,
            'activo': 1,
            'estado_aprobacion': 'APROBADO',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        return user;
      } else if (response.statusCode >= 400) {
        String detail = response.statusCode == 429
            ? 'Cuenta bloqueada temporalmente por intentos fallidos.'
            : (response.statusCode >= 500
                ? 'Error del servidor (HTTP ${response.statusCode}).'
                : 'Credenciales incorrectas o usuario inactivo.');
        try {
          final err = jsonDecode(response.body);
          if (err is Map && err['detail'] != null) {
            detail = err['detail'].toString();
          }
        } catch (_) {}
        throw RemoteAuthRejectedException(detail);
      }
    } on RemoteAuthRejectedException {
      rethrow;
    } catch (_) {
      // Ante fallo de red o timeout en terreno, procedemos con autenticación offline SQLite
    }

    // 2. Autenticación Offline-First desde SQLite (solo hash PBKDF2)
    final lockUntil = _offlineLocks[cleanRut];
    if (lockUntil != null) {
      if (DateTime.now().isBefore(lockUntil)) {
        throw Exception('Cuenta bloqueada temporalmente por múltiples intentos fallidos.');
      } else {
        _offlineLocks.remove(cleanRut);
        _offlineFailures.remove(cleanRut);
      }
    }

    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('usuarios', where: 'activo = 1');
    for (final row in rows) {
      if (normalizeRut(row['rut']?.toString() ?? '') != cleanRut) continue;
      if (!verifyLocalPin(cleanRut, pin, row['pin_hash']?.toString())) continue;
      _offlineFailures.remove(cleanRut);
      _offlineLocks.remove(cleanRut);
      final base = UserModel.fromMap(row);
      final user = UserModel(
        rut: base.rut,
        nombre: base.nombre,
        rol: base.rol,
        token: await SecureTokenStore.instance.readAccessToken(base.rut),
        refreshToken: await SecureTokenStore.instance.readRefreshToken(base.rut),
        isGuest: base.isGuest,
      );
      _currentUser = user;
      return user;
    }

    final failures = (_offlineFailures[cleanRut] ?? 0) + 1;
    if (failures >= _maxOfflineAttempts) {
      _offlineLocks[cleanRut] = DateTime.now().add(_offlineLockDuration);
      _offlineFailures.remove(cleanRut);
      throw Exception('Cuenta bloqueada temporalmente por múltiples intentos fallidos.');
    }
    _offlineFailures[cleanRut] = failures;

    throw Exception('Credenciales incorrectas o PIN de 6 dígitos no válido.');
  }

  Future<bool> refreshSession() async {
    var refresh = _currentUser?.refreshToken;
    if ((refresh == null || refresh.isEmpty) && _currentUser != null) {
      refresh = await SecureTokenStore.instance.readRefreshToken(_currentUser!.rut);
    }
    if (refresh == null || refresh.isEmpty) return false;

    try {
      final response = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}${ApiConstants.refreshToken}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': refresh}),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final updated = UserModel.fromJson(data);
        _currentUser = updated;
        await SecureTokenStore.instance.saveTokens(
          updated.rut,
          accessToken: updated.token,
          refreshToken: updated.refreshToken,
        );
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> logout() async {
    final user = _currentUser;
    final refresh = user?.refreshToken;
    final headers = authHeaders;
    _currentUser = null;
    if (user != null && !user.isGuest) {
      await SecureTokenStore.instance.clearTokens(user.rut);
    }
    if (refresh != null && refresh.isNotEmpty) {
      try {
        await http
            .post(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.logout}'),
              headers: headers,
              body: jsonEncode({'refresh_token': refresh}),
            )
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }
}
