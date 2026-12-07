import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../../models/compra_model.dart';
import '../../models/insumo_model.dart';
import '../../models/sync_transaction_model.dart';
import '../state/agro_data_bus.dart';
import '../../services/auth_service.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('agrostock_offline.db');
    await refreshReactiveCounters();
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 10,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  String _isoDateOffset(int daysFromNow) {
    final dt = DateTime.now().add(Duration(days: daysFromNow));
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await db.execute('ALTER TABLE usuarios ADD COLUMN refresh_token TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE sync_queue ADD COLUMN documento_referencia TEXT');
      } catch (_) {}
    }
    if (oldVersion < 3) {
      try {
        await db.execute("ALTER TABLE insumos ADD COLUMN bodega TEXT NOT NULL DEFAULT 'Bodega Central Moncopulli'");
      } catch (_) {}
    }
    if (oldVersion < 4) {
      try {
        await db.execute('ALTER TABLE insumos ADD COLUMN stock_minimo REAL NOT NULL DEFAULT 30.0');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE insumos ADD COLUMN activo INTEGER NOT NULL DEFAULT 1');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE usuarios ADD COLUMN activo INTEGER NOT NULL DEFAULT 1');
      } catch (_) {}
      await _createBodegasAndAuditoriaTables(db);
      await _seedBodegas(db);
    }
    if (oldVersion < 5) {
      try {
        await db.execute("ALTER TABLE usuarios ADD COLUMN estado_aprobacion TEXT NOT NULL DEFAULT 'APROBADO'");
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE sync_queue ADD COLUMN intentos INTEGER NOT NULL DEFAULT 0');
      } catch (_) {}
      await _createAnimalesTable(db);
      await _seedAnimales(db);
    }
    if (oldVersion < 6) {
      await db.delete('sync_queue');
      await db.delete('auditoria_local');
      await db.delete('usuarios', where: "estado_aprobacion = 'PENDIENTE'");
      await _seedBodegas(db);
      await _seedAnimales(db);
      await _seedInitialData(db);
    }
    if (oldVersion < 7) {
      // Migración v7: Metadatos FEFO (presentación, lote, fecha vencimiento, días resguardo leche)
      // y trazabilidad ampliada en Kardex (stock_resultante, centro_costo, lote).
      for (final ddl in [
        'ALTER TABLE insumos ADD COLUMN presentacion TEXT',
        'ALTER TABLE insumos ADD COLUMN lote TEXT',
        'ALTER TABLE insumos ADD COLUMN fecha_vencimiento TEXT',
        'ALTER TABLE insumos ADD COLUMN dias_resguardo_leche INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE sync_queue ADD COLUMN stock_resultante REAL',
        'ALTER TABLE sync_queue ADD COLUMN centro_costo TEXT',
        'ALTER TABLE sync_queue ADD COLUMN lote TEXT',
      ]) {
        try {
          await db.execute(ddl);
        } catch (_) {}
      }
      await _enrichExistingCatalogWithFefo(db);
    }
    if (oldVersion < 8) {
      // Migración v8: bandera `synced` en `insumos` para sincronizar productos creados offline (ej. Fardos)
      // y reconciliar automáticamente sus movimientos en `sync_queue`.
      try {
        await db.execute('ALTER TABLE insumos ADD COLUMN synced INTEGER NOT NULL DEFAULT 1');
      } catch (_) {}
      // Marcar productos creados localmente (id > 12 o SKU personalizado no estándar) como pendientes de subir
      try {
        await db.execute("UPDATE insumos SET synced = 0 WHERE CAST(id AS INTEGER) > 12");
      } catch (_) {}
    }
    if (oldVersion < 9) {
      // Migración v9: traspasos con bodega_destino, tokens fuera de SQLite, PIN con PBKDF2 y RUT únicos.
      try {
        await db.execute('ALTER TABLE sync_queue ADD COLUMN bodega_destino TEXT');
      } catch (_) {}
      await db.update('usuarios', {'token': null, 'refresh_token': null});
      await _migrateUsuariosV9(db);
    }
    if (oldVersion < 10) {
      // Migración v10: precios referenciales CLP en insumos, compras/compra_detalle y maestro de proveedores.
      try {
        await db.execute('ALTER TABLE insumos ADD COLUMN precio_referencia REAL NOT NULL DEFAULT 0.0');
      } catch (_) {}
      await _createComprasAndProveedoresTables(db);
      await _seedProveedores(db);
      await _enrichExistingCatalogWithPrecios(db);
    }
    if (oldVersion < 3) {
      try {
        await db.execute("ALTER TABLE insumos ADD COLUMN bodega TEXT NOT NULL DEFAULT 'Bodega Central Moncopulli'");
      } catch (_) {}
    }
  }

  Future<void> _migrateUsuariosV9(Database db) async {
    final auth = AuthService.instance;
    final rows = await db.query('usuarios');
    final seen = <String, String>{}; // rut normalizado -> rut almacenado conservado
    for (final row in rows) {
      final rut = row['rut']?.toString() ?? '';
      final norm = auth.normalizeRut(rut);
      if (seen.containsKey(norm)) {
        await db.delete('usuarios', where: 'rut = ?', whereArgs: [rut]);
        continue;
      }
      seen[norm] = rut;
      final pinHash = row['pin_hash']?.toString();
      if (pinHash != null && RegExp(r'^\d{6}$').hasMatch(pinHash)) {
        await db.update(
          'usuarios',
          {'pin_hash': auth.hashLocalPin(norm, pinHash)},
          where: 'rut = ?',
          whereArgs: [rut],
        );
      }
    }
  }

  Future<void> _enrichExistingCatalogWithFefo(Database db) async {
    final seedList = _buildSeedInsumos();
    for (final item in seedList) {
      final rows = await db.query('insumos', where: 'id = ?', whereArgs: [item.id]);
      if (rows.isEmpty) {
        await db.insert('insumos', item.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
      } else {
        await db.update(
          'insumos',
          {
            'presentacion': rows.first['presentacion'] ?? item.presentacion,
            'lote': rows.first['lote'] ?? item.lote,
            'fecha_vencimiento': rows.first['fecha_vencimiento'] ?? item.fechaVencimiento,
            'dias_resguardo_leche':
                (rows.first['dias_resguardo_leche'] ?? 0) == 0 ? item.diasResguardoLeche : rows.first['dias_resguardo_leche'],
          },
          where: 'id = ?',
          whereArgs: [item.id],
        );
      }
    }
  }

  Future<void> _enrichExistingCatalogWithPrecios(Database db) async {
    final seedList = _buildSeedInsumos();
    for (final item in seedList) {
      if (item.precioReferencia <= 0) continue;
      await db.update(
        'insumos',
        {'precio_referencia': item.precioReferencia},
        where: 'id = ? AND (precio_referencia IS NULL OR precio_referencia <= 0)',
        whereArgs: [item.id],
      );
    }
  }

  Future<void> _createComprasAndProveedoresTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS proveedores (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        nombre TEXT NOT NULL UNIQUE,
        rut TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS compras (
        id TEXT PRIMARY KEY,
        proveedor TEXT NOT NULL,
        tipo_documento TEXT NOT NULL,
        numero_folio TEXT NOT NULL,
        monto_total REAL NOT NULL DEFAULT 0.0,
        fecha TEXT NOT NULL,
        rut_usuario TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'PENDIENTE'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS compra_detalle (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        compra_id TEXT NOT NULL,
        insumo_id TEXT NOT NULL,
        insumo_codigo TEXT NOT NULL,
        insumo_nombre TEXT NOT NULL,
        cantidad REAL NOT NULL,
        unidad_medida TEXT NOT NULL,
        costo_unitario REAL NOT NULL DEFAULT 0.0,
        subtotal REAL NOT NULL DEFAULT 0.0,
        lote TEXT,
        fecha_vencimiento TEXT,
        FOREIGN KEY (compra_id) REFERENCES compras (id) ON DELETE CASCADE
      )
    ''');
  }

  Future<void> _createBodegasAndAuditoriaTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bodegas (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        nombre TEXT NOT NULL UNIQUE,
        sector TEXT NOT NULL,
        responsable TEXT NOT NULL DEFAULT 'Administración Moncopulli',
        activo INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS auditoria_local (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        titulo TEXT NOT NULL,
        detalle TEXT NOT NULL,
        usuario TEXT NOT NULL,
        rol TEXT NOT NULL,
        entidad TEXT NOT NULL,
        accion TEXT NOT NULL,
        fecha TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createAnimalesTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS animales (
        diio TEXT PRIMARY KEY,
        lote TEXT NOT NULL,
        raza TEXT NOT NULL,
        estado TEXT NOT NULL DEFAULT 'ACTIVO'
      )
    ''');
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE usuarios (
        rut TEXT PRIMARY KEY,
        nombre TEXT NOT NULL,
        rol TEXT NOT NULL,
        pin_hash TEXT,
        token TEXT,
        refresh_token TEXT,
        isGuest INTEGER NOT NULL DEFAULT 0,
        activo INTEGER NOT NULL DEFAULT 1,
        estado_aprobacion TEXT NOT NULL DEFAULT 'APROBADO'
      )
    ''');

    await db.execute('''
      CREATE TABLE insumos (
        id TEXT PRIMARY KEY,
        codigo TEXT NOT NULL,
        nombre TEXT NOT NULL,
        categoria TEXT NOT NULL,
        descripcion TEXT,
        stock_actual REAL NOT NULL CHECK(stock_actual >= 0),
        stock_minimo REAL NOT NULL DEFAULT 30.0,
        unidad_medida TEXT NOT NULL,
        requires_diio INTEGER NOT NULL DEFAULT 0,
        bodega TEXT NOT NULL DEFAULT 'Bodega Central Moncopulli',
        activo INTEGER NOT NULL DEFAULT 1,
        presentacion TEXT,
        lote TEXT,
        fecha_vencimiento TEXT,
        dias_resguardo_leche INTEGER NOT NULL DEFAULT 0,
        precio_referencia REAL NOT NULL DEFAULT 0.0,
        synced INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_queue (
        client_uuid TEXT PRIMARY KEY,
        insumo_id TEXT NOT NULL,
        insumo_codigo TEXT NOT NULL,
        insumo_nombre TEXT NOT NULL,
        tipo_movimiento TEXT NOT NULL,
        cantidad REAL NOT NULL,
        unidad_medida TEXT NOT NULL,
        observacion TEXT,
        diio TEXT,
        documento_referencia TEXT,
        fecha_local TEXT NOT NULL,
        rut_usuario TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'PENDIENTE',
        server_id TEXT,
        error_mensaje TEXT,
        intentos INTEGER NOT NULL DEFAULT 0,
        stock_resultante REAL,
        centro_costo TEXT,
        lote TEXT,
        bodega_destino TEXT
      )
    ''');

    await _createBodegasAndAuditoriaTables(db);
    await _createAnimalesTable(db);
    await _createComprasAndProveedoresTables(db);

    await _seedBodegas(db);
    await _seedAnimales(db);
    await _seedProveedores(db);
    await _seedInitialData(db);
  }

  Future<void> refreshReactiveCounters({bool notifyVersion = false}) async {
    try {
      final db = _database;
      if (db == null) return;
      final pendingRes = await db.rawQuery(
        "SELECT COUNT(*) as count FROM sync_queue WHERE sync_status IN ('PENDIENTE', 'ERROR')",
      );
      final pending = Sqflite.firstIntValue(pendingRes) ?? 0;
      AgroDataBus.instance.setPendingSyncCount(pending);

      final insumosRows = await db.query('insumos', where: 'activo = 1');
      final insumos = insumosRows.map((e) => InsumoModel.fromMap(e)).toList();
      final alerts = insumos.where((i) => i.bajoStock || i.tieneAlertaVencimiento).length;
      AgroDataBus.instance.setActiveAlertsCount(alerts);

      if (notifyVersion) {
        AgroDataBus.instance.notifyDataChanged();
      }
    } catch (_) {}
  }

  Future<void> _seedBodegas(Database db) async {
    final bodegas = [
      {
        'nombre': 'Bodega Central Moncopulli',
        'sector': 'Sector Principal Puyehue',
        'responsable': 'Administrador General',
        'activo': 1,
      },
      {
        'nombre': 'Bodega de Fertilizantes',
        'sector': 'Sector Norte · Galpón Praderas',
        'responsable': 'Asistente de Bodega',
        'activo': 1,
      },
      {
        'nombre': 'Bodega de Fitosanitarios',
        'sector': 'Sector Químicos Certificados SAG',
        'responsable': 'Asistente de Bodega',
        'activo': 1,
      },
      {
        'nombre': 'Bodega de Higiene y Sala',
        'sector': 'Sala de Ordeña y Estanque Frío',
        'responsable': 'Operario Lechería',
        'activo': 1,
      },
      {
        'nombre': 'Bodega Sanitaria y Medicamentos',
        'sector': 'Clínica Veterinaria y Manga',
        'responsable': 'Operario Sanitario',
        'activo': 1,
      },
      {
        'nombre': 'Bodega de Nutrición Animal',
        'sector': 'Patio de Alimentación y Silos',
        'responsable': 'Asistente de Bodega',
        'activo': 1,
      },
      {
        'nombre': 'Bodega de Repuestos y SAG',
        'sector': 'Taller de Herramientas y Trazabilidad',
        'responsable': 'Administrador General',
        'activo': 1,
      },
    ];

    for (var b in bodegas) {
      await db.insert('bodegas', b, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future<void> _seedProveedores(Database db) async {
    final proveedores = [
      {'nombre': 'Insumos Agrícolas del Sur Ltda.', 'rut': '76.412.890-5'},
      {'nombre': 'VetSur Osorno', 'rut': '77.298.410-3'},
    ];
    for (final p in proveedores) {
      await db.insert('proveedores', p, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future<void> _seedAnimales(Database db) async {
    final animales = [
      {
        'diio': '152034871',
        'lote': 'Lote Ordeña Alta Producción · Potrero Norte',
        'raza': 'Holstein Friesian',
        'estado': 'ACTIVO',
      },
      {
        'diio': '123456789',
        'lote': 'Lote Vaquillas Reemplazo · Sector Puyehue',
        'raza': 'Jersey × Holstein',
        'estado': 'ACTIVO',
      },
      {
        'diio': '987654321',
        'lote': 'Lote Vacas Secas Preparto · Manga Central',
        'raza': 'Overo Negro',
        'estado': 'ACTIVO',
      },
      {
        'diio': '000000000',
        'lote': 'Baja Histórica · Predio Moncopulli',
        'raza': 'Holstein Friesian',
        'estado': 'INACTIVO',
      },
    ];

    for (var a in animales) {
      await db.insert('animales', a, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  List<InsumoModel> _buildSeedInsumos() {
    // IDs 1..9 alineados 1:1 con backend/seed.py (PostgreSQL/Supabase) + 10..13 catálogo de lechería Moncopulli
    return [
      InsumoModel(
        id: '1',
        codigo: 'INS-001',
        nombre: 'Urea Granulada 46% N',
        categoria: 'Fertilizante',
        descripcion: 'Fertilizante nitrogenado de alta pureza (46% N).',
        stockActual: 120.0,
        stockMinimo: 20.0,
        unidadMedida: 'kg',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Saco 25 kg',
        lote: 'URE-2608F',
        fechaVencimiento: null,
        precioReferencia: 890.0,
      ),
      InsumoModel(
        id: '2',
        codigo: 'INS-002',
        nombre: 'Glifosato 480 SL',
        categoria: 'Herbicida',
        descripcion: 'Herbicida sistémico no selectivo.',
        stockActual: 45.0,
        stockMinimo: 10.0,
        unidadMedida: 'L',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Bidón 20 L',
        lote: 'GLI-2705A',
        fechaVencimiento: _isoDateOffset(210),
        precioReferencia: 6500.0,
      ),
      InsumoModel(
        id: '3',
        codigo: 'INS-003',
        nombre: 'Fosfato Diamónico (DAP)',
        categoria: 'Fertilizante',
        descripcion: 'Fuente concentrada de fósforo y nitrógeno.',
        stockActual: 200.0,
        stockMinimo: 30.0,
        unidadMedida: 'kg',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Saco 25 kg',
        lote: 'DAP-2607A',
        fechaVencimiento: null,
        precioReferencia: 1150.0,
      ),
      InsumoModel(
        id: '4',
        codigo: 'INS-004',
        nombre: 'Atrazina',
        categoria: 'Herbicida',
        descripcion: 'Herbicida selectivo para cultivo de maíz forrajero.',
        stockActual: 28.0,
        stockMinimo: 10.0,
        unidadMedida: 'L',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Bidón 20 L',
        lote: 'ATR-2701B',
        fechaVencimiento: _isoDateOffset(135),
        precioReferencia: 8900.0,
      ),
      InsumoModel(
        id: '5',
        codigo: 'INS-005',
        nombre: 'Sulfato de Amonio',
        categoria: 'Fertilizante',
        descripcion: 'Fertilizante con aporte de nitrógeno amoniacal y azufre.',
        stockActual: 150.0,
        stockMinimo: 25.0,
        unidadMedida: 'kg',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Saco 25 kg',
        lote: 'SUL-2609A',
        fechaVencimiento: null,
        precioReferencia: 680.0,
      ),
      InsumoModel(
        id: '6',
        codigo: 'INS-006',
        nombre: '2,4-D',
        categoria: 'Herbicida',
        descripcion: 'Herbicida hormonal selectivo para pasturas.',
        stockActual: 60.0,
        stockMinimo: 15.0,
        unidadMedida: 'L',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Bidón 20 L',
        lote: 'HER-2702D',
        fechaVencimiento: _isoDateOffset(115),
        precioReferencia: 7400.0,
      ),
      InsumoModel(
        id: '7',
        codigo: 'INS-007',
        nombre: 'Cloruro de Potasio',
        categoria: 'Fertilizante',
        descripcion: 'Aporte de potasio soluble para pastoreo.',
        stockActual: 300.0,
        stockMinimo: 40.0,
        unidadMedida: 'kg',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Saco 25 kg',
        lote: 'POT-2610K',
        fechaVencimiento: null,
        precioReferencia: 790.0,
      ),
      InsumoModel(
        id: '8',
        codigo: 'INS-008',
        nombre: 'Mancozeb',
        categoria: 'Fungicida',
        descripcion: 'Fungicida protector de amplio espectro.',
        stockActual: 75.0,
        stockMinimo: 15.0,
        unidadMedida: 'kg',
        requiresDiio: false,
        bodega: 'Bodega Central Moncopulli',
        presentacion: 'Bolsa 5 kg',
        lote: 'MAN-2703A',
        fechaVencimiento: _isoDateOffset(165),
        precioReferencia: 9800.0,
      ),
      InsumoModel(
        id: '9',
        codigo: 'INS-009',
        nombre: 'Cefalexina Lactancia (Mastitis)',
        categoria: 'Sanitario Animal',
        descripcion: 'Antibiótico intramamario para control de mastitis clínica. Requiere DIIO obligatorio.',
        stockActual: 40.0,
        stockMinimo: 10.0,
        unidadMedida: 'dosis',
        requiresDiio: true,
        bodega: 'Bodega Sanitaria y Medicamentos',
        presentacion: 'Jeringa intramamaria 10 ml',
        lote: 'CEF-2611A',
        fechaVencimiento: _isoDateOffset(14),
        diasResguardoLeche: 4,
        precioReferencia: 4200.0,
      ),
      InsumoModel(
        id: '10',
        codigo: 'HIG-0010',
        nombre: 'Detergente Alcalino Clorado CIP',
        categoria: 'Higiene y Sala',
        descripcion: 'Remoción de grasas y proteínas en circuito cerrado de ordeña.',
        stockActual: 80.0,
        stockMinimo: 30.0,
        unidadMedida: 'L',
        requiresDiio: false,
        bodega: 'Bodega de Higiene y Sala',
        presentacion: 'Bidón 20 L',
        lote: 'ALC-2702B',
        fechaVencimiento: _isoDateOffset(140),
        precioReferencia: 2450.0,
      ),
      InsumoModel(
        id: '11',
        codigo: 'HIG-0011',
        nombre: 'Detergente Ácido Desincrustante CIP',
        categoria: 'Higiene y Sala',
        descripcion: 'Eliminación de piedra de leche y depósitos minerales en tuberías.',
        stockActual: 25.0,
        stockMinimo: 30.0,
        unidadMedida: 'L',
        requiresDiio: false,
        bodega: 'Bodega de Higiene y Sala',
        presentacion: 'Bidón 20 L',
        lote: 'CIP-2609B',
        fechaVencimiento: _isoDateOffset(24),
        precioReferencia: 2650.0,
      ),
      InsumoModel(
        id: '12',
        codigo: 'SAL-0012',
        nombre: 'Sales Minerales Magnesianas 25 kg',
        categoria: 'Nutrición Animal',
        descripcion: 'Previene hipomagnesemia en vacas lecheras.',
        stockActual: 500.0,
        stockMinimo: 100.0,
        unidadMedida: 'kg',
        requiresDiio: false,
        bodega: 'Bodega de Nutrición Animal',
        presentacion: 'Saco 25 kg',
        lote: 'SAL-2704M',
        fechaVencimiento: _isoDateOffset(185),
        precioReferencia: 1420.0,
      ),
      InsumoModel(
        id: '13',
        codigo: 'FAR-0013',
        nombre: 'Ivermectina 1 % · 500 ml',
        categoria: 'Sanitario Animal',
        descripcion: 'Endectocida inyectable. Exige DIIO obligatorio.',
        stockActual: 24.0,
        stockMinimo: 10.0,
        unidadMedida: 'frascos',
        requiresDiio: true,
        bodega: 'Bodega Sanitaria y Medicamentos',
        presentacion: 'Frasco 500 ml',
        lote: 'IVE-2512C',
        fechaVencimiento: _isoDateOffset(-3),
        diasResguardoLeche: 28,
        precioReferencia: 24900.0,
      ),
    ];
  }

  Future<void> _seedInitialData(Database db) async {
    final insumos = _buildSeedInsumos();
    for (var insumo in insumos) {
      await db.insert('insumos', insumo.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    }

    final usuariosBase = [
      {
        'rut': '14.821.903-K',
        'nombre': 'María Soto · Operaria Moncopulli',
        'rol': 'OPERARIO',
        'pin_hash': null, // se reemplaza por hash PBKDF2 al insertar
        'token': null,
        'isGuest': 0,
        'activo': 1,
        'estado_aprobacion': 'APROBADO',
      },
      {
        'rut': '15.111.222-3',
        'nombre': 'Administrador General AgroStock',
        'rol': 'ADMINISTRADOR',
        'pin_hash': null, // se reemplaza por hash PBKDF2 al insertar
        'token': null,
        'isGuest': 0,
        'activo': 1,
        'estado_aprobacion': 'APROBADO',
      },
      {
        'rut': '16.222.333-4',
        'nombre': 'Rosa Vera · Bodeguera Moncopulli',
        'rol': 'ASISTENTE_BODEGA',
        'pin_hash': null, // se reemplaza por hash PBKDF2 al insertar
        'token': null,
        'isGuest': 0,
        'activo': 1,
        'estado_aprobacion': 'APROBADO',
      },
      {
        'rut': '17.333.444-5',
        'nombre': 'Pedro Muñoz · Operario Sanitario',
        'rol': 'OPERARIO_SANITARIO',
        'pin_hash': null, // se reemplaza por hash PBKDF2 al insertar
        'token': null,
        'isGuest': 0,
        'activo': 1,
        'estado_aprobacion': 'APROBADO',
      },
    ];

    for (var u in usuariosBase) {
      final row = Map<String, Object?>.from(u);
      row['pin_hash'] = AuthService.instance.hashLocalPin(
        AuthService.instance.normalizeRut(row['rut'] as String),
        '123456',
      );
      await db.insert('usuarios', row, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> limpiarDatosTransaccionalesLocales({bool vaciarCatalogoProductos = false}) async {
    final db = await instance.database;
    await db.delete('sync_queue');
    await db.delete('auditoria_local');
    await db.delete('compra_detalle');
    await db.delete('compras');
    await db.delete(
      'usuarios',
      where: "rut NOT IN ('14.821.903-K', '15.111.222-3', '16.222.333-4', '17.333.444-5')",
    );
    if (vaciarCatalogoProductos) {
      await db.delete('insumos');
    } else {
      await _seedInitialData(db);
    }
    await _seedBodegas(db);
    await _seedAnimales(db);
    await _seedProveedores(db);
    await refreshReactiveCounters(notifyVersion: true);
  }

  // --- Operaciones del Maestro de Animales (DIIO) ---
  String normalizeDiioDigits(String raw) {
    final cleaned = raw.toUpperCase().replaceAll('CL-', '').replaceAll(RegExp(r'[^0-9]'), '');
    return cleaned;
  }

  String formatDiioDisplay(String raw) {
    final digits = normalizeDiioDigits(raw);
    if (digits.length == 9) {
      return '${digits.substring(0, 3)} ${digits.substring(3, 6)} ${digits.substring(6, 9)}';
    }
    return raw.trim();
  }

  Future<Map<String, dynamic>?> buscarAnimalPorDiio(String rawDiio) async {
    final db = await instance.database;
    final digits = normalizeDiioDigits(rawDiio);
    if (digits.isEmpty) return null;
    final res = await db.query('animales', where: 'diio = ?', whereArgs: [digits]);
    if (res.isNotEmpty) return res.first;
    return null;
  }

  Future<List<Map<String, dynamic>>> getAllAnimales() async {
    final db = await instance.database;
    return await db.query('animales', orderBy: 'estado ASC, diio ASC');
  }

  /// Sincroniza el maestro de animales (DIIO) desde una lista entregada por FastAPI.
  Future<void> syncAnimalesDesdeLista(List<Map<String, dynamic>> animales) async {
    if (animales.isEmpty) return;
    final db = await instance.database;
    await db.transaction((txn) async {
      for (final raw in animales) {
        final diio = normalizeDiioDigits((raw['diio'] ?? '').toString());
        if (diio.isEmpty) continue;
        final lote = (raw['lote_sector'] ?? raw['lote'] ?? raw['sector'] ?? 'Predio Moncopulli').toString().trim();
        final raza = (raw['raza'] ?? 'Holstein Friesian').toString().trim();
        final estado = (raw['estado'] ?? 'ACTIVO').toString().trim().toUpperCase();
        await txn.insert(
          'animales',
          {
            'diio': diio,
            'lote': lote.isEmpty ? 'Predio Moncopulli' : lote,
            'raza': raza.isEmpty ? 'Holstein Friesian' : raza,
            'estado': estado.isEmpty ? 'ACTIVO' : estado,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    await refreshReactiveCounters(notifyVersion: true);
  }

  /// Inserta en `sync_queue` movimientos descargados desde FastAPI (otros dispositivos)
  /// usando `ConflictAlgorithm.ignore` para preservar registros locales sin duplicar.
  Future<void> syncMovimientosDesdeServidor(
    List<Map<String, dynamic>> rows,
    Map<String, InsumoModel> insumoById,
    Map<String, String> animalIdToDiio,
  ) async {
    if (rows.isEmpty) return;
    final db = await instance.database;
    await db.transaction((txn) async {
      for (final row in rows) {
        final localUuid = (row['id_transaccion_local'] ?? '').toString().trim();
        final serverId = (row['id_movimiento'] ?? '').toString().trim();
        final clientUuid = localUuid.isNotEmpty
            ? localUuid
            : (serverId.isNotEmpty ? 'srv-$serverId' : '');
        if (clientUuid.isEmpty) continue;

        final insumoId = (row['id_producto'] ?? row['insumo_id'] ?? '').toString().trim();
        if (insumoId.isEmpty) continue;
        final insumo = insumoById[insumoId];

        final rawTipo = (row['tipo_operacion'] ?? row['tipo_movimiento'] ?? 'EGRESO')
            .toString()
            .trim()
            .toUpperCase();
        final cantidad = (row['cantidad'] is num)
            ? (row['cantidad'] as num).toDouble()
            : (double.tryParse((row['cantidad'] ?? '0').toString()) ?? 0.0);

        final idAnimal = row['id_animal']?.toString().trim();
        final resolvedDiio = (idAnimal != null && idAnimal.isNotEmpty)
            ? (animalIdToDiio[idAnimal] ?? row['diio']?.toString())
            : row['diio']?.toString();
        final fechaLocal = (row['recibido_en'] ?? row['fecha_movimiento'] ?? row['fecha_local'])
            ?.toString();

        final tx = SyncTransactionModel(
          clientUuid: clientUuid,
          insumoId: insumoId,
          insumoCodigo: insumo?.codigo ?? (row['insumo_codigo']?.toString() ?? 'INS-$insumoId'),
          insumoNombre: insumo?.nombre ?? (row['insumo_nombre']?.toString() ?? 'Insumo #$insumoId'),
          tipoMovimiento: rawTipo,
          cantidad: cantidad,
          unidadMedida: insumo?.unidadMedida ?? (row['unidad_medida']?.toString() ?? 'unidad'),
          observacion: row['observacion']?.toString() ?? '',
          diio: resolvedDiio,
          documentoReferencia: row['documento_referencia']?.toString(),
          fechaLocal: (fechaLocal != null && fechaLocal.isNotEmpty)
              ? fechaLocal
              : DateTime.now().toIso8601String(),
          rutUsuario: row['rut_usuario']?.toString() ??
              (row['id_usuario'] != null ? 'USR-${row['id_usuario']}' : 'SERVIDOR'),
          syncStatus: 'SINCRONIZADO',
          serverId: serverId.isNotEmpty ? serverId : 'SERVER-OK',
          lote: insumo?.lote ?? row['lote']?.toString(),
          bodegaDestino: row['bodega_destino']?.toString(),
        );

        await txn.insert(
          'sync_queue',
          tx.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<List<SyncTransactionModel>> getMovimientosPorDiio(String rawDiio) async {
    final db = await instance.database;
    final digits = normalizeDiioDigits(rawDiio);
    final formatted = formatDiioDisplay(digits);
    final all = await db.query('sync_queue', orderBy: 'fecha_local DESC');
    return all
        .map((e) => SyncTransactionModel.fromMap(e))
        .where((tx) {
          if (tx.diio == null) return false;
          final txDigits = normalizeDiioDigits(tx.diio!);
          return txDigits == digits || tx.diio == formatted;
        })
        .toList();
  }

  /// Calcula en forma 100% offline los animales que están actualmente
  /// en Período de Resguardo de Leche (patrón internacional Herdwatch/AgriWebb).
  Future<List<Map<String, dynamic>>> getAnimalesEnResguardoLeche() async {
    final db = await instance.database;
    final movs = await db.query('sync_queue', where: 'diio IS NOT NULL', orderBy: 'fecha_local DESC');
    if (movs.isEmpty) return [];

    final insumosList = await getAllInsumos(includeInactive: true);
    final insumoMap = {for (final i in insumosList) i.id: i};
    final now = DateTime.now();

    final activos = <String, Map<String, dynamic>>{};
    for (final row in movs) {
      final tx = SyncTransactionModel.fromMap(row);
      if (tx.diio == null || tx.diio!.trim().isEmpty || !tx.isSalida) continue;
      final insumo = insumoMap[tx.insumoId];
      if (insumo == null || insumo.diasResguardoLeche <= 0) continue;

      DateTime? fechaAplicacion;
      try {
        fechaAplicacion = DateTime.parse(tx.fechaLocal).toLocal();
      } catch (_) {}
      if (fechaAplicacion == null) continue;

      final finResguardo = fechaAplicacion.add(Duration(days: insumo.diasResguardoLeche));
      final minutosRestantes = finResguardo.difference(now).inMinutes;
      if (minutosRestantes <= 0) continue;

      final diasRestantes = (minutosRestantes / 1440).ceil();
      final digits = normalizeDiioDigits(tx.diio!);
      final existing = activos[digits];
      if (existing == null || (existing['dias_restantes'] as int) < diasRestantes) {
        activos[digits] = {
          'diio': formatDiioDisplay(digits),
          'diio_digits': digits,
          'insumo_nombre': insumo.nombre,
          'dias_restantes': diasRestantes,
          'dias_totales': insumo.diasResguardoLeche,
          'fin_resguardo': finResguardo,
          'fecha_aplicacion': fechaAplicacion,
        };
      }
    }

    final list = activos.values.toList();
    list.sort((a, b) => (a['dias_restantes'] as int).compareTo(b['dias_restantes'] as int));
    return list;
  }

  // --- Operaciones de Insumos (CRUD Completo + FEFO) ---
  Future<List<InsumoModel>> getAllInsumos({bool includeInactive = false}) async {
    final db = await instance.database;
    final result = await db.query(
      'insumos',
      where: includeInactive ? null : 'activo = 1',
      orderBy: 'nombre ASC',
    );
    return result.map((e) => InsumoModel.fromMap(e)).toList();
  }

  Future<InsumoModel?> getInsumoById(String id) async {
    final db = await instance.database;
    final result = await db.query('insumos', where: 'id = ?', whereArgs: [id]);
    if (result.isNotEmpty) {
      return InsumoModel.fromMap(result.first);
    }
    return null;
  }

  Future<InsumoModel?> getInsumoByCodigo(String codigo) async {
    final clean = codigo.trim().toUpperCase();
    if (clean.isEmpty) return null;
    final db = await instance.database;
    final result = await db.query(
      'insumos',
      where: 'UPPER(codigo) = ?',
      whereArgs: [clean],
    );
    if (result.isNotEmpty) {
      return InsumoModel.fromMap(result.first);
    }
    return null;
  }

  Future<List<InsumoModel>> getInsumosNoSincronizados() async {
    final db = await instance.database;
    final result = await db.query('insumos', where: 'synced = 0 AND activo = 1');
    return result.map((e) => InsumoModel.fromMap(e)).toList();
  }

  /// Remapea un producto creado offline al ID y SKU canónicos asignados por FastAPI/PostgreSQL
  /// y reactiva las transacciones de ese producto que fallaron por 404.
  Future<void> marcarInsumoSincronizadoYRemapear({
    required String oldLocalId,
    required String serverId,
    required String serverCodigo,
  }) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      final rows = await txn.query('insumos', where: 'id = ?', whereArgs: [oldLocalId]);
      if (rows.isEmpty) return;

      final existing = Map<String, Object?>.from(rows.first);
      existing['id'] = serverId;
      existing['codigo'] = serverCodigo;
      existing['synced'] = 1;

      if (oldLocalId != serverId) {
        await txn.delete('insumos', where: 'id = ?', whereArgs: [oldLocalId]);
      }
      await txn.insert('insumos', existing, conflictAlgorithm: ConflictAlgorithm.replace);

      await txn.update(
        'sync_queue',
        {
          'insumo_id': serverId,
          'insumo_codigo': serverCodigo,
        },
        where: 'insumo_id = ?',
        whereArgs: [oldLocalId],
      );

      // Re-encolar automáticamente eventos que habían fallado porque el producto aún no existía en el servidor
      await txn.update(
        'sync_queue',
        {
          'sync_status': 'PENDIENTE',
          'intentos': 0,
          'error_mensaje': null,
        },
        where: "insumo_id = ? AND sync_status = 'ERROR'",
        whereArgs: [serverId],
      );
    });
    await refreshReactiveCounters(notifyVersion: true);
  }

  /// Devuelve el delta neto de stock (+INGRESO / -EGRESO) de movimientos aún PENDIENTE o ERROR reintentable
  /// por insumo_id para evitar que un refresco de catálogo desde la API pise operaciones offline sin enviar.
  Future<Map<String, double>> getPendingStockDeltasByInsumo() async {
    final db = await instance.database;
    final rows = await db.query(
      'sync_queue',
      where: "sync_status = 'PENDIENTE' OR (sync_status = 'ERROR' AND COALESCE(intentos, 0) < 5)",
    );
    final deltas = <String, double>{};
    for (final row in rows) {
      final id = row['insumo_id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final tipo = (row['tipo_movimiento'] ?? '').toString().toUpperCase();
      final qty = (row['cantidad'] as num?)?.toDouble() ?? 0.0;
      if (tipo == 'INGRESO') {
        deltas[id] = (deltas[id] ?? 0.0) + qty;
      } else if (tipo == 'EGRESO' || tipo == 'RETIRO') {
        deltas[id] = (deltas[id] ?? 0.0) - qty;
      }
    }
    return deltas;
  }

  /// Devuelve el último valor absoluto (`stock_resultante` o `cantidad`) de movimientos
  /// `AJUSTE` aún PENDIENTE o ERROR reintentable por `insumo_id`.
  Future<Map<String, double>> getPendingStockOverridesByInsumo() async {
    final db = await instance.database;
    final rows = await db.query(
      'sync_queue',
      where:
          "UPPER(tipo_movimiento) = 'AJUSTE' AND (sync_status = 'PENDIENTE' OR (sync_status = 'ERROR' AND COALESCE(intentos, 0) < 5))",
      orderBy: 'fecha_local ASC',
    );
    final overrides = <String, double>{};
    for (final row in rows) {
      final id = row['insumo_id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final rawOverride = row['stock_resultante'] ?? row['cantidad'];
      if (rawOverride is num) {
        overrides[id] = rawOverride.toDouble();
      } else if (rawOverride != null) {
        final parsed = double.tryParse(rawOverride.toString());
        if (parsed != null) overrides[id] = parsed;
      }
    }
    return overrides;
  }

  Future<List<InsumoModel>> getInsumosBajoStock() async {
    final all = await getAllInsumos();
    final low = all.where((i) => i.bajoStock).toList();
    // Ordenar críticos / agotados primero
    low.sort((a, b) => a.nivelStockRatio.compareTo(b.nivelStockRatio));
    return low;
  }

  /// Devuelve insumos vencidos o próximos a vencer (< 30 días) ordenados por regla FEFO.
  Future<List<InsumoModel>> getInsumosConAlertaVencimiento() async {
    final all = await getAllInsumos();
    final list = all.where((i) => i.tieneAlertaVencimiento).toList();
    list.sort((a, b) => (a.diasParaVencer ?? 9999).compareTo(b.diasParaVencer ?? 9999));
    return list;
  }

  /// Devuelve todos los insumos que poseen fecha de vencimiento ordenados por FEFO.
  Future<List<InsumoModel>> getInsumosOrdenadosFefo() async {
    final all = await getAllInsumos();
    final withExp = all.where((i) => i.fechaVencimientoDate != null).toList();
    withExp.sort((a, b) => (a.diasParaVencer ?? 9999).compareTo(b.diasParaVencer ?? 9999));
    return withExp;
  }

  Future<List<SyncTransactionModel>> getMovimientosPorInsumo(String insumoId) async {
    final db = await instance.database;
    final result = await db.query(
      'sync_queue',
      where: 'insumo_id = ?',
      whereArgs: [insumoId],
      orderBy: 'fecha_local DESC',
      limit: 20,
    );
    return result.map((e) => SyncTransactionModel.fromMap(e)).toList();
  }

  Future<InsumoModel> crearInsumoLocal({
    required String codigo,
    required String nombre,
    required String categoria,
    required String descripcion,
    required double stockInicial,
    required double stockMinimo,
    required String unidadMedida,
    required bool requiresDiio,
    required String bodega,
    String? presentacion,
    String? lote,
    String? fechaVencimiento,
    int diasResguardoLeche = 0,
    String? forcedId,
    bool synced = false,
    String usuarioNombre = 'Administrador',
  }) async {
    final db = await instance.database;
    String newId;
    if (forcedId != null && forcedId.trim().isNotEmpty) {
      newId = forcedId.trim();
    } else {
      final all = await db.query('insumos');
      int maxId = 13;
      for (var row in all) {
        final parsed = int.tryParse(row['id']?.toString() ?? '') ?? 0;
        if (parsed > maxId) maxId = parsed;
      }
      newId = (maxId + 1).toString();
    }

    final rawSku = codigo.trim().toUpperCase();
    final cleanCodigo = (rawSku.isEmpty || rawSku == 'AUTO')
        ? 'INS-${newId.padLeft(3, '0')}'
        : rawSku;

    final nuevo = InsumoModel(
      id: newId,
      codigo: cleanCodigo,
      nombre: nombre.trim(),
      categoria: categoria,
      descripcion: descripcion.trim().isEmpty
          ? '$categoria almacenado en $bodega.'
          : descripcion.trim(),
      stockActual: stockInicial,
      stockMinimo: stockMinimo,
      unidadMedida: unidadMedida,
      requiresDiio: requiresDiio,
      bodega: bodega,
      activo: true,
      presentacion: (presentacion != null && presentacion.trim().isNotEmpty) ? presentacion.trim() : null,
      lote: (lote != null && lote.trim().isNotEmpty) ? lote.trim().toUpperCase() : null,
      fechaVencimiento:
          (fechaVencimiento != null && fechaVencimiento.trim().isNotEmpty) ? fechaVencimiento.trim() : null,
      diasResguardoLeche: diasResguardoLeche,
    );

    final rowMap = nuevo.toMap();
    rowMap['synced'] = synced ? 1 : 0;
    await db.insert('insumos', rowMap, conflictAlgorithm: ConflictAlgorithm.replace);
    await registrarAuditoriaLocal(
      titulo: 'Creaste ${nuevo.nombre}',
      detalle: '${nuevo.codigo} • Stock inicial: ${nuevo.stockActual.toInt()} ${nuevo.unidadMedida} en ${nuevo.bodega}',
      usuario: usuarioNombre,
      entidad: 'producto',
      accion: 'CREAR_PRODUCTO',
    );
    await refreshReactiveCounters(notifyVersion: true);
    return nuevo;
  }

  Future<void> actualizarInsumoLocal(
    InsumoModel insumo, {
    String usuarioNombre = 'Administrador',
    String? motivoAuditoria,
  }) async {
    final db = await instance.database;
    await db.update(
      'insumos',
      insumo.toMap(),
      where: 'id = ?',
      whereArgs: [insumo.id],
    );
    await registrarAuditoriaLocal(
      titulo: motivoAuditoria ?? 'Actualizaste ${insumo.nombre}',
      detalle: '${insumo.codigo} • Stock: ${insumo.stockActual.toInt()} ${insumo.unidadMedida} (Mín: ${insumo.stockMinimo.toInt()}) • ${insumo.bodega}',
      usuario: usuarioNombre,
      entidad: 'producto',
      accion: 'ACTUALIZAR_PRODUCTO',
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<void> eliminarInsumoLocal(
    String insumoId, {
    bool hardDelete = false,
    String usuarioNombre = 'Administrador',
  }) async {
    final db = await instance.database;
    final target = await getInsumoById(insumoId);
    if (hardDelete) {
      await db.delete('insumos', where: 'id = ?', whereArgs: [insumoId]);
    } else {
      await db.update(
        'insumos',
        {'activo': 0},
        where: 'id = ?',
        whereArgs: [insumoId],
      );
    }
    await registrarAuditoriaLocal(
      titulo: 'Archivaste ${target?.nombre ?? "un producto"}',
      detalle: 'Código ${target?.codigo ?? insumoId} dado de baja del catálogo activo',
      usuario: usuarioNombre,
      entidad: 'producto',
      accion: 'ELIMINAR_PRODUCTO',
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<void> restaurarInsumoLocal(String insumoId, {String usuarioNombre = 'Administrador'}) async {
    final db = await instance.database;
    final target = await getInsumoById(insumoId);
    await db.update(
      'insumos',
      {'activo': 1},
      where: 'id = ?',
      whereArgs: [insumoId],
    );
    await registrarAuditoriaLocal(
      titulo: 'Reactivaste ${target?.nombre ?? "un producto"}',
      detalle: 'Código ${target?.codigo ?? insumoId} restaurado al catálogo activo',
      usuario: usuarioNombre,
      entidad: 'producto',
      accion: 'REACTIVAR_PRODUCTO',
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  // Descuento local inmediato con validación estricta de no negatividad
  Future<bool> descontarStockLocal(String insumoId, double cantidad) async {
    final db = await instance.database;
    final ok = await db.transaction((txn) async {
      final insumoData = await txn.query('insumos', where: 'id = ?', whereArgs: [insumoId]);
      if (insumoData.isEmpty) return false;

      final stockActual = (insumoData.first['stock_actual'] as num).toDouble();
      if (stockActual < cantidad) {
        return false;
      }

      final nuevoStock = stockActual - cantidad;
      await txn.update(
        'insumos',
        {'stock_actual': nuevoStock},
        where: 'id = ?',
        whereArgs: [insumoId],
      );
      return true;
    });
    if (ok) {
      await refreshReactiveCounters(notifyVersion: true);
    }
    return ok;
  }

  // Suma local inmediata para ingresos autorizados (y actualiza lote/vencimiento si se informa)
  Future<bool> sumarStockLocal(
    String insumoId,
    double cantidad, {
    String? nuevaBodega,
    String? nuevoLote,
    String? nuevaFechaVencimiento,
  }) async {
    final db = await instance.database;
    final ok = await db.transaction((txn) async {
      final insumoData = await txn.query('insumos', where: 'id = ?', whereArgs: [insumoId]);
      if (insumoData.isEmpty) return false;
      final stockActual = (insumoData.first['stock_actual'] as num).toDouble();
      final updateMap = <String, Object?>{
        'stock_actual': stockActual + cantidad,
      };
      if (nuevaBodega != null && nuevaBodega.trim().isNotEmpty) {
        updateMap['bodega'] = nuevaBodega.trim();
      }
      if (nuevoLote != null && nuevoLote.trim().isNotEmpty) {
        updateMap['lote'] = nuevoLote.trim().toUpperCase();
      }
      if (nuevaFechaVencimiento != null && nuevaFechaVencimiento.trim().isNotEmpty) {
        updateMap['fecha_vencimiento'] = nuevaFechaVencimiento.trim();
      }
      await txn.update(
        'insumos',
        updateMap,
        where: 'id = ?',
        whereArgs: [insumoId],
      );
      return true;
    });
    if (ok) {
      await refreshReactiveCounters(notifyVersion: true);
    }
    return ok;
  }

  /// Traspaso interno entre bodegas físicas del predio Moncopulli.
  Future<bool> registrarTraspasoBodegaLocal({
    required InsumoModel insumo,
    required String bodegaDestino,
    required double cantidad,
    required String rutUsuario,
    required String usuarioNombre,
    String observacion = '',
  }) async {
    if (insumo.bodega.trim().toLowerCase() == bodegaDestino.trim().toLowerCase()) {
      return false;
    }
    final db = await instance.database;
    final origenShort = insumo.bodega.replaceAll('Bodega ', '');
    final destinoShort = bodegaDestino.replaceAll('Bodega ', '');

    await db.update(
      'insumos',
      {'bodega': bodegaDestino},
      where: 'id = ?',
      whereArgs: [insumo.id],
    );

    final tx = SyncTransactionModel(
      insumoId: insumo.id,
      insumoCodigo: insumo.codigo,
      insumoNombre: insumo.nombre,
      tipoMovimiento: 'TRASPASO',
      cantidad: cantidad,
      unidadMedida: insumo.unidadMedida,
      observacion: observacion.trim().isEmpty
          ? '$origenShort → $destinoShort'
          : '$origenShort → $destinoShort · ${observacion.trim()}',
      centroCosto: destinoShort,
      lote: insumo.lote,
      stockResultante: insumo.stockActual,
      rutUsuario: rutUsuario,
      // Traspaso: se encola como PENDIENTE para sincronizar con el servidor (tipo TRASPASO + bodega_destino)
      syncStatus: 'PENDIENTE',
      serverId: null,
      bodegaDestino: bodegaDestino,
    );

    await db.insert('sync_queue', tx.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    await registrarAuditoriaLocal(
      titulo: 'Traspaso de ${insumo.nombre}',
      detalle: '$origenShort → $destinoShort (${cantidad.toInt()} ${insumo.unidadMedida})',
      usuario: usuarioNombre,
      entidad: 'bodega',
      accion: 'TRASPASO_BODEGA',
    );
    await refreshReactiveCounters(notifyVersion: true);
    return true;
  }

  Future<bool> ajustarStockDirectoLocal({
    required String insumoId,
    required double nuevoStock,
    required String motivo,
    String usuarioNombre = 'Administrador',
    String rutUsuario = '15.111.222-3',
    bool encolarSync = true,
  }) async {
    if (nuevoStock < 0) return false;
    final db = await instance.database;
    final actual = await getInsumoById(insumoId);
    if (actual == null) return false;

    final diff = nuevoStock - actual.stockActual;
    await db.update(
      'insumos',
      {'stock_actual': nuevoStock},
      where: 'id = ?',
      whereArgs: [insumoId],
    );

    // Encolar movimiento AJUSTE para que el conteo físico se sincronice con PostgreSQL/Supabase
    if (encolarSync && nuevoStock >= 0) {
      final tx = SyncTransactionModel(
        insumoId: actual.id,
        insumoCodigo: actual.codigo,
        insumoNombre: actual.nombre,
        tipoMovimiento: 'AJUSTE',
        cantidad: nuevoStock,
        unidadMedida: actual.unidadMedida,
        observacion: 'Ajuste físico: $motivo',
        centroCosto: actual.bodega.replaceFirst(RegExp(r'^Bodega\s+(de\s+)?', caseSensitive: false), ''),
        lote: actual.lote,
        rutUsuario: rutUsuario,
        syncStatus: 'PENDIENTE',
        stockResultante: nuevoStock,
      );
      await db.insert('sync_queue', tx.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    }

    final diffSign = diff >= 0 ? '+${diff.toInt()}' : '${diff.toInt()}';
    await registrarAuditoriaLocal(
      titulo: 'Ajustaste stock de ${actual.nombre} ($diffSign ${actual.unidadMedida})',
      detalle: 'Había ${actual.stockActual.toInt()} → Quedaron ${nuevoStock.toInt()} ${actual.unidadMedida} • Motivo: $motivo',
      usuario: usuarioNombre,
      entidad: 'movimiento',
      accion: 'AJUSTE_INVENTARIO',
    );
    await refreshReactiveCounters(notifyVersion: true);
    return true;
  }

  // --- Operaciones de Bodegas (CRUD) ---
  Future<List<Map<String, dynamic>>> getAllBodegas() async {
    final db = await instance.database;
    return await db.query('bodegas', where: 'activo = 1', orderBy: 'id ASC');
  }

  Future<void> crearBodegaLocal({
    required String nombre,
    required String sector,
    String responsable = 'Administrador General',
    String usuarioNombre = 'Administrador',
  }) async {
    final db = await instance.database;
    await db.insert(
      'bodegas',
      {
        'nombre': nombre.trim(),
        'sector': sector.trim(),
        'responsable': responsable.trim(),
        'activo': 1,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await registrarAuditoriaLocal(
      titulo: 'Creaste bodega ${nombre.trim()}',
      detalle: 'Sector: ${sector.trim()} • Resp: ${responsable.trim()}',
      usuario: usuarioNombre,
      entidad: 'bodega',
      accion: 'CREAR_BODEGA',
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<void> actualizarBodegaLocal({
    required int id,
    required String nombreAntiguo,
    required String nombreNuevo,
    required String sector,
    required String responsable,
    String usuarioNombre = 'Administrador',
  }) async {
    final db = await instance.database;
    await db.update(
      'bodegas',
      {
        'nombre': nombreNuevo.trim(),
        'sector': sector.trim(),
        'responsable': responsable.trim(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (nombreAntiguo != nombreNuevo.trim()) {
      await db.update(
        'insumos',
        {'bodega': nombreNuevo.trim()},
        where: 'bodega = ?',
        whereArgs: [nombreAntiguo],
      );
    }
    await registrarAuditoriaLocal(
      titulo: 'Actualizaste bodega ${nombreNuevo.trim()}',
      detalle: 'Sector: ${sector.trim()} • Resp: ${responsable.trim()}',
      usuario: usuarioNombre,
      entidad: 'bodega',
      accion: 'ACTUALIZAR_BODEGA',
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<void> eliminarBodegaLocal(int id, String nombreBodega, {String usuarioNombre = 'Administrador'}) async {
    final db = await instance.database;
    await db.update('bodegas', {'activo': 0}, where: 'id = ?', whereArgs: [id]);
    await registrarAuditoriaLocal(
      titulo: 'Desactivaste bodega $nombreBodega',
      detalle: 'Ubicación archivada del selector activo',
      usuario: usuarioNombre,
      entidad: 'bodega',
      accion: 'ELIMINAR_BODEGA',
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  // --- Operaciones de Usuarios Locales y Aprobación (CRUD Admin) ---
  Future<List<Map<String, dynamic>>> getAllUsuariosLocales() async {
    final db = await instance.database;
    return await db.query(
      'usuarios',
      where: "isGuest = 0 AND (estado_aprobacion = 'APROBADO' OR estado_aprobacion IS NULL)",
      orderBy: 'nombre ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getUsuariosPendientesAprobacion() async {
    final db = await instance.database;
    return await db.query(
      'usuarios',
      where: "estado_aprobacion = 'PENDIENTE'",
      orderBy: 'rut ASC',
    );
  }

  Future<void> registrarSolicitudCuentaLocal({
    required String rut,
    required String nombre,
    required String rol,
    required String pin,
  }) async {
    final db = await instance.database;
    await db.insert(
      'usuarios',
      {
        'rut': rut.trim(),
        'nombre': nombre.trim(),
        'rol': rol,
        'pin_hash': AuthService.instance.hashLocalPin(AuthService.instance.normalizeRut(rut), pin.trim()),
        'isGuest': 0,
        'activo': 0,
        'estado_aprobacion': 'PENDIENTE',
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await registrarAuditoriaLocal(
      titulo: 'Solicitud de cuenta registrada',
      detalle: '${nombre.trim()} (${rut.trim()}) solicitó rol $rol',
      usuario: nombre.trim(),
      rol: rol,
      entidad: 'usuario',
      accion: 'SOLICITUD_REGISTRO',
    );
  }

  Future<void> resolverAprobacionUsuario({
    required String rut,
    required bool aprobar,
    String usuarioAdmin = 'Administrador',
  }) async {
    final db = await instance.database;
    if (aprobar) {
      await db.update(
        'usuarios',
        {'activo': 1, 'estado_aprobacion': 'APROBADO'},
        where: 'rut = ?',
        whereArgs: [rut],
      );
      await registrarAuditoriaLocal(
        titulo: 'Aprobaste cuenta $rut',
        detalle: 'Acceso habilitado para operar en terreno',
        usuario: usuarioAdmin,
        entidad: 'usuario',
        accion: 'APROBAR_USUARIO',
      );
    } else {
      await db.delete('usuarios', where: 'rut = ?', whereArgs: [rut]);
      await registrarAuditoriaLocal(
        titulo: 'Rechazaste solicitud $rut',
        detalle: 'Solicitud de cuenta descartada por administración',
        usuario: usuarioAdmin,
        entidad: 'usuario',
        accion: 'RECHAZAR_USUARIO',
      );
    }
  }

  Future<void> guardarUsuarioLocal({
    required String rut,
    required String nombre,
    required String rol,
    String pin = '123456',
    bool activo = true,
    String usuarioAdmin = 'Administrador',
  }) async {
    final db = await instance.database;
    await db.insert(
      'usuarios',
      {
        'rut': rut.trim(),
        'nombre': nombre.trim(),
        'rol': rol,
        'pin_hash': AuthService.instance.hashLocalPin(AuthService.instance.normalizeRut(rut), pin.trim()),
        'isGuest': 0,
        'activo': activo ? 1 : 0,
        'estado_aprobacion': 'APROBADO',
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await registrarAuditoriaLocal(
      titulo: 'Actualizaste acceso de ${nombre.trim()}',
      detalle: 'RUT: ${rut.trim()} • Rol: $rol • ${activo ? "Activo" : "Inactivo"}',
      usuario: usuarioAdmin,
      entidad: 'usuario',
      accion: 'GESTION_USUARIO',
    );
  }

  /// Actualiza únicamente el estado `activo` de un usuario local sin alterar su `pin_hash`.
  Future<void> actualizarEstadoUsuarioLocal({
    required String rut,
    required bool activo,
    String usuarioAdmin = 'Administrador',
  }) async {
    final db = await instance.database;
    final cleanTarget = AuthService.instance.normalizeRut(rut);
    final updated = await db.update(
      'usuarios',
      {'activo': activo ? 1 : 0},
      where: 'rut = ?',
      whereArgs: [rut.trim()],
    );
    if (updated == 0 && cleanTarget.isNotEmpty) {
      final rows = await db.query('usuarios', columns: ['rut']);
      for (final row in rows) {
        final existingRut = row['rut']?.toString() ?? '';
        if (AuthService.instance.normalizeRut(existingRut) == cleanTarget) {
          await db.update(
            'usuarios',
            {'activo': activo ? 1 : 0},
            where: 'rut = ?',
            whereArgs: [existingRut],
          );
          break;
        }
      }
    }
    await registrarAuditoriaLocal(
      titulo: activo ? 'Activaste usuario ${rut.trim()}' : 'Desactivaste usuario ${rut.trim()}',
      detalle: 'RUT: ${rut.trim()} • Estado: ${activo ? "Activo" : "Inactivo"}',
      usuario: usuarioAdmin,
      entidad: 'usuario',
      accion: activo ? 'ACTIVAR_USUARIO' : 'DESACTIVAR_USUARIO',
    );
  }

  // --- Operaciones de Auditoría Local ---
  Future<void> registrarAuditoriaLocal({
    required String titulo,
    required String detalle,
    String usuario = 'Administrador',
    String rol = 'ADMINISTRADOR',
    String entidad = 'producto',
    String accion = 'ACTUALIZAR_PRODUCTO',
  }) async {
    final db = await instance.database;
    await db.insert('auditoria_local', {
      'titulo': titulo,
      'detalle': detalle,
      'usuario': usuario,
      'rol': rol,
      'entidad': entidad,
      'accion': accion,
      'fecha': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getAuditoriaReciente({int limit = 25}) async {
    final db = await instance.database;
    return await db.query('auditoria_local', orderBy: 'id DESC', limit: limit);
  }

  // --- Operaciones de Cola de Sincronización (Offline Queue) ---
  Future<void> encolarTransaccion(SyncTransactionModel tx) async {
    final db = await instance.database;
    await db.insert('sync_queue', tx.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<List<SyncTransactionModel>> getTransaccionesPendientes() async {
    final db = await instance.database;
    // Excluir "poison pills" con intentos >= 5 para que no bloqueen ni reenvíen indefinidamente el lote
    final result = await db.query(
      'sync_queue',
      where: "sync_status = 'PENDIENTE' OR (sync_status = 'ERROR' AND COALESCE(intentos, 0) < 5)",
      orderBy: 'fecha_local ASC',
    );
    return result.map((e) => SyncTransactionModel.fromMap(e)).toList();
  }

  Future<List<SyncTransactionModel>> getTransaccionesConError() async {
    final db = await instance.database;
    final result = await db.query(
      'sync_queue',
      where: "sync_status = 'ERROR'",
      orderBy: 'fecha_local DESC',
    );
    return result.map((e) => SyncTransactionModel.fromMap(e)).toList();
  }

  Future<List<SyncTransactionModel>> getHistorialMovimientos() async {
    final db = await instance.database;
    final result = await db.query('sync_queue', orderBy: 'fecha_local DESC');
    return result.map((e) => SyncTransactionModel.fromMap(e)).toList();
  }

  Future<int> countTransaccionesPendientes() async {
    final db = await instance.database;
    final result = await db.rawQuery(
      "SELECT COUNT(*) as count FROM sync_queue WHERE sync_status IN ('PENDIENTE', 'ERROR')",
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<void> marcarTransaccionSincronizada(String clientUuid, String serverId) async {
    final db = await instance.database;
    await db.update(
      'sync_queue',
      {
        'sync_status': 'SINCRONIZADO',
        'server_id': serverId,
        'error_mensaje': null,
      },
      where: 'client_uuid = ?',
      whereArgs: [clientUuid],
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<void> marcarTransaccionError(
    String clientUuid,
    String error, {
    bool permanent = false,
  }) async {
    final db = await instance.database;
    if (permanent) {
      await db.rawUpdate(
        "UPDATE sync_queue SET sync_status = 'ERROR', error_mensaje = ?, intentos = 5 WHERE client_uuid = ?",
        [error, clientUuid],
      );
    } else {
      await db.rawUpdate(
        "UPDATE sync_queue SET sync_status = 'ERROR', error_mensaje = ?, intentos = MIN(5, COALESCE(intentos, 0) + 1) WHERE client_uuid = ?",
        [error, clientUuid],
      );
    }
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<void> reintentarTransaccionError(String clientUuid) async {
    final db = await instance.database;
    await db.update(
      'sync_queue',
      {
        'sync_status': 'PENDIENTE',
        'intentos': 0,
        'error_mensaje': null,
      },
      where: 'client_uuid = ?',
      whereArgs: [clientUuid],
    );
    await refreshReactiveCounters(notifyVersion: true);
  }

  Future<void> descartarTransaccionError(String clientUuid) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_queue',
        where: 'client_uuid = ?',
        whereArgs: [clientUuid],
      );
      if (rows.isNotEmpty) {
        final row = rows.first;
        final insumoId = row['insumo_id']?.toString() ?? '';
        final tipo = (row['tipo_movimiento'] ?? '').toString().toUpperCase();
        final qty = (row['cantidad'] as num?)?.toDouble() ?? 0.0;
        if (insumoId.isNotEmpty && qty > 0) {
          final insumoRows = await txn.query(
            'insumos',
            where: 'id = ?',
            whereArgs: [insumoId],
          );
          if (insumoRows.isNotEmpty) {
            final currentStock = (insumoRows.first['stock_actual'] as num?)?.toDouble() ?? 0.0;
            double? revertedStock;
            if (tipo == 'EGRESO' || tipo == 'RETIRO') {
              revertedStock = currentStock + qty;
            } else if (tipo == 'INGRESO') {
              revertedStock = (currentStock - qty).clamp(0.0, double.infinity);
            }
            if (revertedStock != null) {
              await txn.update(
                'insumos',
                {'stock_actual': revertedStock},
                where: 'id = ?',
                whereArgs: [insumoId],
              );
            }
          }
        }
        await txn.delete('sync_queue', where: 'client_uuid = ?', whereArgs: [clientUuid]);
      }
    });
    await refreshReactiveCounters(notifyVersion: true);
  }

  // --- Operaciones de Compras y Proveedores (v10) ---

  /// Registra una compra de forma transaccional:
  /// inserta cabecera `compras` + líneas `compra_detalle`, suma stock en `insumos`,
  /// encola movimientos `INGRESO` en `sync_queue` con `documentoReferencia` y deja auditoría local.
  Future<CompraModel> registrarCompraLocal(
    CompraModel compra, {
    String usuarioNombre = 'Administrador',
    bool encolarSync = false,
  }) async {
    final db = await instance.database;
    final totalCalculado = compra.montoTotal > 0
        ? compra.montoTotal
        : compra.items.fold<double>(0.0, (acc, it) => acc + it.subtotal);
    final compraFinal = compra.copyWith(montoTotal: totalCalculado);
    final docRef = compraFinal.documentoReferencia;

    await db.transaction((txn) async {
      await txn.insert(
        'compras',
        compraFinal.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      if (compraFinal.proveedor.trim().isNotEmpty) {
        await txn.insert(
          'proveedores',
          {'nombre': compraFinal.proveedor.trim(), 'rut': null},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      for (final item in compraFinal.items) {
        await txn.insert('compra_detalle', item.toMap(compraId: compraFinal.id));

        final insumoRows = await txn.query(
          'insumos',
          where: 'id = ?',
          whereArgs: [item.insumoId],
        );

        double? nuevoStock;
        if (insumoRows.isNotEmpty) {
          final currentStock = (insumoRows.first['stock_actual'] as num?)?.toDouble() ?? 0.0;
          nuevoStock = currentStock + item.cantidad;
          final updateInsumo = <String, Object?>{'stock_actual': nuevoStock};
          if (item.lote != null && item.lote!.trim().isNotEmpty) {
            updateInsumo['lote'] = item.lote!.trim().toUpperCase();
          }
          if (item.fechaVencimiento != null && item.fechaVencimiento!.trim().isNotEmpty) {
            updateInsumo['fecha_vencimiento'] = item.fechaVencimiento!.trim();
          }
          if (item.costoUnitario > 0) {
            updateInsumo['precio_referencia'] = item.costoUnitario;
          }
          await txn.update(
            'insumos',
            updateInsumo,
            where: 'id = ?',
            whereArgs: [item.insumoId],
          );
        }

        if (encolarSync) {
          final tx = SyncTransactionModel(
            insumoId: item.insumoId,
            insumoCodigo: item.insumoCodigo,
            insumoNombre: item.insumoNombre,
            tipoMovimiento: 'INGRESO',
            cantidad: item.cantidad,
            unidadMedida: item.unidadMedida,
            observacion: 'Compra $docRef · ${compraFinal.proveedor}',
            documentoReferencia: docRef,
            fechaLocal: compraFinal.fecha,
            rutUsuario: compraFinal.rutUsuario,
            syncStatus: 'PENDIENTE',
            stockResultante: nuevoStock,
            lote: item.lote,
          );
          await txn.insert(
            'sync_queue',
            tx.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      await txn.insert('auditoria_local', {
        'titulo': 'Compra $docRef · ${compraFinal.proveedor}',
        'detalle': '${compraFinal.items.length} ítem(s) • Total CLP \$${compraFinal.montoTotal.round()}',
        'usuario': usuarioNombre,
        'rol': 'ADMINISTRADOR',
        'entidad': 'compra',
        'accion': 'REGISTRAR_COMPRA',
        'fecha': DateTime.now().toIso8601String(),
      });
    });

    await refreshReactiveCounters(notifyVersion: true);
    return compraFinal;
  }

  Future<List<CompraModel>> _hydrateComprasWithItems(
    Database db,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return [];

    final ids = rows.map((r) => r['id']?.toString() ?? '').where((id) => id.isNotEmpty).toList();
    final itemsByCompra = <String, List<CompraItemModel>>{};
    if (ids.isNotEmpty) {
      final placeholders = List.filled(ids.length, '?').join(',');
      final detailRows = await db.query(
        'compra_detalle',
        where: 'compra_id IN ($placeholders)',
        whereArgs: ids,
        orderBy: 'id ASC',
      );
      for (final d in detailRows) {
        final cId = d['compra_id']?.toString() ?? '';
        if (cId.isEmpty) continue;
        itemsByCompra.putIfAbsent(cId, () => []).add(CompraItemModel.fromMap(d));
      }
    }

    return rows.map((r) {
      final cId = r['id']?.toString() ?? '';
      return CompraModel.fromMap(r, items: itemsByCompra[cId] ?? const []);
    }).toList();
  }

  /// Lista compras registradas localmente (opcionalmente filtradas por mes 'YYYY-MM') con sus ítems.
  Future<List<CompraModel>> getCompras({String? mes}) async {
    final db = await instance.database;
    final cleanMes = mes?.trim();
    final rows = await db.query(
      'compras',
      where: (cleanMes != null && cleanMes.isNotEmpty) ? 'fecha LIKE ?' : null,
      whereArgs: (cleanMes != null && cleanMes.isNotEmpty) ? ['$cleanMes%'] : null,
      orderBy: 'fecha DESC',
    );
    return _hydrateComprasWithItems(db, rows);
  }

  /// Retorna las compras con `sync_status = 'PENDIENTE'` junto a sus ítems de `compra_detalle`.
  Future<List<CompraModel>> getComprasPendientes() async {
    final db = await instance.database;
    final rows = await db.query(
      'compras',
      where: "sync_status = 'PENDIENTE'",
      orderBy: 'fecha ASC',
    );
    return _hydrateComprasWithItems(db, rows);
  }

  /// Devuelve el maestro local de proveedores ordenado alfabéticamente.
  Future<List<Map<String, dynamic>>> getAllProveedores() async {
    final db = await instance.database;
    return await db.query('proveedores', orderBy: 'nombre ASC');
  }

  Future<void> marcarCompraSincronizada(String compraId) async {
    final db = await instance.database;
    await db.update(
      'compras',
      {'sync_status': 'SINCRONIZADO'},
      where: 'id = ?',
      whereArgs: [compraId],
    );
    await refreshReactiveCounters(notifyVersion: true);
  }
}
