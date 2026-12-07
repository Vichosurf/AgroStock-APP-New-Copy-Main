import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agrostock_app/core/theme/app_theme.dart';
import 'package:agrostock_app/core/widgets/agro_header.dart';
import 'package:agrostock_app/core/widgets/agro_ui_components.dart';
import 'package:agrostock_app/models/compra_model.dart';
import 'package:agrostock_app/models/insumo_model.dart';
import 'package:agrostock_app/models/sync_transaction_model.dart';
import 'package:agrostock_app/services/report_exporter.dart';

void main() {
  group('AgroStock Field Redesign (Stitch v2)', () {
    test('CompraModel calcula montoTotal y serializa payload API correctamente', () {
      final item1 = CompraItemModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea Granulada',
        cantidad: 100,
        unidadMedida: 'kg',
        costoUnitario: 540,
      );
      final item2 = CompraItemModel(
        insumoId: '2',
        insumoCodigo: 'INS-002',
        insumoNombre: 'Glifosato 48%',
        cantidad: 20,
        unidadMedida: 'L',
        costoUnitario: 9000,
      );

      final compra = CompraModel(
        proveedor: 'Insumos Agrícolas del Sur Ltda.',
        tipoDocumento: 'GUIA_DESPACHO',
        numeroFolio: 'GD-0842',
        rutUsuario: '16.222.333-4',
        items: [item1, item2],
      );

      expect(compra.montoTotal, 234000.0);
      final payload = compra.toApiPayload();
      expect(payload['proveedor_nombre'], 'Insumos Agrícolas del Sur Ltda.');
      expect(payload['numero_folio'], 'GD-0842');
      expect((payload['items'] as List).length, 2);
      expect(payload['items'][0]['id_producto'], 1);
      expect(payload['items'][0]['costo_unitario'], 540);
    });

    test('formatClp y userInitials formatean correctamente', () {
      expect(formatClp(330000), r'$330.000');
      expect(formatClp(0), r'$0');
      expect(userInitials('Rosa Vera'), 'RV');
      expect(userInitials('Administrador'), 'AD');
    });

    test('ReportExporter genera CSV con BOM UTF-8 y reporte imprimible sin errores', () async {
      final txs = [
        SyncTransactionModel(
          insumoId: '1',
          insumoCodigo: 'INS-001',
          insumoNombre: 'Urea Granulada',
          tipoMovimiento: 'EGRESO',
          cantidad: 25,
          unidadMedida: 'kg',
          rutUsuario: '16.222.333-4',
          centroCosto: 'Praderas',
        ),
      ];
      final csvRes = await ReportExporter.instance.exportarKardexCsv(
        txs,
        periodo: '2026-12',
        copyToClipboard: false,
      );
      expect(csvRes.isCsv, isTrue);
      expect(csvRes.content.startsWith('\uFEFF'), isTrue);
      expect(csvRes.content, contains('Urea Granulada'));

      final invRes = await ReportExporter.instance.exportarInventarioCsv(
        [
          InsumoModel(
            id: '1',
            codigo: 'INS-001',
            nombre: 'Urea Granulada',
            categoria: 'Fertilizante',
            descripcion: 'Urea 46%',
            stockActual: 120,
            stockMinimo: 20,
            unidadMedida: 'kg',
            precioReferencia: 540,
          ),
        ],
        copyToClipboard: false,
      );
      expect(invRes.content, contains('INS-001'));
    });

    testWidgets('AgroFieldTopBar se renderiza sin overflow en móvil compacto (320px)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: AgroFieldTopBar(
                userInitials: 'RV',
                onTapBrand: () {},
                onTapNetwork: () {},
                onTapProfile: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('AgroStock'), findsOneWidget);
      expect(find.text('RV'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
