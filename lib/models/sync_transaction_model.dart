import 'package:uuid/uuid.dart';

class SyncTransactionModel {
  final String clientUuid; // Identificador único UUID v4 para idempotencia
  final String insumoId;
  final String insumoCodigo;
  final String insumoNombre;
  final String tipoMovimiento; // "EGRESO", "INGRESO", "TRASPASO" o "RETIRO"
  final double cantidad;
  final String unidadMedida;
  final String observacion;
  final String? diio; // Arete DIIO obligatorio para fármacos/ganado
  final String? documentoReferencia; // Guía de despacho para ingresos
  final String fechaLocal; // ISO-8601
  final String rutUsuario;
  String syncStatus; // "PENDIENTE", "SINCRONIZADO", "ERROR"
  String? serverId;
  String? errorMensaje;
  final int intentos;
  final double? stockResultante;
  final String? centroCosto; // Ej. Sala de Ordeña, Ternerera, Potreros
  final String? lote; // Lote FEFO asociado al movimiento
  final String? bodegaDestino; // Solo para TRASPASO

  SyncTransactionModel({
    String? clientUuid,
    required this.insumoId,
    required this.insumoCodigo,
    required this.insumoNombre,
    required this.tipoMovimiento,
    required this.cantidad,
    required this.unidadMedida,
    this.observacion = '',
    this.diio,
    this.documentoReferencia,
    String? fechaLocal,
    required this.rutUsuario,
    this.syncStatus = 'PENDIENTE',
    this.serverId,
    this.errorMensaje,
    this.intentos = 0,
    this.stockResultante,
    this.centroCosto,
    this.lote,
    this.bodegaDestino,
  })  : clientUuid = clientUuid ?? const Uuid().v4(),
        fechaLocal = fechaLocal ?? DateTime.now().toIso8601String();

  bool get isIngreso => tipoMovimiento.toUpperCase() == 'INGRESO';
  bool get isTraspaso => tipoMovimiento.toUpperCase() == 'TRASPASO';
  bool get isAjuste => tipoMovimiento.toUpperCase() == 'AJUSTE';
  bool get isSalida => !isIngreso && !isTraspaso && !isAjuste;

  String get shortUuid {
    if (clientUuid.length <= 10) return clientUuid;
    return '${clientUuid.substring(0, 4)}…${clientUuid.substring(clientUuid.length - 4)}';
  }

  Map<String, dynamic> toMap() {
    return {
      'client_uuid': clientUuid,
      'insumo_id': insumoId,
      'insumo_codigo': insumoCodigo,
      'insumo_nombre': insumoNombre,
      'tipo_movimiento': tipoMovimiento,
      'cantidad': cantidad,
      'unidad_medida': unidadMedida,
      'observacion': observacion,
      'diio': diio,
      'documento_referencia': documentoReferencia,
      'fecha_local': fechaLocal,
      'rut_usuario': rutUsuario,
      'sync_status': syncStatus,
      'server_id': serverId,
      'error_mensaje': errorMensaje,
      'intentos': intentos,
      'stock_resultante': stockResultante,
      'centro_costo': centroCosto,
      'lote': lote,
      'bodega_destino': bodegaDestino,
    };
  }

  factory SyncTransactionModel.fromMap(Map<String, dynamic> map) {
    final rawStockRes = map['stock_resultante'];
    return SyncTransactionModel(
      clientUuid: map['client_uuid'],
      insumoId: map['insumo_id']?.toString() ?? '',
      insumoCodigo: map['insumo_codigo'] ?? '',
      insumoNombre: map['insumo_nombre'] ?? '',
      tipoMovimiento: map['tipo_movimiento'] ?? 'RETIRO',
      cantidad: (map['cantidad'] ?? 0).toDouble(),
      unidadMedida: map['unidad_medida'] ?? 'kg',
      observacion: map['observacion'] ?? '',
      diio: map['diio'],
      documentoReferencia: map['documento_referencia'],
      fechaLocal: map['fecha_local'],
      rutUsuario: map['rut_usuario'] ?? '',
      syncStatus: map['sync_status'] ?? 'PENDIENTE',
      serverId: map['server_id'],
      errorMensaje: map['error_mensaje'],
      intentos: (map['intentos'] ?? 0) is int
          ? (map['intentos'] ?? 0) as int
          : int.tryParse(map['intentos'].toString()) ?? 0,
      stockResultante: rawStockRes == null ? null : (rawStockRes as num).toDouble(),
      centroCosto: map['centro_costo']?.toString(),
      lote: map['lote']?.toString(),
      bodegaDestino: map['bodega_destino']?.toString(),
    );
  }

  // Payload listo para enviar al endpoint batch de FastAPI (con fallback SKU y DIIO canónico CL-XXXXXXXXX)
  Map<String, dynamic> toApiPayload() {
    String composedObs = observacion;
    if (centroCosto != null && centroCosto!.trim().isNotEmpty) {
      if (composedObs.trim().isEmpty) {
        composedObs = centroCosto!.trim();
      } else if (!composedObs.toLowerCase().contains(centroCosto!.trim().toLowerCase())) {
        composedObs = '${centroCosto!.trim()} · $composedObs';
      }
    }

    String? canonicalDiio;
    if (diio != null && diio!.trim().isNotEmpty) {
      final digits = diio!.replaceAll(RegExp(r'[^0-9]'), '');
      canonicalDiio = digits.length == 9 ? 'CL-$digits' : diio!.trim().toUpperCase();
    }

    return {
      'client_transaction_id': clientUuid,
      'insumo_id': insumoId,
      'insumo_codigo': insumoCodigo,
      'tipo_movimiento': tipoMovimiento,
      'cantidad': cantidad,
      'observacion': composedObs,
      'diio': canonicalDiio,
      'documento_referencia': documentoReferencia,
      'fecha_movimiento': fechaLocal,
      if (bodegaDestino != null && bodegaDestino!.trim().isNotEmpty)
        'bodega_destino': bodegaDestino,
    };
  }
}
