import 'package:uuid/uuid.dart';

/// Ítem individual dentro de un documento de compra/recepción de insumos.
class CompraItemModel {
  final String insumoId;
  final String insumoCodigo;
  final String insumoNombre;
  final double cantidad;
  final String unidadMedida;
  final double costoUnitario;
  final double subtotal;
  final String? lote;
  final String? fechaVencimiento;

  CompraItemModel({
    required this.insumoId,
    required this.insumoCodigo,
    required this.insumoNombre,
    required this.cantidad,
    required this.unidadMedida,
    required this.costoUnitario,
    double? subtotal,
    this.lote,
    this.fechaVencimiento,
  }) : subtotal = subtotal ?? (cantidad * costoUnitario);

  CompraItemModel copyWith({
    String? insumoId,
    String? insumoCodigo,
    String? insumoNombre,
    double? cantidad,
    String? unidadMedida,
    double? costoUnitario,
    double? subtotal,
    String? lote,
    String? fechaVencimiento,
  }) {
    final nextQty = cantidad ?? this.cantidad;
    final nextCost = costoUnitario ?? this.costoUnitario;
    return CompraItemModel(
      insumoId: insumoId ?? this.insumoId,
      insumoCodigo: insumoCodigo ?? this.insumoCodigo,
      insumoNombre: insumoNombre ?? this.insumoNombre,
      cantidad: nextQty,
      unidadMedida: unidadMedida ?? this.unidadMedida,
      costoUnitario: nextCost,
      subtotal: subtotal ?? (nextQty * nextCost),
      lote: lote ?? this.lote,
      fechaVencimiento: fechaVencimiento ?? this.fechaVencimiento,
    );
  }

  Map<String, dynamic> toMap({String? compraId}) {
    return {
      if (compraId != null) 'compra_id': compraId,
      'insumo_id': insumoId,
      'insumo_codigo': insumoCodigo,
      'insumo_nombre': insumoNombre,
      'cantidad': cantidad,
      'unidad_medida': unidadMedida,
      'costo_unitario': costoUnitario,
      'subtotal': subtotal,
      'lote': lote,
      'fecha_vencimiento': fechaVencimiento,
    };
  }

  factory CompraItemModel.fromMap(Map<String, dynamic> map) {
    final qty = _toDouble(map['cantidad']);
    final cost = _toDouble(map['costo_unitario'] ?? map['costoUnitario']);
    final rawSub = map['subtotal'];
    final sub = rawSub == null ? (qty * cost) : _toDouble(rawSub);
    return CompraItemModel(
      insumoId: (map['insumo_id'] ?? map['insumoId'] ?? '').toString(),
      insumoCodigo: (map['insumo_codigo'] ?? map['insumoCodigo'] ?? '').toString(),
      insumoNombre: (map['insumo_nombre'] ?? map['insumoNombre'] ?? '').toString(),
      cantidad: qty,
      unidadMedida: (map['unidad_medida'] ?? map['unidadMedida'] ?? 'kg').toString(),
      costoUnitario: cost,
      subtotal: sub,
      lote: map['lote']?.toString(),
      fechaVencimiento: (map['fecha_vencimiento'] ?? map['fechaVencimiento'])?.toString(),
    );
  }

  Map<String, dynamic> toApiPayload() {
    final parsedId = int.tryParse(insumoId.trim());
    return {
      if (parsedId != null && parsedId >= 1) 'id_producto': parsedId,
      'insumo_id': insumoId,
      'insumo_codigo': insumoCodigo,
      'cantidad': cantidad,
      'costo_unitario': costoUnitario,
      if (lote != null && lote!.trim().isNotEmpty) 'lote': lote!.trim().toUpperCase(),
      if (fechaVencimiento != null && fechaVencimiento!.trim().isNotEmpty)
        'fecha_vencimiento': fechaVencimiento!.trim(),
    };
  }
}

/// Documento de compra / recepción de mercadería (Factura, Boleta o Guía de Despacho).
class CompraModel {
  final String id;
  final String proveedor;
  final String tipoDocumento;
  final String numeroFolio;
  final double montoTotal;
  final String fecha;
  final String rutUsuario;
  final String syncStatus;
  final List<CompraItemModel> items;

  CompraModel({
    String? id,
    required this.proveedor,
    required this.tipoDocumento,
    required this.numeroFolio,
    double? montoTotal,
    String? fecha,
    required this.rutUsuario,
    this.syncStatus = 'PENDIENTE',
    this.items = const [],
  })  : id = (id == null || id.trim().isEmpty) ? const Uuid().v4() : id,
        fecha = (fecha == null || fecha.trim().isEmpty)
            ? DateTime.now().toIso8601String()
            : fecha,
        montoTotal = montoTotal ??
            items.fold<double>(0.0, (acc, item) => acc + item.subtotal);

  String get documentoReferencia => '${tipoDocumento.trim()} ${numeroFolio.trim()}'.trim();

  CompraModel copyWith({
    String? id,
    String? proveedor,
    String? tipoDocumento,
    String? numeroFolio,
    double? montoTotal,
    String? fecha,
    String? rutUsuario,
    String? syncStatus,
    List<CompraItemModel>? items,
  }) {
    final nextItems = items ?? this.items;
    return CompraModel(
      id: id ?? this.id,
      proveedor: proveedor ?? this.proveedor,
      tipoDocumento: tipoDocumento ?? this.tipoDocumento,
      numeroFolio: numeroFolio ?? this.numeroFolio,
      montoTotal: montoTotal ?? this.montoTotal,
      fecha: fecha ?? this.fecha,
      rutUsuario: rutUsuario ?? this.rutUsuario,
      syncStatus: syncStatus ?? this.syncStatus,
      items: nextItems,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'proveedor': proveedor,
      'tipo_documento': tipoDocumento,
      'numero_folio': numeroFolio,
      'monto_total': montoTotal,
      'fecha': fecha,
      'rut_usuario': rutUsuario,
      'sync_status': syncStatus,
    };
  }

  factory CompraModel.fromMap(
    Map<String, dynamic> map, {
    List<CompraItemModel>? items,
  }) {
    final rawItems = map['items'];
    final parsedItems = items ??
        (rawItems is List
            ? rawItems
                .whereType<Map>()
                .map((e) => CompraItemModel.fromMap(Map<String, dynamic>.from(e)))
                .toList()
            : const <CompraItemModel>[]);

    return CompraModel(
      id: map['id']?.toString(),
      proveedor: (map['proveedor'] ?? '').toString(),
      tipoDocumento: (map['tipo_documento'] ?? map['tipoDocumento'] ?? 'FACTURA').toString(),
      numeroFolio: (map['numero_folio'] ?? map['numeroFolio'] ?? '').toString(),
      montoTotal: _toDouble(map['monto_total'] ?? map['montoTotal']),
      fecha: map['fecha']?.toString(),
      rutUsuario: (map['rut_usuario'] ?? map['rutUsuario'] ?? '').toString(),
      syncStatus: (map['sync_status'] ?? map['syncStatus'] ?? 'PENDIENTE').toString(),
      items: parsedItems,
    );
  }

  Map<String, dynamic> toApiPayload() {
    return {
      'id_transaccion_local': id,
      'proveedor_nombre': proveedor.trim(),
      'tipo_documento': tipoDocumento.trim(),
      'numero_folio': numeroFolio.trim(),
      'monto_total': montoTotal,
      'fecha': fecha,
      'items': items.map((e) => e.toApiPayload()).toList(),
    };
  }
}

double _toDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString()) ?? 0.0;
}
