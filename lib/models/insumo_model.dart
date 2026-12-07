enum StockStatusLevel { optimal, warning, critical }

enum ExpiryStatusLevel { none, valid, expiringSoon, expired }

class InsumoModel {
  final String id;
  final String codigo;
  final String nombre;
  final String categoria;
  final String descripcion;
  final double stockActual;
  final double stockMinimo;
  final String unidadMedida;
  final bool requiresDiio; // Trazabilidad sanitaria de aretes DIIO
  final String bodega; // Bodega física de almacenamiento
  final bool activo;
  final String? presentacion; // Ej. Saco 25 kg, Bidón 20 L, Frasco 500 ml
  final String? lote; // Número de lote para control FEFO
  final String? fechaVencimiento; // ISO YYYY-MM-DD (nullable si no vence)
  final int diasResguardoLeche; // Días de resguardo de leche (fármacos lechería)
  final double precioReferencia; // Costo/precio unitario referencial en CLP

  InsumoModel({
    required this.id,
    required this.codigo,
    required this.nombre,
    required this.categoria,
    required this.descripcion,
    required this.stockActual,
    this.stockMinimo = 30.0,
    required this.unidadMedida,
    this.requiresDiio = false,
    this.bodega = 'Bodega Central Moncopulli',
    this.activo = true,
    this.presentacion,
    this.lote,
    this.fechaVencimiento,
    this.diasResguardoLeche = 0,
    this.precioReferencia = 0.0,
  });

  bool get bajoStock => stockActual <= stockMinimo;

  bool get agotado => stockActual <= 0;

  /// Semáforo de 3 niveles según guía de bodega lechera:
  /// - Crítico: Agotado o <= 50% del stock mínimo
  /// - Advertencia: Bajo o igual al stock mínimo
  /// - Óptimo: Sobre stock mínimo
  StockStatusLevel get stockStatus {
    if (stockActual <= 0 || (stockMinimo > 0 && stockActual <= stockMinimo * 0.5)) {
      return StockStatusLevel.critical;
    }
    if (stockActual <= stockMinimo) {
      return StockStatusLevel.warning;
    }
    return StockStatusLevel.optimal;
  }

  String get stockStatusLabel {
    if (agotado) return 'Agotado';
    switch (stockStatus) {
      case StockStatusLevel.critical:
        return 'Crítico';
      case StockStatusLevel.warning:
        return 'Bajo';
      case StockStatusLevel.optimal:
        return 'Óptimo';
    }
  }

  double get nivelStockRatio {
    final maxRef = stockMinimo > 0 ? stockMinimo * 2.0 : 100.0;
    if (stockActual <= 0) return 0.0;
    return (stockActual / maxRef).clamp(0.05, 1.0);
  }

  DateTime? get fechaVencimientoDate {
    if (fechaVencimiento == null || fechaVencimiento!.trim().isEmpty) return null;
    try {
      return DateTime.parse(fechaVencimiento!.trim());
    } catch (_) {
      return null;
    }
  }

  int? get diasParaVencer {
    final exp = fechaVencimientoDate;
    if (exp == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expDay = DateTime(exp.year, exp.month, exp.day);
    return expDay.difference(today).inDays;
  }

  ExpiryStatusLevel get expiryStatus {
    final days = diasParaVencer;
    if (days == null) return ExpiryStatusLevel.none;
    if (days < 0) return ExpiryStatusLevel.expired;
    if (days <= 30) return ExpiryStatusLevel.expiringSoon;
    return ExpiryStatusLevel.valid;
  }

  bool get estaVencido => expiryStatus == ExpiryStatusLevel.expired;

  bool get proximoAVencer => expiryStatus == ExpiryStatusLevel.expiringSoon;

  bool get tieneAlertaVencimiento => estaVencido || proximoAVencer;

  String? get fechaVencimientoFormatted {
    final exp = fechaVencimientoDate;
    if (exp == null) return null;
    final dd = exp.day.toString().padLeft(2, '0');
    final mm = exp.month.toString().padLeft(2, '0');
    return '$dd-$mm-${exp.year}';
  }

  String get expiryBadgeLabel {
    final days = diasParaVencer;
    if (days == null) return 'Sin vencimiento';
    if (days < 0) {
      final absDays = days.abs();
      return absDays == 1 ? 'Vencido hace 1 día' : 'Vencido hace $absDays d';
    }
    if (days == 0) return 'Vence hoy';
    if (days <= 30) return 'Vence en $days d';
    return 'Vigente · ${fechaVencimientoFormatted ?? ''}';
  }

  InsumoModel copyWith({
    String? id,
    String? codigo,
    String? nombre,
    String? categoria,
    String? descripcion,
    double? stockActual,
    double? stockMinimo,
    String? unidadMedida,
    bool? requiresDiio,
    String? bodega,
    bool? activo,
    String? presentacion,
    String? lote,
    String? fechaVencimiento,
    int? diasResguardoLeche,
    double? precioReferencia,
  }) {
    return InsumoModel(
      id: id ?? this.id,
      codigo: codigo ?? this.codigo,
      nombre: nombre ?? this.nombre,
      categoria: categoria ?? this.categoria,
      descripcion: descripcion ?? this.descripcion,
      stockActual: stockActual ?? this.stockActual,
      stockMinimo: stockMinimo ?? this.stockMinimo,
      unidadMedida: unidadMedida ?? this.unidadMedida,
      requiresDiio: requiresDiio ?? this.requiresDiio,
      bodega: bodega ?? this.bodega,
      activo: activo ?? this.activo,
      presentacion: presentacion ?? this.presentacion,
      lote: lote ?? this.lote,
      fechaVencimiento: fechaVencimiento ?? this.fechaVencimiento,
      diasResguardoLeche: diasResguardoLeche ?? this.diasResguardoLeche,
      precioReferencia: precioReferencia ?? this.precioReferencia,
    );
  }

  factory InsumoModel.fromMap(Map<String, dynamic> map) {
    final rawDiio = map['requires_diio'] ?? map['requiresDiio'];
    final rawActivo = map['activo'];
    final rawResguardo = map['dias_resguardo_leche'] ?? map['diasResguardoLeche'] ?? 0;
    final rawPrecio = map['precio_referencia'] ?? map['precioReferencia'] ?? 0.0;
    return InsumoModel(
      id: map['id']?.toString() ?? '',
      codigo: map['codigo'] ?? '',
      nombre: map['nombre'] ?? '',
      categoria: map['categoria'] ?? '',
      descripcion: map['descripcion'] ?? '',
      stockActual: (map['stock_actual'] ?? map['stockActual'] ?? 0).toDouble(),
      stockMinimo: (map['stock_minimo'] ?? map['stockMinimo'] ?? 30.0).toDouble(),
      unidadMedida: map['unidad_medida'] ?? map['unidadMedida'] ?? 'kg',
      requiresDiio: rawDiio == 1 || rawDiio == true,
      bodega: map['bodega'] ?? 'Bodega Central Moncopulli',
      activo: rawActivo == null ? true : (rawActivo == 1 || rawActivo == true),
      presentacion: map['presentacion']?.toString(),
      lote: map['lote']?.toString(),
      fechaVencimiento: (map['fecha_vencimiento'] ?? map['fechaVencimiento'])?.toString(),
      diasResguardoLeche: rawResguardo is int
          ? rawResguardo
          : int.tryParse(rawResguardo.toString()) ?? 0,
      precioReferencia: rawPrecio is num
          ? rawPrecio.toDouble()
          : double.tryParse(rawPrecio.toString()) ?? 0.0,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'codigo': codigo,
      'nombre': nombre,
      'categoria': categoria,
      'descripcion': descripcion,
      'stock_actual': stockActual,
      'stock_minimo': stockMinimo,
      'unidad_medida': unidadMedida,
      'requires_diio': requiresDiio ? 1 : 0,
      'bodega': bodega,
      'activo': activo ? 1 : 0,
      'presentacion': presentacion,
      'lote': lote,
      'fecha_vencimiento': fechaVencimiento,
      'dias_resguardo_leche': diasResguardoLeche,
      'precio_referencia': precioReferencia,
    };
  }
}
