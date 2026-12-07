import 'package:flutter_test/flutter_test.dart';
import 'package:agrostock_app/core/widgets/agro_ui_components.dart';
import 'package:agrostock_app/models/compra_model.dart';
import 'package:agrostock_app/models/insumo_model.dart';
import 'package:agrostock_app/models/sync_transaction_model.dart';
import 'package:agrostock_app/services/report_exporter.dart';

String _isoCalendarOffset(int days) {
  final now = DateTime.now();
  final target = DateTime(now.year, now.month, now.day + days);
  final y = target.year.toString().padLeft(4, '0');
  final m = target.month.toString().padLeft(2, '0');
  final d = target.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

InsumoModel _makeInsumo({
  required double stockActual,
  double stockMinimo = 30.0,
  String? fechaVencimiento,
}) {
  return InsumoModel(
    id: '10',
    codigo: 'AUD-010',
    nombre: 'Insumo Auditoría',
    categoria: 'Higiene y Sala',
    descripcion: 'Insumo de prueba',
    stockActual: stockActual,
    stockMinimo: stockMinimo,
    unidadMedida: 'L',
    fechaVencimiento: fechaVencimiento,
    precioReferencia: 2500.0,
  );
}

void main() {
  group('CompraModel precisión decimal y múltiples ítems', () {
    test('calcula subtotales y montoTotal con decimales y serializa a mapa/API', () {
      final item1 = CompraItemModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea Granulada',
        cantidad: 2.5,
        unidadMedida: 'kg',
        costoUnitario: 540.5,
        lote: '  ure-01  ',
        fechaVencimiento: ' 2027-12-31 ',
      );
      final item2 = CompraItemModel(
        insumoId: '9',
        insumoCodigo: 'INS-009',
        insumoNombre: 'Cefalexina',
        cantidad: 1.25,
        unidadMedida: 'dosis',
        costoUnitario: 3200.4,
      );
      final item3 = CompraItemModel(
        insumoId: '11',
        insumoCodigo: 'HIG-0011',
        insumoNombre: 'Ácido CIP',
        cantidad: 0.75,
        unidadMedida: 'L',
        costoUnitario: 199.99,
      );

      expect(item1.subtotal, closeTo(1351.25, 1e-9));
      expect(item2.subtotal, closeTo(4000.50, 1e-9));
      expect(item3.subtotal, closeTo(149.9925, 1e-9));

      final compra = CompraModel(
        id: 'compra-dec-001',
        proveedor: '  VetSur Osorno  ',
        tipoDocumento: ' FACTURA ',
        numeroFolio: ' FAC-0099 ',
        fecha: '2026-12-01T10:30:00Z',
        rutUsuario: '151112223',
        items: [item1, item2, item3],
      );

      expect(compra.montoTotal, closeTo(5501.7425, 1e-9));
      expect(compra.documentoReferencia, 'FACTURA FAC-0099');

      // Roundtrip toMap / fromMap conserva decimales e ítems
      final restored = CompraModel.fromMap(
        compra.toMap(),
        items: compra.items.map((i) => CompraItemModel.fromMap(i.toMap(compraId: compra.id))).toList(),
      );
      expect(restored.items.length, 3);
      expect(restored.montoTotal, closeTo(5501.7425, 1e-9));
      expect(restored.items[2].subtotal, closeTo(149.9925, 1e-9));

      // Payload API normaliza lote/espacios e incluye id_producto entero
      final apiPayload = compra.toApiPayload();
      expect(apiPayload['id_transaccion_local'], 'compra-dec-001');
      expect(apiPayload['proveedor_nombre'], 'VetSur Osorno');
      expect(apiPayload['tipo_documento'], 'FACTURA');
      expect(apiPayload['numero_folio'], 'FAC-0099');
      final apiItems = apiPayload['items'] as List<dynamic>;
      expect(apiItems.length, 3);
      expect(apiItems[0]['id_producto'], 1);
      expect(apiItems[0]['lote'], 'URE-01');
      expect(apiItems[0]['fecha_vencimiento'], '2027-12-31');
      expect(apiItems[1]['id_producto'], 9);
    });
  });

  group('formatClp casos borde', () {
    test('formatea 0, negativos y redondeo decimal correctamente', () {
      expect(formatClp(0), '\$0');
      expect(formatClp(-0.0), '\$0');
      expect(formatClp(-1), '-\$1');
      expect(formatClp(-1500), '-\$1.500');
      expect(formatClp(-1234567), '-\$1.234.567');
      expect(formatClp(999.4), '\$999');
      expect(formatClp(999.5), '\$1.000');
      expect(formatClp(1234.49), '\$1.234');
      expect(formatClp(1234.5), '\$1.235');
      // Valor negativo cercano a cero que redondea a 0 no debe mostrar signo negativo:
      expect(formatClp(-0.4), r'$0');
    });
  });

  group('InsumoModel semáforo exacto de stock y vencimiento', () {
    test('clasifica fronteras exactas de stock: 0, 50% de mínimo, igual a mínimo y óptimo', () {
      final agotado = _makeInsumo(stockActual: 0, stockMinimo: 30.0);
      expect(agotado.agotado, isTrue);
      expect(agotado.bajoStock, isTrue);
      expect(agotado.stockStatus, StockStatusLevel.critical);
      expect(agotado.stockStatusLabel, 'Agotado');

      final exacto50 = _makeInsumo(stockActual: 15.0, stockMinimo: 30.0);
      expect(exacto50.agotado, isFalse);
      expect(exacto50.bajoStock, isTrue);
      expect(exacto50.stockStatus, StockStatusLevel.critical);
      expect(exacto50.stockStatusLabel, 'Crítico');

      final sobre50 = _makeInsumo(stockActual: 15.01, stockMinimo: 30.0);
      expect(sobre50.stockStatus, StockStatusLevel.warning);
      expect(sobre50.stockStatusLabel, 'Bajo');

      final igualMinimo = _makeInsumo(stockActual: 30.0, stockMinimo: 30.0);
      expect(igualMinimo.bajoStock, isTrue);
      expect(igualMinimo.stockStatus, StockStatusLevel.warning);
      expect(igualMinimo.stockStatusLabel, 'Bajo');

      final sobreMinimo = _makeInsumo(stockActual: 30.01, stockMinimo: 30.0);
      expect(sobreMinimo.bajoStock, isFalse);
      expect(sobreMinimo.stockStatus, StockStatusLevel.optimal);
      expect(sobreMinimo.stockStatusLabel, 'Óptimo');
    });

    test('clasifica fronteras exactas FEFO: vencido -1d, hoy 0d, 30d y 31d', () {
      final vencido1d = _makeInsumo(
        stockActual: 20,
        fechaVencimiento: _isoCalendarOffset(-1),
      );
      expect(vencido1d.diasParaVencer, -1);
      expect(vencido1d.expiryStatus, ExpiryStatusLevel.expired);
      expect(vencido1d.estaVencido, isTrue);
      expect(vencido1d.proximoAVencer, isFalse);
      expect(vencido1d.tieneAlertaVencimiento, isTrue);
      expect(vencido1d.expiryBadgeLabel, 'Vencido hace 1 día');

      final venceHoy = _makeInsumo(
        stockActual: 20,
        fechaVencimiento: _isoCalendarOffset(0),
      );
      expect(venceHoy.diasParaVencer, 0);
      expect(venceHoy.expiryStatus, ExpiryStatusLevel.expiringSoon);
      expect(venceHoy.estaVencido, isFalse);
      expect(venceHoy.proximoAVencer, isTrue);
      expect(venceHoy.tieneAlertaVencimiento, isTrue);
      expect(venceHoy.expiryBadgeLabel, 'Vence hoy');

      final vence30d = _makeInsumo(
        stockActual: 20,
        fechaVencimiento: _isoCalendarOffset(30),
      );
      expect(vence30d.diasParaVencer, 30);
      expect(vence30d.expiryStatus, ExpiryStatusLevel.expiringSoon);
      expect(vence30d.proximoAVencer, isTrue);
      expect(vence30d.tieneAlertaVencimiento, isTrue);
      expect(vence30d.expiryBadgeLabel, 'Vence en 30 d');

      final vence31d = _makeInsumo(
        stockActual: 20,
        fechaVencimiento: _isoCalendarOffset(31),
      );
      expect(vence31d.diasParaVencer, 31);
      expect(vence31d.expiryStatus, ExpiryStatusLevel.valid);
      expect(vence31d.estaVencido, isFalse);
      expect(vence31d.proximoAVencer, isFalse);
      expect(vence31d.tieneAlertaVencimiento, isFalse);
      expect(vence31d.expiryBadgeLabel, startsWith('Vigente · '));
    });
  });

  group('SyncTransactionModel.toApiPayload()', () {
    test('normaliza DIIO a CL-XXXXXXXXX, evita duplicar centroCosto e incluye bodega_destino', () {
      for (final rawDiio in ['123456789', '123 456 789', '123.456.789', 'cl-123456789']) {
        final tx = SyncTransactionModel(
          insumoId: '9',
          insumoCodigo: 'INS-009',
          insumoNombre: 'Cefalexina',
          tipoMovimiento: 'EGRESO',
          cantidad: 1,
          unidadMedida: 'dosis',
          diio: rawDiio,
          rutUsuario: '173334445',
        );
        expect(tx.toApiPayload()['diio'], 'CL-123456789');
      }

      // centroCosto con observación vacía vs distinta vs ya contenida (sin duplicar)
      final txEmptyObs = SyncTransactionModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea',
        tipoMovimiento: 'EGRESO',
        cantidad: 5,
        unidadMedida: 'kg',
        rutUsuario: '14821903K',
        centroCosto: 'Sala de Ordeña',
        observacion: '',
      );
      expect(txEmptyObs.toApiPayload()['observacion'], 'Sala de Ordeña');

      final txDistinctObs = SyncTransactionModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea',
        tipoMovimiento: 'EGRESO',
        cantidad: 5,
        unidadMedida: 'kg',
        rutUsuario: '14821903K',
        centroCosto: 'Sala de Ordeña',
        observacion: 'Lavado matinal',
      );
      expect(txDistinctObs.toApiPayload()['observacion'], 'Sala de Ordeña · Lavado matinal');

      final txAlreadyInObs = SyncTransactionModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea',
        tipoMovimiento: 'EGRESO',
        cantidad: 5,
        unidadMedida: 'kg',
        rutUsuario: '14821903K',
        centroCosto: 'Sala de Ordeña',
        observacion: 'Consumo en sala de ordeña turno PM',
      );
      expect(
        txAlreadyInObs.toApiPayload()['observacion'],
        'Consumo en sala de ordeña turno PM',
      );

      // bodega_destino presente cuando tiene texto, ausente cuando null o solo espacios
      final txTraspaso = SyncTransactionModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea',
        tipoMovimiento: 'TRASPASO',
        cantidad: 1,
        unidadMedida: 'kg',
        rutUsuario: '162223334',
        bodegaDestino: 'Bodega de Fertilizantes',
      );
      expect(txTraspaso.toApiPayload()['bodega_destino'], 'Bodega de Fertilizantes');

      final txBlankBodega = SyncTransactionModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea',
        tipoMovimiento: 'EGRESO',
        cantidad: 1,
        unidadMedida: 'kg',
        rutUsuario: '162223334',
        bodegaDestino: '   ',
      );
      expect(txBlankBodega.toApiPayload().containsKey('bodega_destino'), isFalse);
    });

    test('clasifica tipoMovimiento AJUSTE como isAjuste == true e isSalida == false', () {
      final txAjuste = SyncTransactionModel(
        insumoId: '1',
        insumoCodigo: 'INS-001',
        insumoNombre: 'Urea',
        tipoMovimiento: 'AJUSTE',
        cantidad: 3,
        unidadMedida: 'kg',
        rutUsuario: '151112223',
      );
      expect(txAjuste.isAjuste, isTrue);
      expect(txAjuste.isSalida, isFalse);
      expect(txAjuste.isIngreso, isFalse);
      expect(txAjuste.isTraspaso, isFalse);
    });
  });

  group('ReportExporter CSV escaping y prefijos de fórmula', () {
    test('escapa comas, comillas y saltos de línea y documenta manejo de =, +, -, @', () async {
      final txs = [
        SyncTransactionModel(
          insumoId: '1',
          insumoCodigo: 'INS-001',
          insumoNombre: 'Urea, "Extra"\nLinea2\r\nLinea3',
          tipoMovimiento: 'EGRESO',
          cantidad: 2,
          unidadMedida: 'kg',
          rutUsuario: '14821903K',
          observacion: '=CMD|\'/C calc\'!A0',
          centroCosto: '+1+1',
          documentoReferencia: '-2+3',
          lote: '@SUM(1+1)',
          fechaLocal: '2026-12-01T12:00:00Z',
        ),
      ];

      final res = await ReportExporter.instance.exportarKardexCsv(
        txs,
        periodo: 'audit',
        copyToClipboard: false,
      );

      expect(res.isCsv, isTrue);
      expect(res.content.startsWith('\uFEFF'), isTrue);

      final lines = res.content.trim().split('\n');
      // Header + 1 fila de datos (los saltos de línea dentro de la celda no deben romper la fila)
      expect(lines.length, 2);

      final dataRow = lines[1];
      // Comas, comillas dobles y saltos de línea correctamente normalizados/escapados RFC 4180
      expect(dataRow, contains('"Urea, ""Extra"" Linea2 Linea3"'));
      expect(dataRow, isNot(contains('\r')));

      // ReportExporter._csvCell neutraliza prefijos '=', '+', '-', '@' anteponiendo apóstrofe:
      expect(dataRow, contains("'=CMD|'/C calc'!A0"));
      expect(dataRow, contains(",'+1+1,"));
      expect(dataRow, contains(",'-2+3,"));
      expect(dataRow, contains(",'@SUM(1+1),"));
    });

    test('neutraliza fórmulas CSV específicas (=SUM(A1), +1+1, -1, @cmd)', () async {
      final txs = [
        SyncTransactionModel(
          insumoId: '1',
          insumoCodigo: 'INS-001',
          insumoNombre: 'Urea',
          tipoMovimiento: 'EGRESO',
          cantidad: 1,
          unidadMedida: 'kg',
          rutUsuario: '14821903K',
          observacion: '=SUM(A1)',
          centroCosto: '+1+1',
          documentoReferencia: '-1',
          lote: '@cmd',
          fechaLocal: '2026-12-01T12:00:00Z',
        ),
      ];

      final res = await ReportExporter.instance.exportarKardexCsv(
        txs,
        periodo: 'audit-formulas',
        copyToClipboard: false,
      );

      expect(res.content, contains("'=SUM(A1)"));
      expect(res.content, contains("'+1+1"));
      expect(res.content, contains("'-1"));
      expect(res.content, contains("'@cmd"));
    });

    test('exportarComprasCsv y exportarInventarioCsv manejan comillas y comas en proveedor/nombre', () async {
      final compra = CompraModel(
        id: 'c-audit-1',
        proveedor: 'Agrícola "El Roble", Ltda.',
        tipoDocumento: 'FACTURA',
        numeroFolio: 'FAC-100',
        fecha: '2026-12-01T08:00:00Z',
        rutUsuario: '151112223',
        items: [
          CompraItemModel(
            insumoId: '2',
            insumoCodigo: 'INS-002',
            insumoNombre: 'Glifosato; Concentrado\nBidón',
            cantidad: 3,
            unidadMedida: 'L',
            costoUnitario: 9000,
          ),
        ],
      );

      final cmpCsv = await ReportExporter.instance.exportarComprasCsv(
        [compra],
        periodo: 'audit',
        copyToClipboard: false,
      );
      final cmpLines = cmpCsv.content.trim().split('\n');
      expect(cmpLines.length, 2);
      expect(cmpLines[1], contains('"Agrícola ""El Roble"", Ltda."'));
      expect(cmpLines[1], contains('"Glifosato; Concentrado Bidón"'));

      final invCsv = await ReportExporter.instance.exportarInventarioCsv(
        [_makeInsumo(stockActual: 10)],
        bodega: 'Todas',
        copyToClipboard: false,
      );
      expect(invCsv.content.startsWith('\uFEFF'), isTrue);
      expect(invCsv.content.trim().split('\n').length, 2);
    });
  });
}
