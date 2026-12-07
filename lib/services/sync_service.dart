import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import '../core/constants/api_constants.dart';
import '../core/database/database_helper.dart';
import '../models/compra_model.dart';
import '../models/insumo_model.dart';
import 'auth_service.dart';

class SyncResult {
  final bool success;
  final int totalProcesados;
  final int totalRechazados;
  final String mensaje;

  SyncResult({
    required this.success,
    required this.totalProcesados,
    this.totalRechazados = 0,
    required this.mensaje,
  });
}

class ApiActionResult {
  final bool ok;
  final int? statusCode;
  final String message;
  final dynamic data;

  ApiActionResult({
    required this.ok,
    this.statusCode,
    required this.message,
    this.data,
  });
}

class SyncService {
  static final SyncService instance = SyncService._init();
  SyncService._init();

  /// Wrapper HTTP autenticado con refresco automático de JWT ante 401.
  Future<http.Response> _sendAuthorized(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
  ) async {
    var response = await requestFn(AuthService.instance.authHeaders);
    if (response.statusCode == 401) {
      final refreshed = await AuthService.instance.refreshSession();
      if (refreshed) {
        response = await requestFn(AuthService.instance.authHeaders);
      }
    }
    return response;
  }

  /// Resuelve id_bodega e id_categoria reales desde el servidor (con fallback seguro).
  Future<({int idBodega, int idCategoria})> _resolveCatalogForeignKeys({
    required String bodegaNombre,
    required String categoriaNombre,
    required bool requiresDiio,
  }) async {
    int idBodega = 1;
    int idCategoria = requiresDiio ? 4 : 1;

    try {
      final bodResp = await _sendAuthorized(
        (h) => http
            .get(Uri.parse('${ApiConstants.baseUrl}${ApiConstants.bodegas}'), headers: h)
            .timeout(const Duration(seconds: 4)),
      );
      if (bodResp.statusCode == 200) {
        final List<dynamic> list = jsonDecode(bodResp.body);
        for (final item in list) {
          if (item['nombre'].toString().toLowerCase() == bodegaNombre.trim().toLowerCase()) {
            idBodega = (item['id_bodega'] as num).toInt();
            break;
          }
        }
      }
    } catch (_) {}

    try {
      final catResp = await _sendAuthorized(
        (h) => http
            .get(Uri.parse('${ApiConstants.baseUrl}${ApiConstants.categorias}'), headers: h)
            .timeout(const Duration(seconds: 4)),
      );
      if (catResp.statusCode == 200) {
        final List<dynamic> list = jsonDecode(catResp.body);
        for (final item in list) {
          if (item['nombre'].toString().toLowerCase() == categoriaNombre.trim().toLowerCase()) {
            idCategoria = (item['id_categoria'] as num).toInt();
            break;
          }
        }
      }
    } catch (_) {}

    return (idBodega: idBodega, idCategoria: idCategoria);
  }

  /// Crea un producto en FastAPI y devuelve el modelo con el `id_producto` canónico del servidor.
  Future<ApiActionResult> crearProductoRemoto({
    required String codigoSku,
    required String nombre,
    required String categoria,
    required String descripcion,
    required double stockActual,
    required double stockMinimo,
    required String unidadMedida,
    required bool requiresDiio,
    required String bodega,
  }) async {
    try {
      final fk = await _resolveCatalogForeignKeys(
        bodegaNombre: bodega,
        categoriaNombre: categoria,
        requiresDiio: requiresDiio,
      );

      final skuClean = codigoSku.trim().toUpperCase();
      final body = jsonEncode({
        'id_bodega': fk.idBodega,
        'id_categoria': fk.idCategoria,
        'codigo_sku': skuClean.isEmpty || skuClean == 'AUTO' ? 'AUTO' : skuClean,
        'descripcion': nombre.trim(),
        'detalle_tecnico': descripcion.trim().isEmpty ? '$categoria en $bodega' : descripcion.trim(),
        'stock_actual': stockActual,
        'stock_minimo': stockMinimo,
        'unidad_medida': unidadMedida,
      });

      final resp = await _sendAuthorized(
        (h) => http
            .post(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.insumos}'),
              headers: h,
              body: body,
            )
            .timeout(const Duration(seconds: 8)),
      );

      if (resp.statusCode == 201 || resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        return ApiActionResult(
          ok: true,
          statusCode: resp.statusCode,
          message: 'Producto sincronizado con el servidor.',
          data: InsumoModel.fromMap(data),
        );
      }
      String detail = 'Error HTTP ${resp.statusCode}';
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['detail'] != null) detail = err['detail'].toString();
      } catch (_) {}
      return ApiActionResult(ok: false, statusCode: resp.statusCode, message: detail);
    } catch (_) {
      return ApiActionResult(
        ok: false,
        message: 'Sin conexión: el producto quedó guardado localmente y se subirá al reconectar.',
      );
    }
  }

  /// Actualiza un producto (incluyendo archivar/restaurar) en FastAPI con refresco de token.
  Future<ApiActionResult> actualizarProductoRemoto(InsumoModel insumo) async {
    try {
      final fk = await _resolveCatalogForeignKeys(
        bodegaNombre: insumo.bodega,
        categoriaNombre: insumo.categoria,
        requiresDiio: insumo.requiresDiio,
      );

      final body = jsonEncode({
        'descripcion': insumo.nombre,
        'detalle_tecnico': insumo.descripcion,
        'stock_minimo': insumo.stockMinimo,
        'unidad_medida': insumo.unidadMedida,
        'id_bodega': fk.idBodega,
        'id_categoria': fk.idCategoria,
        'activo': insumo.activo,
      });

      final resp = await _sendAuthorized(
        (h) => http
            .patch(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.insumoDetail}${insumo.id}'),
              headers: h,
              body: body,
            )
            .timeout(const Duration(seconds: 7)),
      );

      if (resp.statusCode == 200) {
        return ApiActionResult(ok: true, statusCode: 200, message: 'Producto actualizado en servidor.');
      }
      return ApiActionResult(
        ok: false,
        statusCode: resp.statusCode,
        message: 'No se pudo actualizar en servidor (HTTP ${resp.statusCode}).',
      );
    } catch (_) {
      return ApiActionResult(ok: false, message: 'Cambio guardado localmente (sin conexión).');
    }
  }

  /// Sube cualquier producto creado localmente en modo offline (`synced = 0`)
  /// y remapea su `id` local al `id_producto` canónico del servidor (tanto en `insumos` como en `sync_queue`).
  Future<int> sincronizarProductosLocalesPendientes() async {
    final unsynced = await DatabaseHelper.instance.getInsumosNoSincronizados();
    if (unsynced.isEmpty) return 0;

    int syncedCount = 0;
    for (final item in unsynced) {
      final res = await crearProductoRemoto(
        codigoSku: item.codigo,
        nombre: item.nombre,
        categoria: item.categoria,
        descripcion: item.descripcion,
        stockActual: item.stockActual,
        stockMinimo: item.stockMinimo,
        unidadMedida: item.unidadMedida,
        requiresDiio: item.requiresDiio,
        bodega: item.bodega,
      );

      if (res.ok && res.data is InsumoModel) {
        final serverInsumo = res.data as InsumoModel;
        await DatabaseHelper.instance.marcarInsumoSincronizadoYRemapear(
          oldLocalId: item.id,
          serverId: serverInsumo.id,
          serverCodigo: serverInsumo.codigo,
        );
        syncedCount++;
      } else if (res.statusCode == 409) {
        // El SKU ya existía en el servidor: reconciliar buscando su ID real
        await sincronizarCatalogoDesdeApi();
        final matched = await DatabaseHelper.instance.getInsumoByCodigo(item.codigo);
        if (matched != null && matched.id != item.id) {
          await DatabaseHelper.instance.marcarInsumoSincronizadoYRemapear(
            oldLocalId: item.id,
            serverId: matched.id,
            serverCodigo: matched.codigo,
          );
          syncedCount++;
        }
      }
    }
    return syncedCount;
  }

  /// Sube cualquier compra registrada offline (`sync_status = 'PENDIENTE'`) a `/api/v1/compras`.
  Future<int> sincronizarComprasPendientes() async {
    final pendientes = await DatabaseHelper.instance.getComprasPendientes();
    if (pendientes.isEmpty) return 0;

    int syncedCount = 0;
    for (final compra in pendientes) {
      final res = await registrarCompraRemota(compra);
      if (res.ok) {
        syncedCount++;
      }
    }
    return syncedCount;
  }

  /// Ejecuta la sincronización completa:
  /// 1. Sube productos creados offline y remapea sus IDs.
  /// 2. Sube compras pendientes registradas offline.
  /// 3. Envía el lote de movimientos pendientes (`intentos < 5`) a `/api/v1/sync/batch`.
  Future<SyncResult> sincronizarColaPendiente() async {
    if (!AuthService.instance.hasRemoteSession) {
      return SyncResult(
        success: false,
        totalProcesados: 0,
        mensaje: 'Sesión offline sin token JWT. Inicia sesión con red para sincronizar.',
      );
    }

    // 1. Subir compras y productos locales pendientes antes de enviar movimientos
    final productosSubidos = await sincronizarProductosLocalesPendientes();
    final comprasSubidas = await sincronizarComprasPendientes();

    final pendientes = await DatabaseHelper.instance.getTransaccionesPendientes();
    if (pendientes.isEmpty) {
      final totalExtra = productosSubidos + comprasSubidas;
      final partes = <String>[
        if (productosSubidos > 0) '$productosSubidos producto(s)',
        if (comprasSubidas > 0) '$comprasSubidas compra(s)',
      ];
      return SyncResult(
        success: true,
        totalProcesados: totalExtra,
        mensaje: partes.isNotEmpty
            ? 'Se sincronizaron ${partes.join(' y ')} pendiente(s).'
            : 'No hay transacciones pendientes por sincronizar.',
      );
    }

    final payload = {
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'transacciones': pendientes.map((t) => t.toApiPayload()).toList(),
    };

    try {
      final response = await _sendAuthorized(
        (h) => http
            .post(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.syncBatch}'),
              headers: h,
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 10)),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        final confirmados = data['procesados'] as List<dynamic>? ?? [];
        final rechazados = data['rechazados'] as List<dynamic>? ?? [];

        for (var c in confirmados) {
          final clientUuid = c['client_transaction_id']?.toString() ?? '';
          final serverId = c['server_transaction_id']?.toString() ?? 'SERVER-OK';
          if (clientUuid.isNotEmpty) {
            await DatabaseHelper.instance.marcarTransaccionSincronizada(clientUuid, serverId);
          }
        }

        for (var r in rechazados) {
          final clientUuid = r['client_transaction_id']?.toString() ?? '';
          final statusCode = (r['status_code'] as num?)?.toInt() ?? 400;
          final detail = r['detail']?.toString() ?? 'Rechazado por el servidor';
          final isPermanent = statusCode == 400 || statusCode == 403 || statusCode == 404 || statusCode == 422;
          if (clientUuid.isNotEmpty) {
            await DatabaseHelper.instance.marcarTransaccionError(
              clientUuid,
              detail,
              permanent: isPermanent,
            );
          }
        }

        return SyncResult(
          success: rechazados.isEmpty,
          totalProcesados: confirmados.length + comprasSubidas,
          totalRechazados: rechazados.length,
          mensaje: rechazados.isEmpty
              ? 'Se sincronizaron con éxito ${confirmados.length} operaciones.'
              : 'Sincronizadas: ${confirmados.length}. Rechazadas: ${rechazados.length}.',
        );
      } else if (response.statusCode == 401) {
        return SyncResult(
          success: false,
          totalProcesados: 0,
          mensaje: 'Sesión expirada. Vuelve a iniciar sesión para sincronizar.',
        );
      } else {
        String detail = 'Error del servidor: Código ${response.statusCode}';
        try {
          final err = jsonDecode(response.body);
          if (err is Map && err['detail'] != null) {
            detail = 'Servidor (${response.statusCode}): ${err['detail']}';
          }
        } catch (_) {}
        return SyncResult(
          success: false,
          totalProcesados: 0,
          mensaje: detail,
        );
      }
    } catch (_) {
      return SyncResult(
        success: false,
        totalProcesados: 0,
        mensaje: 'Sin conexión con el servidor FastAPI. Las transacciones siguen seguras en SQLite.',
      );
    }
  }

  /// Actualiza el catálogo local de SQLite desde FastAPI:
  /// - Con refresco automático de JWT ante 401
  /// - Preserva metadatos FEFO locales (presentación, lote, vencimiento, resguardo)
  /// - Aplica los deltas de stock de movimientos PENDIENTE para no pisar trabajo offline.
  Future<bool> sincronizarCatalogoDesdeApi() async {
    if (!AuthService.instance.hasRemoteSession) return false;

    try {
      final response = await _sendAuthorized(
        (h) => http
            .get(Uri.parse('${ApiConstants.baseUrl}${ApiConstants.insumos}'), headers: h)
            .timeout(const Duration(seconds: 7)),
      );

      if (response.statusCode == 200) {
        final List<dynamic> list = jsonDecode(response.body);
        final db = await DatabaseHelper.instance.database;
        final pendingDeltas = await DatabaseHelper.instance.getPendingStockDeltasByInsumo();
        final pendingOverrides = await DatabaseHelper.instance.getPendingStockOverridesByInsumo();
        final serverIds = <String>{};

        for (var item in list) {
          final idStr = item['id'].toString();
          serverIds.add(idStr);
          final existing = await DatabaseHelper.instance.getInsumoById(idStr) ??
              await DatabaseHelper.instance.getInsumoByCodigo(item['codigo']?.toString() ?? '');

          final remoteStock = (item['stock_actual'] ?? 0).toDouble();
          final localDelta = pendingDeltas[idStr] ?? 0.0;
          final baseStock = pendingOverrides.containsKey(idStr)
              ? pendingOverrides[idStr]!
              : (remoteStock + localDelta);
          final effectiveStock = baseStock.clamp(0.0, 999999999.0);

          final rawPrecio = item['precio_referencia'];
          final serverPrecio = rawPrecio is num
              ? rawPrecio.toDouble()
              : double.tryParse(rawPrecio?.toString() ?? '');
          final effectivePrecio = (serverPrecio != null && serverPrecio > 0)
              ? serverPrecio
              : (existing?.precioReferencia ?? 0.0);

          final rawResguardo = item['dias_resguardo_leche'];
          final parsedResguardo = rawResguardo is int
              ? rawResguardo
              : int.tryParse(rawResguardo?.toString() ?? '');

          final insumo = InsumoModel(
            id: idStr,
            codigo: item['codigo'] ?? '',
            nombre: item['nombre'] ?? '',
            categoria: item['categoria'] ?? '',
            descripcion: item['descripcion'] ?? '',
            stockActual: effectiveStock,
            stockMinimo: (item['stock_minimo'] ?? 30.0).toDouble(),
            unidadMedida: item['unidad_medida'] ?? 'kg',
            requiresDiio: item['requires_diio'] == true,
            bodega: item['bodega'] ?? 'Bodega Central Moncopulli',
            presentacion: item['presentacion']?.toString() ?? existing?.presentacion,
            lote: item['lote']?.toString() ?? existing?.lote,
            fechaVencimiento: item['fecha_vencimiento']?.toString() ?? existing?.fechaVencimiento,
            diasResguardoLeche: parsedResguardo ?? existing?.diasResguardoLeche ?? 0,
            precioReferencia: effectivePrecio,
          );
          final rowMap = insumo.toMap();
          rowMap['synced'] = 1;
          await db.insert(
            'insumos',
            rowMap,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }

        // Limpiar ítems semilla obsoletos marcados como synced=1 que ya no existen en el servidor
        // (nunca toca productos creados offline con synced=0)
        if (serverIds.isNotEmpty) {
          final placeholders = List.filled(serverIds.length, '?').join(',');
          await db.delete(
            'insumos',
            where: 'synced = 1 AND id NOT IN ($placeholders)',
            whereArgs: serverIds.toList(),
          );
        }

        await DatabaseHelper.instance.refreshReactiveCounters(notifyVersion: true);
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Descarga el maestro de animales (DIIO) desde FastAPI y lo actualiza en SQLite.
  Future<bool> sincronizarAnimalesDesdeApi() async {
    if (!AuthService.instance.hasRemoteSession) return false;

    try {
      final resp = await _sendAuthorized(
        (h) => http
            .get(Uri.parse('${ApiConstants.baseUrl}${ApiConstants.animalesList}'), headers: h)
            .timeout(const Duration(seconds: 7)),
      );

      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        final rawList = decoded is List
            ? decoded
            : (decoded is Map ? (decoded['animales'] ?? decoded['items'] ?? []) : []);
        final animales = rawList
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        await DatabaseHelper.instance.syncAnimalesDesdeLista(animales);
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Descarga los últimos movimientos desde FastAPI y los inserta en `sync_queue`
  /// con estado SINCRONIZADO para reflejar tratamientos de otros dispositivos.
  Future<bool> sincronizarMovimientosDesdeApi() async {
    if (!AuthService.instance.hasRemoteSession) return false;

    try {
      final resp = await _sendAuthorized(
        (h) => http
            .get(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.movimientos}?limit=100'),
              headers: h,
            )
            .timeout(const Duration(seconds: 7)),
      );
      if (resp.statusCode != 200) return false;

      final decoded = jsonDecode(resp.body);
      final rawList = decoded is List
          ? decoded
          : (decoded is Map ? (decoded['movimientos'] ?? decoded['items'] ?? []) : []);
      final rows = rawList
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final insumos = await DatabaseHelper.instance.getAllInsumos(includeInactive: true);
      final insumoById = <String, InsumoModel>{for (final i in insumos) i.id: i};

      final animalIdToDiio = <String, String>{};
      final needsAnimalMapping = rows.any(
        (r) =>
            r['id_animal'] != null &&
            r['id_animal'].toString().isNotEmpty &&
            r['diio'] == null,
      );
      if (needsAnimalMapping) {
        try {
          final animResp = await _sendAuthorized(
            (h) => http
                .get(
                  Uri.parse('${ApiConstants.baseUrl}${ApiConstants.animalesList}'),
                  headers: h,
                )
                .timeout(const Duration(seconds: 7)),
          );
          if (animResp.statusCode == 200) {
            final animDecoded = jsonDecode(animResp.body);
            final animRaw = animDecoded is List
                ? animDecoded
                : (animDecoded is Map
                    ? (animDecoded['animales'] ?? animDecoded['items'] ?? [])
                    : []);
            for (final a in animRaw) {
              if (a is! Map) continue;
              final idAnimal = (a['id_animal'] ?? a['id'])?.toString() ?? '';
              final diio = (a['diio'] ?? '').toString().trim();
              if (idAnimal.isNotEmpty && diio.isNotEmpty) {
                animalIdToDiio[idAnimal] = diio;
              }
            }
          }
        } catch (_) {}
      }

      await DatabaseHelper.instance.syncMovimientosDesdeServidor(
        rows,
        insumoById,
        animalIdToDiio,
      );
      return true;
    } catch (_) {}
    return false;
  }

  /// Envía una compra/recepción registrada al endpoint `/api/v1/compras`.
  Future<ApiActionResult> registrarCompraRemota(CompraModel compra) async {
    if (!AuthService.instance.hasRemoteSession) {
      return ApiActionResult(
        ok: false,
        message: 'Sesión offline sin token JWT. La compra quedó guardada localmente.',
      );
    }

    try {
      final resp = await _sendAuthorized(
        (h) => http
            .post(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.compras}'),
              headers: h,
              body: jsonEncode(compra.toApiPayload()),
            )
            .timeout(const Duration(seconds: 10)),
      );

      if (resp.statusCode == 200 || resp.statusCode == 201) {
        dynamic decoded;
        try {
          decoded = jsonDecode(resp.body);
        } catch (_) {}
        await DatabaseHelper.instance.marcarCompraSincronizada(compra.id);
        return ApiActionResult(
          ok: true,
          statusCode: resp.statusCode,
          message: 'Compra sincronizada con el servidor.',
          data: decoded,
        );
      }

      String detail = 'Error HTTP ${resp.statusCode}';
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['detail'] != null) detail = err['detail'].toString();
      } catch (_) {}
      return ApiActionResult(ok: false, statusCode: resp.statusCode, message: detail);
    } catch (_) {
      return ApiActionResult(
        ok: false,
        message: 'Sin conexión: la compra quedó guardada localmente.',
      );
    }
  }

  /// Sincronización de creación/actualización de usuarios Admin hacia FastAPI.
  Future<ApiActionResult> crearUsuarioRemoto({
    required String rut,
    required String nombre,
    required String rol,
    required String pin,
  }) async {
    try {
      final resp = await _sendAuthorized(
        (h) => http
            .post(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.adminUsuarios}'),
              headers: h,
              body: jsonEncode({
                'identificador': rut.replaceAll('.', '').replaceAll('-', '').trim().toUpperCase(),
                'nombre_completo': nombre.trim(),
                'pin': pin.trim(),
                'nombre_rol': rol,
              }),
            )
            .timeout(const Duration(seconds: 7)),
      );
      if (resp.statusCode == 201 || resp.statusCode == 200) {
        return ApiActionResult(ok: true, statusCode: resp.statusCode, message: 'Usuario creado en servidor.');
      }
      return ApiActionResult(
        ok: false,
        statusCode: resp.statusCode,
        message: 'Servidor respondió HTTP ${resp.statusCode}.',
      );
    } catch (_) {
      return ApiActionResult(ok: false, message: 'Guardado en SQLite local (sin conexión).');
    }
  }

  /// Actualiza estado, PIN o rol de un usuario en FastAPI buscando `id_usuario` por identificador normalizado.
  Future<ApiActionResult> actualizarUsuarioRemoto({
    required String rut,
    bool? activo,
    String? pin,
    String? nombreRol,
  }) async {
    if (!AuthService.instance.hasRemoteSession) {
      return ApiActionResult(
        ok: false,
        message: 'Guardado en SQLite local (sin sesión remota).',
      );
    }

    try {
      final target = AuthService.instance.normalizeRut(rut);
      final listResp = await _sendAuthorized(
        (h) => http
            .get(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.adminUsuarios}'),
              headers: h,
            )
            .timeout(const Duration(seconds: 7)),
      );
      if (listResp.statusCode != 200) {
        return ApiActionResult(
          ok: false,
          statusCode: listResp.statusCode,
          message: 'No se pudo consultar usuarios (HTTP ${listResp.statusCode}).',
        );
      }

      final decoded = jsonDecode(listResp.body);
      final list = decoded is List
          ? decoded
          : (decoded is Map ? (decoded['usuarios'] ?? decoded['items'] ?? []) : []);
      String? idUsuario;
      for (final item in list) {
        if (item is! Map) continue;
        final ident = AuthService.instance.normalizeRut(
          (item['identificador'] ?? item['rut'] ?? '').toString(),
        );
        if (ident == target) {
          idUsuario = (item['id_usuario'] ?? item['id'])?.toString();
          break;
        }
      }

      if (idUsuario == null || idUsuario.isEmpty) {
        return ApiActionResult(
          ok: false,
          statusCode: 404,
          message: 'Usuario no encontrado en el servidor.',
        );
      }

      final body = <String, dynamic>{};
      if (activo != null) body['activo'] = activo;
      if (pin != null && pin.trim().isNotEmpty) body['pin'] = pin.trim();
      if (nombreRol != null && nombreRol.trim().isNotEmpty) {
        body['nombre_rol'] = nombreRol.trim();
      }

      final resp = await _sendAuthorized(
        (h) => http
            .patch(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.adminUsuarios}/$idUsuario'),
              headers: h,
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 7)),
      );

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return ApiActionResult(
          ok: true,
          statusCode: resp.statusCode,
          message: 'Usuario actualizado en servidor.',
        );
      }
      String detail = 'Servidor respondió HTTP ${resp.statusCode}.';
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['detail'] != null) detail = err['detail'].toString();
      } catch (_) {}
      return ApiActionResult(ok: false, statusCode: resp.statusCode, message: detail);
    } catch (_) {
      return ApiActionResult(
        ok: false,
        message: 'Guardado en SQLite local (sin conexión).',
      );
    }
  }

  /// Solicitud pública de cuenta (sin Authorization); queda PENDIENTE de aprobación admin.
  Future<ApiActionResult> solicitarCuentaRemota({
    required String rut,
    required String nombre,
    required String rol,
    required String pin,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}${ApiConstants.registerRequest}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'identificador': AuthService.instance.normalizeRut(rut),
              'nombre_completo': nombre.trim(),
              'pin': pin.trim(),
              'nombre_rol': rol,
            }),
          )
          .timeout(const Duration(seconds: 7));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return ApiActionResult(
          ok: true,
          statusCode: resp.statusCode,
          message: 'Solicitud enviada al servidor.',
        );
      }
      String detail = 'Servidor respondió HTTP ${resp.statusCode}.';
      try {
        final err = jsonDecode(resp.body);
        if (err is Map && err['detail'] != null) detail = err['detail'].toString();
      } catch (_) {}
      return ApiActionResult(ok: false, statusCode: resp.statusCode, message: detail);
    } catch (_) {
      return ApiActionResult(ok: false, message: 'Sin conexión: solicitud guardada solo localmente.');
    }
  }

  /// Aprueba/rechaza una solicitud pendiente en el servidor. Acepta id_usuario numérico
  /// o el identificador (RUT); en este último caso lo resuelve vía GET pendientes.
  Future<ApiActionResult> resolverAprobacionUsuarioRemota({
    required String idUsuarioOIdentificador,
    required bool aprobar,
  }) async {
    try {
      var id = idUsuarioOIdentificador.trim();
      if (int.tryParse(id) == null) {
        final target = AuthService.instance.normalizeRut(id);
        final listResp = await _sendAuthorized(
          (h) => http
              .get(
                Uri.parse('${ApiConstants.baseUrl}${ApiConstants.adminUsuariosPendientes}'),
                headers: h,
              )
              .timeout(const Duration(seconds: 7)),
        );
        if (listResp.statusCode != 200) {
          return ApiActionResult(
            ok: false,
            statusCode: listResp.statusCode,
            message: 'No se pudo consultar solicitudes pendientes (HTTP ${listResp.statusCode}).',
          );
        }
        final decoded = jsonDecode(listResp.body);
        final list = decoded is List ? decoded : (decoded is Map ? (decoded['usuarios'] ?? decoded['items'] ?? []) : []);
        String? found;
        for (final item in list) {
          if (item is! Map) continue;
          final ident = AuthService.instance.normalizeRut(
            (item['identificador'] ?? item['rut'] ?? '').toString(),
          );
          if (ident == target) {
            found = (item['id_usuario'] ?? item['id'])?.toString();
            break;
          }
        }
        if (found == null) {
          return ApiActionResult(ok: false, statusCode: 404, message: 'Solicitud no encontrada en el servidor.');
        }
        id = found;
      }

      final resp = await _sendAuthorized(
        (h) => http
            .post(
              Uri.parse('${ApiConstants.baseUrl}${ApiConstants.adminUsuarios}/$id/aprobar'),
              headers: h,
              body: jsonEncode({'aprobar': aprobar}),
            )
            .timeout(const Duration(seconds: 7)),
      );
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return ApiActionResult(ok: true, statusCode: resp.statusCode, message: 'Solicitud resuelta en servidor.');
      }
      return ApiActionResult(
        ok: false,
        statusCode: resp.statusCode,
        message: 'Servidor respondió HTTP ${resp.statusCode}.',
      );
    } catch (_) {
      return ApiActionResult(ok: false, message: 'Sin conexión con el servidor.');
    }
  }

  /// Ejecuta POST administrativo (sync-supabase / reset-transacciones) con refresco de token.
  Future<ApiActionResult> postAdminAction(String endpointPath) async {
    try {
      final resp = await _sendAuthorized(
        (h) => http
            .post(Uri.parse('${ApiConstants.baseUrl}$endpointPath'), headers: h)
            .timeout(const Duration(seconds: 12)),
      );
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return ApiActionResult(ok: true, statusCode: resp.statusCode, message: 'Operación completada en servidor.');
      }
      return ApiActionResult(
        ok: false,
        statusCode: resp.statusCode,
        message: 'Servidor respondió HTTP ${resp.statusCode}.',
      );
    } catch (_) {
      return ApiActionResult(ok: false, message: 'Sin conexión con el servidor.');
    }
  }
}
