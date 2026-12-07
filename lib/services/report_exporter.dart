import 'package:flutter/services.dart';
import '../core/widgets/agro_ui_components.dart';
import '../models/compra_model.dart';
import '../models/insumo_model.dart';
import '../models/sync_transaction_model.dart';

/// Resultado de una exportación generada en memoria (CSV o reporte imprimible/compartible).
class ReportExportResult {
  final String filename;
  final String content;
  final String format;

  const ReportExportResult({
    required this.filename,
    required this.content,
    required this.format,
  });

  bool get isCsv => format.toLowerCase() == 'csv';
}

/// Exportador 100% Dart puro para reportes de Bodega (Kardex, Compras e Inventario).
/// Genera CSV UTF-8 con BOM (compatible Excel) y reportes formateados imprimibles/compartibles,
/// copiando el resultado automáticamente al portapapeles (`Clipboard.setData`).
class ReportExporter {
  ReportExporter._();
  static final ReportExporter instance = ReportExporter._();

  static const String _utf8Bom = '\uFEFF';
  static const String formatCsv = 'CSV';
  static const String formatPrintable = 'REPORTE';

  Future<ReportExportResult> _finalize({
    required String filename,
    required String content,
    required String format,
    bool copyToClipboard = true,
  }) async {
    if (copyToClipboard) {
      try {
        await Clipboard.setData(ClipboardData(text: content));
      } catch (_) {
        // Permite uso seguro en pruebas unitarias sin canal de plataforma activo.
      }
    }
    return ReportExportResult(
      filename: filename,
      content: content,
      format: format,
    );
  }

  String _csvCell(Object? raw) {
    var text = (raw ?? '')
        .toString()
        .replaceAll('\r\n', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('\r', ' ');
    final trimmed = text.trimLeft();
    if (text.startsWith('\t') ||
        trimmed.startsWith('=') ||
        trimmed.startsWith('+') ||
        trimmed.startsWith('-') ||
        trimmed.startsWith('@') ||
        trimmed.startsWith('\t')) {
      text = "'$text";
    }
    if (text.contains(',') || text.contains(';') || text.contains('"')) {
      return '"${text.replaceAll('"', '""')}"';
    }
    return text;
  }

  String _csvRow(List<Object?> cells) => cells.map(_csvCell).join(',');

  String _todayStamp() {
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatDateShort(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      final dd = dt.day.toString().padLeft(2, '0');
      final mm = dt.month.toString().padLeft(2, '0');
      final hh = dt.hour.toString().padLeft(2, '0');
      final mi = dt.minute.toString().padLeft(2, '0');
      return '$dd-$mm-${dt.year} $hh:$mi';
    } catch (_) {
      return iso;
    }
  }

  // ---------------------------------------------------------------------------
  // 1. KARDEX DE MOVIMIENTOS
  // ---------------------------------------------------------------------------

  Future<ReportExportResult> exportarKardexCsv(
    List<SyncTransactionModel> movimientos, {
    String? periodo,
    bool copyToClipboard = true,
  }) {
    final buf = StringBuffer(_utf8Bom);
    buf.writeln(_csvRow([
      'Fecha',
      'Tipo',
      'SKU',
      'Insumo',
      'Cantidad',
      'Unidad',
      'Stock Resultante',
      'Lote',
      'DIIO',
      'Centro Costo / Destino',
      'Documento Ref.',
      'Usuario RUT',
      'Estado Sync',
      'Observacion',
    ]));

    for (final tx in movimientos) {
      buf.writeln(_csvRow([
        _formatDateShort(tx.fechaLocal),
        tx.tipoMovimiento,
        tx.insumoCodigo,
        tx.insumoNombre,
        formatStockNumber(tx.cantidad),
        tx.unidadMedida,
        tx.stockResultante == null ? '' : formatStockNumber(tx.stockResultante!),
        tx.lote ?? '',
        tx.diio ?? '',
        tx.bodegaDestino ?? tx.centroCosto ?? '',
        tx.documentoReferencia ?? '',
        tx.rutUsuario,
        tx.syncStatus,
        tx.observacion,
      ]));
    }

    final suffix = (periodo != null && periodo.trim().isNotEmpty) ? periodo.trim() : _todayStamp();
    return _finalize(
      filename: 'agrostock_kardex_$suffix.csv',
      content: buf.toString(),
      format: formatCsv,
      copyToClipboard: copyToClipboard,
    );
  }

  Future<ReportExportResult> exportarKardexReporte(
    List<SyncTransactionModel> movimientos, {
    String? periodo,
    bool copyToClipboard = true,
  }) {
    final buf = StringBuffer();
    final labelPeriodo = (periodo != null && periodo.trim().isNotEmpty) ? periodo.trim() : _todayStamp();
    buf.writeln('============================================================');
    buf.writeln('AGROSTOCK · AGRÍCOLA MONCOPULLI');
    buf.writeln('REPORTE DE KARDEX DE MOVIMIENTOS ($labelPeriodo)');
    buf.writeln('Generado: ${_formatDateShort(DateTime.now().toIso8601String())}');
    buf.writeln('Total movimientos: ${movimientos.length}');
    buf.writeln('============================================================');

    if (movimientos.isEmpty) {
      buf.writeln('Sin movimientos registrados para el criterio seleccionado.');
    } else {
      for (var i = 0; i < movimientos.length; i++) {
        final tx = movimientos[i];
        final signo = tx.isIngreso ? '+' : (tx.isTraspaso ? '↔' : '-');
        buf.writeln(
          '${(i + 1).toString().padLeft(2, '0')}. [${_formatDateShort(tx.fechaLocal)}] '
          '${tx.tipoMovimiento} | ${tx.insumoCodigo} ${tx.insumoNombre}',
        );
        buf.writeln(
          '    Cant: $signo${formatStockNumber(tx.cantidad)} ${tx.unidadMedida}'
          '${tx.stockResultante != null ? ' -> Saldo: ${formatStockNumber(tx.stockResultante!)} ${tx.unidadMedida}' : ''}'
          ' | Estado: ${tx.syncStatus}',
        );
        final extras = <String>[
          if (tx.lote != null && tx.lote!.isNotEmpty) 'Lote: ${tx.lote}',
          if (tx.diio != null && tx.diio!.isNotEmpty) 'DIIO: ${tx.diio}',
          if (tx.centroCosto != null && tx.centroCosto!.isNotEmpty) 'Destino: ${tx.centroCosto}',
          if (tx.documentoReferencia != null && tx.documentoReferencia!.isNotEmpty)
            'Doc: ${tx.documentoReferencia}',
        ];
        if (extras.isNotEmpty) {
          buf.writeln('    ${extras.join(' · ')}');
        }
        if (tx.observacion.trim().isNotEmpty) {
          buf.writeln('    Obs: ${tx.observacion.trim()}');
        }
      }
    }
    buf.writeln('============================================================');

    return _finalize(
      filename: 'agrostock_kardex_$labelPeriodo.txt',
      content: buf.toString(),
      format: formatPrintable,
      copyToClipboard: copyToClipboard,
    );
  }

  // ---------------------------------------------------------------------------
  // 2. COMPRAS Y RECEPCIONES
  // ---------------------------------------------------------------------------

  Future<ReportExportResult> exportarComprasCsv(
    List<CompraModel> compras, {
    String? periodo,
    bool copyToClipboard = true,
  }) {
    final buf = StringBuffer(_utf8Bom);
    buf.writeln(_csvRow([
      'Fecha',
      'Documento',
      'Folio',
      'Proveedor',
      'SKU',
      'Insumo',
      'Cantidad',
      'Unidad',
      'Costo Unitario CLP',
      'Subtotal CLP',
      'Total Compra CLP',
      'Lote',
      'Vencimiento',
      'Estado Sync',
    ]));

    for (final c in compras) {
      if (c.items.isEmpty) {
        buf.writeln(_csvRow([
          _formatDateShort(c.fecha),
          c.tipoDocumento,
          c.numeroFolio,
          c.proveedor,
          '',
          '',
          '',
          '',
          '',
          '',
          c.montoTotal.round(),
          '',
          '',
          c.syncStatus,
        ]));
      } else {
        for (final item in c.items) {
          buf.writeln(_csvRow([
            _formatDateShort(c.fecha),
            c.tipoDocumento,
            c.numeroFolio,
            c.proveedor,
            item.insumoCodigo,
            item.insumoNombre,
            formatStockNumber(item.cantidad),
            item.unidadMedida,
            item.costoUnitario.round(),
            item.subtotal.round(),
            c.montoTotal.round(),
            item.lote ?? '',
            item.fechaVencimiento ?? '',
            c.syncStatus,
          ]));
        }
      }
    }

    final suffix = (periodo != null && periodo.trim().isNotEmpty) ? periodo.trim() : _todayStamp();
    return _finalize(
      filename: 'agrostock_compras_$suffix.csv',
      content: buf.toString(),
      format: formatCsv,
      copyToClipboard: copyToClipboard,
    );
  }

  Future<ReportExportResult> exportarComprasReporte(
    List<CompraModel> compras, {
    String? periodo,
    bool copyToClipboard = true,
  }) {
    final buf = StringBuffer();
    final labelPeriodo = (periodo != null && periodo.trim().isNotEmpty) ? periodo.trim() : _todayStamp();
    final totalPeriodo = compras.fold<double>(0.0, (acc, c) => acc + c.montoTotal);

    buf.writeln('============================================================');
    buf.writeln('AGROSTOCK · AGRÍCOLA MONCOPULLI');
    buf.writeln('REPORTE DE COMPRAS Y RECEPCIONES ($labelPeriodo)');
    buf.writeln('Generado: ${_formatDateShort(DateTime.now().toIso8601String())}');
    buf.writeln('Documentos: ${compras.length} | Total período: ${formatClp(totalPeriodo)}');
    buf.writeln('============================================================');

    if (compras.isEmpty) {
      buf.writeln('Sin compras registradas para el período seleccionado.');
    } else {
      for (var i = 0; i < compras.length; i++) {
        final c = compras[i];
        buf.writeln(
          '${(i + 1).toString().padLeft(2, '0')}. ${c.documentoReferencia} · ${c.proveedor}',
        );
        buf.writeln(
          '    Fecha: ${_formatDateShort(c.fecha)} | Total: ${formatClp(c.montoTotal)} | ${c.syncStatus}',
        );
        for (final item in c.items) {
          buf.writeln(
            '    - ${item.insumoCodigo} ${item.insumoNombre}: '
            '${formatStockNumber(item.cantidad)} ${item.unidadMedida} × '
            '${formatClp(item.costoUnitario)} = ${formatClp(item.subtotal)}'
            '${(item.lote != null && item.lote!.isNotEmpty) ? ' [Lote ${item.lote}]' : ''}',
          );
        }
      }
    }
    buf.writeln('============================================================');

    return _finalize(
      filename: 'agrostock_compras_$labelPeriodo.txt',
      content: buf.toString(),
      format: formatPrintable,
      copyToClipboard: copyToClipboard,
    );
  }

  // ---------------------------------------------------------------------------
  // 3. INVENTARIO VALORIZADO
  // ---------------------------------------------------------------------------

  Future<ReportExportResult> exportarInventarioCsv(
    List<InsumoModel> insumos, {
    String? bodega,
    bool copyToClipboard = true,
  }) {
    final buf = StringBuffer(_utf8Bom);
    buf.writeln(_csvRow([
      'SKU',
      'Nombre',
      'Categoria',
      'Bodega',
      'Stock Actual',
      'Stock Minimo',
      'Unidad',
      'Estado Stock',
      'Lote',
      'Vencimiento',
      'Resguardo Leche (d)',
      'Precio Ref. CLP',
      'Valorizado CLP',
    ]));

    for (final ins in insumos) {
      final valorizado = ins.stockActual * ins.precioReferencia;
      buf.writeln(_csvRow([
        ins.codigo,
        ins.nombre,
        ins.categoria,
        ins.bodega,
        formatStockNumber(ins.stockActual),
        formatStockNumber(ins.stockMinimo),
        ins.unidadMedida,
        ins.stockStatusLabel,
        ins.lote ?? '',
        ins.fechaVencimiento ?? '',
        ins.diasResguardoLeche,
        ins.precioReferencia.round(),
        valorizado.round(),
      ]));
    }

    final tag = (bodega != null && bodega.trim().isNotEmpty && bodega != 'Todas')
        ? bodega.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        : 'predio';
    return _finalize(
      filename: 'agrostock_inventario_${tag}_${_todayStamp()}.csv',
      content: buf.toString(),
      format: formatCsv,
      copyToClipboard: copyToClipboard,
    );
  }

  Future<ReportExportResult> exportarInventarioReporte(
    List<InsumoModel> insumos, {
    String? bodega,
    bool copyToClipboard = true,
  }) {
    final buf = StringBuffer();
    final scope = (bodega != null && bodega.trim().isNotEmpty) ? bodega.trim() : 'Todas las bodegas';
    final totalValorizado = insumos.fold<double>(
      0.0,
      (acc, i) => acc + (i.stockActual * i.precioReferencia),
    );
    final alertas = insumos.where((i) => i.bajoStock || i.tieneAlertaVencimiento).length;

    buf.writeln('============================================================');
    buf.writeln('AGROSTOCK · AGRÍCOLA MONCOPULLI');
    buf.writeln('REPORTE DE INVENTARIO ($scope)');
    buf.writeln('Generado: ${_formatDateShort(DateTime.now().toIso8601String())}');
    buf.writeln(
      'Ítems: ${insumos.length} | Alertas: $alertas | Valorizado ref.: ${formatClp(totalValorizado)}',
    );
    buf.writeln('============================================================');

    if (insumos.isEmpty) {
      buf.writeln('Sin insumos registrados para el filtro seleccionado.');
    } else {
      for (var i = 0; i < insumos.length; i++) {
        final ins = insumos[i];
        final valorizado = ins.stockActual * ins.precioReferencia;
        buf.writeln(
          '${(i + 1).toString().padLeft(2, '0')}. ${ins.codigo} · ${ins.nombre} [${ins.stockStatusLabel}]',
        );
        buf.writeln(
          '    Stock: ${formatStockNumber(ins.stockActual)} / Mín: ${formatStockNumber(ins.stockMinimo)} ${ins.unidadMedida}'
          ' | ${formatBodegaShort(ins.bodega)}',
        );
        buf.writeln(
          '    P. Ref: ${formatClp(ins.precioReferencia)} | Valorizado: ${formatClp(valorizado)}'
          '${ins.lote != null && ins.lote!.isNotEmpty ? ' | Lote: ${ins.lote}' : ''}'
          '${ins.fechaVencimiento != null && ins.fechaVencimiento!.isNotEmpty ? ' | ${ins.expiryBadgeLabel}' : ''}',
        );
      }
    }
    buf.writeln('============================================================');

    final tag = (bodega != null && bodega.trim().isNotEmpty && bodega != 'Todas')
        ? bodega.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        : 'predio';
    return _finalize(
      filename: 'agrostock_inventario_${tag}_${_todayStamp()}.txt',
      content: buf.toString(),
      format: formatPrintable,
      copyToClipboard: copyToClipboard,
    );
  }
}
