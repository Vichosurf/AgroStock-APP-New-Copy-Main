import 'package:flutter_test/flutter_test.dart';
import 'package:agrostock_app/models/sync_transaction_model.dart';
import 'package:agrostock_app/services/auth_service.dart';

void main() {
  group('AuthService PBKDF2 local PIN hashing', () {
    test('hashLocalPin genera formato pbkdf2_sha256 y verifyLocalPin valida correctamente', () {
      const rut = '14.821.903-K';
      const cleanRut = '14821903K';
      const pin = '123456';

      final hash = AuthService.instance.hashLocalPin(cleanRut, pin);

      expect(hash, startsWith('pbkdf2_sha256\$10000\$'));
      final parts = hash.split('\$');
      expect(parts.length, 4);
      expect(parts[0], 'pbkdf2_sha256');
      expect(parts[1], '10000');
      expect(parts[2].length, 32); // 16 bytes salt en hex
      expect(parts[3].length, 64); // 32 bytes derived key en hex

      // Verifica PIN correcto (tanto con RUT limpio como formateado)
      expect(AuthService.instance.verifyLocalPin(cleanRut, pin, hash), isTrue);
      expect(AuthService.instance.verifyLocalPin(rut, pin, hash), isTrue);

      // Rechaza PIN incorrecto y RUT distinto
      expect(AuthService.instance.verifyLocalPin(cleanRut, '654321', hash), isFalse);
      expect(AuthService.instance.verifyLocalPin('151112223', pin, hash), isFalse);

      // Rechaza texto plano '123456' y valores nulos/malformados
      expect(AuthService.instance.verifyLocalPin(cleanRut, pin, '123456'), isFalse);
      expect(AuthService.instance.verifyLocalPin(cleanRut, pin, null), isFalse);
      expect(AuthService.instance.verifyLocalPin(cleanRut, pin, ''), isFalse);
    });
  });

  group('SyncTransactionModel TRASPASO payload', () {
    test('incluye bodega_destino en toApiPayload cuando tipoMovimiento es TRASPASO', () {
      final tx = SyncTransactionModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea Granulada',
        tipoMovimiento: 'TRASPASO',
        cantidad: 1.0,
        unidadMedida: 'kg',
        rutUsuario: '162223334',
        bodegaDestino: 'Bodega de Fertilizantes',
      );

      expect(tx.isTraspaso, isTrue);
      expect(tx.isIngreso, isFalse);
      expect(tx.isSalida, isFalse);

      final payload = tx.toApiPayload();
      expect(payload['tipo_movimiento'], 'TRASPASO');
      expect(payload['bodega_destino'], 'Bodega de Fertilizantes');
    });
  });
}
