import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agrostock_app/core/theme/app_theme.dart';
import 'package:agrostock_app/core/widgets/agro_ui_components.dart';
import 'package:agrostock_app/core/widgets/movement_timeline_card.dart';
import 'package:agrostock_app/models/insumo_model.dart';
import 'package:agrostock_app/models/sync_transaction_model.dart';

String _isoFromOffset(int days) {
  final dt = DateTime.now().add(Duration(days: days));
  return '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}

void main() {
  group('AgroStock Offline-First Models (UT-06)', () {
    test('SyncTransactionModel genera UUID v4 estable y payload API válido', () {
      final tx = SyncTransactionModel(
        insumoId: '9',
        insumoCodigo: 'INS-009',
        insumoNombre: 'Cefalexina Lactancia',
        tipoMovimiento: 'EGRESO',
        cantidad: 2.0,
        unidadMedida: 'dosis',
        diio: 'CL-123456789',
        rutUsuario: '173334445',
        centroCosto: 'Clínica / Manga',
        lote: 'CEF-2611A',
        stockResultante: 10.0,
      );

      expect(tx.clientUuid.length, greaterThanOrEqualTo(32));
      expect(tx.syncStatus, 'PENDIENTE');
      expect(tx.isSalida, true);

      final payload = tx.toApiPayload();
      expect(payload['client_transaction_id'], tx.clientUuid);
      expect(payload['insumo_id'], '9');
      expect(payload['insumo_codigo'], 'INS-009');
      expect(payload['tipo_movimiento'], 'EGRESO');
      expect(payload['diio'], 'CL-123456789');
      expect(payload['observacion'], 'Clínica / Manga');

      // Verificar normalización DIIO con espacios -> CL-XXXXXXXXX (P0-03)
      final txSpacedDiio = SyncTransactionModel(
        insumoId: '9',
        insumoCodigo: 'INS-009',
        insumoNombre: 'Cefalexina',
        tipoMovimiento: 'EGRESO',
        cantidad: 1.0,
        unidadMedida: 'dosis',
        diio: '152 034 871',
        rutUsuario: '17.333.444-5',
      );
      expect(txSpacedDiio.toApiPayload()['diio'], 'CL-152034871');

      // Reconstrucción desde SQLite map mantiene UUID y campos v7
      final restored = SyncTransactionModel.fromMap(tx.toMap());
      expect(restored.clientUuid, tx.clientUuid);
      expect(restored.syncStatus, 'PENDIENTE');
      expect(restored.centroCosto, 'Clínica / Manga');
      expect(restored.lote, 'CEF-2611A');
      expect(restored.stockResultante, 10.0);
    });

    test('InsumoModel parsea flags de trazabilidad DIIO correctamente', () {
      final insumo = InsumoModel.fromMap({
        'id': '9',
        'codigo': 'INS-009',
        'nombre': 'Cefalexina',
        'categoria': 'Sanitario Animal',
        'descripcion': 'Antibiótico',
        'stock_actual': 40.0,
        'unidad_medida': 'dosis',
        'requires_diio': 1,
        'dias_resguardo_leche': 4,
      });

      expect(insumo.requiresDiio, true);
      expect(insumo.stockActual, 40.0);
      expect(insumo.bodega, 'Bodega Central Moncopulli');
      expect(insumo.diasResguardoLeche, 4);

      final insumoConBodega = InsumoModel.fromMap({
        'id': '4',
        'codigo': 'INS-004',
        'nombre': 'Detergente Alcalino CIP',
        'categoria': 'Higiene y Sala',
        'stock_actual': 20.0,
        'stock_minimo': 30.0,
        'unidad_medida': 'L',
        'bodega': 'Bodega de Higiene y Sala',
      });
      expect(insumoConBodega.bodega, 'Bodega de Higiene y Sala');
      expect(insumoConBodega.bajoStock, true);
      expect(insumoConBodega.stockStatus, StockStatusLevel.warning);

      final actualizado = insumoConBodega.copyWith(stockActual: 100.0);
      expect(actualizado.bajoStock, false);
      expect(actualizado.stockStatus, StockStatusLevel.optimal);
      expect(actualizado.stockActual, 100.0);
    });

    test('InsumoModel clasifica semáforo 3 niveles y alertas FEFO de vencimiento', () {
      final critico = InsumoModel(
        id: '7',
        codigo: 'FAR-0007',
        nombre: 'Cefalexina',
        categoria: 'Sanitario Animal',
        descripcion: 'Mastitis',
        stockActual: 10.0,
        stockMinimo: 25.0,
        unidadMedida: 'dosis',
        lote: 'CEF-2611A',
        fechaVencimiento: _isoFromOffset(12),
      );
      expect(critico.stockStatus, StockStatusLevel.critical);
      expect(critico.stockStatusLabel, 'Crítico');
      expect(critico.expiryStatus, ExpiryStatusLevel.expiringSoon);
      expect(critico.proximoAVencer, true);
      expect(critico.estaVencido, false);

      final vencido = critico.copyWith(
        stockActual: 0,
        fechaVencimiento: _isoFromOffset(-5),
      );
      expect(vencido.agotado, true);
      expect(vencido.stockStatusLabel, 'Agotado');
      expect(vencido.expiryStatus, ExpiryStatusLevel.expired);
      expect(vencido.estaVencido, true);

      final vigente = critico.copyWith(
        stockActual: 80,
        fechaVencimiento: _isoFromOffset(120),
      );
      expect(vigente.stockStatus, StockStatusLevel.optimal);
      expect(vigente.expiryStatus, ExpiryStatusLevel.valid);
      expect(vigente.tieneAlertaVencimiento, false);
    });
  });

  group('UI Components Smoke Tests', () {
    testWidgets('MovementTimelineCard muestra dirección, centro de costo y stock resultante',
        (WidgetTester tester) async {
      final tx = SyncTransactionModel(
        insumoId: '4',
        insumoCodigo: 'HIG-0004',
        insumoNombre: 'Detergente Alcalino CIP',
        tipoMovimiento: 'EGRESO',
        cantidad: 5.0,
        unidadMedida: 'L',
        centroCosto: 'Sala de Ordeña',
        lote: 'ALC-2702B',
        stockResultante: 75.0,
        rutUsuario: '14.821.903-K',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: MovementTimelineCard(tx: tx),
          ),
        ),
      );

      expect(find.text('Detergente Alcalino CIP'), findsOneWidget);
      expect(find.text('-5 L'), findsOneWidget);
      expect(find.text('Sala de Ordeña'), findsOneWidget);
      expect(find.text('Stock: 75 L'), findsOneWidget);
      expect(find.text('Lote ALC-2702B'), findsOneWidget);
      expect(find.text('Pendiente'), findsOneWidget);
    });

    testWidgets('AgroEmptyState muestra título, subtítulo y botón de acción',
        (WidgetTester tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AgroEmptyState(
              icon: Icons.inventory_2_outlined,
              title: 'Sin insumos',
              subtitle: 'Agrega un insumo para comenzar.',
              actionLabel: 'Agregar',
              onAction: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Sin insumos'), findsOneWidget);
      await tester.tap(find.text('Agregar'));
      expect(tapped, true);
    });
  });
}
