# Documentación UML e Interacción del Sistema — AgroStock-APP

> [!NOTE]
> Todos los diagramas de este documento han sido modelados directamente a partir de la implementación real del repositorio **AgroStock-APP** (aplicación móvil Flutter *Offline-First* con SQLite v8, API REST FastAPI, PostgreSQL en Railway, réplica espejo en Supabase y patrón Outbox hacia MongoDB Atlas).

> **Documentación complementaria (Modelo 4+1 de Kruchten):** [DIAGRAMAS_4MAS1_KRUCHTEN.md](./DIAGRAMAS_4MAS1_KRUCHTEN.md) · **Galería PNG alta resolución:** [diagramas_png/README.md](./diagramas_png/README.md)

---

## 1. Diagramas de Clases

El sistema se divide en dos dominios complementarios: el **modelo de dominio y servicios del Backend (FastAPI / SQLAlchemy)** y el **modelo cliente Offline-First (Flutter / Dart)**.

### 1.1 Diagrama de Clases — Dominio, Persistencia y Servicios Backend

PNG alta resolución (`13176 × 7060 px`): [`01_diagrama_clases_backend.png`](./diagramas_png/01_diagrama_clases_backend.png)

Basado en [models.py](../backend/models.py), [security.py](../backend/security.py), [movimiento_service.py](../backend/services/movimiento_service.py), [mongo_outbox.py](../backend/mongo_outbox.py) y [supabase_mirror.py](../backend/supabase_mirror.py).

```mermaid
classDiagram
    direction TB

    class Rol {
        +int id_rol
        +str nombre_rol
        +str descripcion
    }

    class Usuario {
        +UUID id_usuario
        +int id_rol
        +str identificador
        +str nombre_completo
        +str pin_hash
        +bool activo
        +int failed_attempts
        +DateTime locked_until
        +DateTime creado_en
    }

    class RefreshToken {
        +UUID id_token
        +UUID id_usuario
        +str token_hash
        +DateTime expires_at
        +bool revoked
        +DateTime creado_en
    }

    class Bodega {
        +int id_bodega
        +str nombre_ubicacion
        +str sector_predio
        +bool activo
    }

    class Categoria {
        +int id_categoria
        +str nombre_categoria
        +bool exige_trazabilidad
    }

    class Producto {
        +int id_producto
        +int id_bodega
        +int id_categoria
        +str codigo_sku
        +str descripcion
        +str detalle_tecnico
        +float stock_actual
        +float stock_minimo
        +str unidad_medida
        +bool activo
    }

    class Animal {
        +UUID id_animal
        +str diio
        +str estado
    }

    class Proveedor {
        +int id_proveedor
        +str identificador
        +str razon_social
        +bool activo
    }

    class Movimiento {
        +UUID id_movimiento
        +UUID id_transaccion_local
        +UUID id_usuario
        +int id_producto
        +UUID id_animal
        +int id_proveedor
        +str tipo_operacion
        +float cantidad
        +bool requiere_diio
        +str documento_referencia
        +str observacion
        +DateTime fecha_hora_cliente
        +DateTime recibido_en
        +str estado_sincronizacion
    }

    class RegistroAuditoria {
        +UUID id_auditoria
        +UUID id_usuario
        +str accion
        +str entidad
        +str id_entidad
        +DateTime creado_en
        +JSON detalle
    }

    class SyncOutbox {
        +UUID id_evento
        +UUID id_movimiento
        +UUID id_transaccion_local
        +JSON documento_json
        +str estado
        +int intentos
        +str last_error_code
        +DateTime creado_en
        +DateTime procesado_en
    }

    class SecurityRBAC {
        <<service>>
        +dict ROLE_PERMISSIONS
        +hash_pin(pin) str
        +verify_pin(pin, pin_hash) bool
        +create_access_token(user) str
        +create_raw_refresh_token() str
        +get_current_user(credentials, db) Usuario
        +has_permission(role_name, permission) bool
        +normalize_rut(rut) str
        +normalize_diio(raw) str
    }

    class MovimientoService {
        <<service>>
        +procesar_movimiento_transaccional(db, user, item) dict
    }

    class MongoOutboxService {
        <<service>>
        +build_event_document(tx, payload) dict
        +get_mongo_collection() SyncEventsCollection
        +upsert_sync_event(col, doc) void
        +process_outbox_pending(db, limit) dict
    }

    class SupabaseMirrorService {
        <<service>>
        +is_supabase_enabled() bool
        +supabase_upsert(table, records, on_conflict) bool
        +mirror_movimiento_bundle(bundle) void
        +mirror_user_and_audit(user, audit) void
        +mirror_product_and_audit(prod, audit) void
        +sync_all_to_supabase(db) dict
        +fire_and_forget_supabase(coro) void
    }

    Rol "1" --> "0..*" Usuario : clasifica
    Usuario "1" --> "0..*" RefreshToken : posee
    Usuario "1" --> "0..*" Movimiento : registra
    Usuario "1" --> "0..*" RegistroAuditoria : genera
    Bodega "1" --> "0..*" Producto : almacena
    Categoria "1" --> "0..*" Producto : agrupa
    Producto "1" --> "0..*" Movimiento : afecta_stock
    Animal "0..1" <-- "0..*" Movimiento : traza_diio
    Proveedor "0..1" <-- "0..*" Movimiento : suministra
    Movimiento "0..1" --> "0..*" SyncOutbox : origina_evento

    MovimientoService ..> SecurityRBAC : valida_permisos
    MovimientoService ..> Producto : actualiza_atomicamente
    MovimientoService ..> Movimiento : persiste
    MovimientoService ..> Animal : verifica_diio
    MovimientoService ..> RegistroAuditoria : audita
    MovimientoService ..> SyncOutbox : encola
    MovimientoService ..> SupabaseMirrorService : replica_async
    MongoOutboxService ..> SyncOutbox : drena_pendientes
```

---

### 1.2 Diagrama de Clases — Cliente Móvil Flutter (Offline-First)

PNG alta resolución (`11492 × 8060 px`): [`02_diagrama_clases_frontend_flutter.png`](./diagramas_png/02_diagrama_clases_frontend_flutter.png)

Basado en [user_model.dart](../lib/models/user_model.dart), [insumo_model.dart](../lib/models/insumo_model.dart), [sync_transaction_model.dart](../lib/models/sync_transaction_model.dart), [auth_service.dart](../lib/services/auth_service.dart), [sync_service.dart](../lib/services/sync_service.dart), [database_helper.dart](../lib/core/database/database_helper.dart) y [agro_data_bus.dart](../lib/core/state/agro_data_bus.dart).

```mermaid
classDiagram
    direction LR

    class StockStatusLevel {
        <<enumeration>>
        optimal
        warning
        critical
    }

    class ExpiryStatusLevel {
        <<enumeration>>
        none
        valid
        expiringSoon
        expired
    }

    class UserModel {
        +String rut
        +String nombre
        +String rol
        +String token
        +String refreshToken
        +bool isGuest
        +UserModel guest()
        +UserModel fromJson(Map json)
        +Map toJson()
        +UserModel fromMap(Map map)
        +Map toMap()
    }

    class InsumoModel {
        +String id
        +String codigo
        +String nombre
        +String categoria
        +String descripcion
        +double stockActual
        +double stockMinimo
        +String unidadMedida
        +bool requiresDiio
        +String bodega
        +bool activo
        +String presentacion
        +String lote
        +String fechaVencimiento
        +int diasResguardoLeche
        +bool bajoStock()
        +bool agotado()
        +StockStatusLevel stockStatus()
        +ExpiryStatusLevel expiryStatus()
        +int diasParaVencer()
        +bool tieneAlertaVencimiento()
        +InsumoModel copyWith()
        +Map toMap()
    }

    class SyncTransactionModel {
        +String clientUuid
        +String insumoId
        +String insumoCodigo
        +String insumoNombre
        +String tipoMovimiento
        +double cantidad
        +String unidadMedida
        +String observacion
        +String diio
        +String documentoReferencia
        +String fechaLocal
        +String rutUsuario
        +String syncStatus
        +String serverId
        +String errorMensaje
        +int intentos
        +double stockResultante
        +String centroCosto
        +String lote
        +bool isIngreso()
        +bool isTraspaso()
        +bool isSalida()
        +Map toMap()
        +Map toApiPayload()
    }

    class AuthService {
        <<singleton>>
        -UserModel _currentUser
        +UserModel currentUser()
        +bool hasRemoteSession()
        +Map authHeaders()
        +String hashLocalPin(cleanRut, pin)
        +Future~UserModel~ loginWithRutAndPin(rut, pin)
        +Future~UserModel~ loginAsGuest()
        +Future~bool~ refreshSession()
        +Future~void~ logout()
    }

    class SyncService {
        <<singleton>>
        +Future~SyncResult~ sincronizarColaPendiente()
        +Future~bool~ sincronizarCatalogoDesdeApi()
        +Future~int~ sincronizarProductosLocalesPendientes()
        +Future~ApiActionResult~ crearProductoRemoto(datos)
        +Future~ApiActionResult~ actualizarProductoRemoto(insumo)
        +Future~ApiActionResult~ crearUsuarioRemoto(datos)
        +Future~ApiActionResult~ postAdminAction(path)
    }

    class SyncResult {
        +bool success
        +int totalProcesados
        +int totalRechazados
        +String mensaje
    }

    class ApiActionResult {
        +bool ok
        +int statusCode
        +String message
        +dynamic data
    }

    class DatabaseHelper {
        <<singleton>>
        -Database _database
        +List~InsumoModel~ getAllInsumos()
        +Future~bool~ descontarStockLocal(id, qty)
        +Future~bool~ sumarStockLocal(id, qty)
        +Future~bool~ registrarTraspasoBodegaLocal(params)
        +Future~bool~ ajustarStockDirectoLocal(params)
        +Future~Map~ buscarAnimalPorDiio(rawDiio)
        +List~Map~ getAnimalesEnResguardoLeche()
        +Future~void~ encolarTransaccion(tx)
        +List~SyncTransactionModel~ getTransaccionesPendientes()
        +Future~void~ marcarTransaccionSincronizada(uuid, serverId)
        +Future~void~ marcarTransaccionError(uuid, error, permanent)
        +Future~void~ marcarInsumoSincronizadoYRemapear(oldId, newId, sku)
        +Future~Map~ getPendingStockDeltasByInsumo()
        +Future~void~ refreshReactiveCounters()
    }

    class AgroDataBus {
        <<singleton>>
        +ValueNotifier~int~ version
        +ValueNotifier~int~ pendingSyncCount
        +ValueNotifier~int~ activeAlertsCount
        +ValueNotifier~String~ selectedBodega
        +ValueNotifier~int~ controlTabSegment
        +void notifyDataChanged()
        +void setPendingSyncCount(count)
        +void setActiveAlertsCount(count)
        +void setSelectedBodega(bodega)
    }

    InsumoModel --> StockStatusLevel : evalua
    InsumoModel --> ExpiryStatusLevel : evalua_FEFO
    AuthService "1" o-- "0..1" UserModel : sesion_activa
    AuthService ..> DatabaseHelper : cache_offline
    SyncService ..> AuthService : headers_y_refresh_JWT
    SyncService ..> DatabaseHelper : lee_cola_y_actualiza
    SyncService ..> SyncResult : retorna
    SyncService ..> ApiActionResult : retorna
    DatabaseHelper ..> InsumoModel : gestiona
    DatabaseHelper ..> SyncTransactionModel : encola_y_consulta
    DatabaseHelper ..> AgroDataBus : notifica_cambios
```

---

## 2. Diagramas de Secuencias

A continuación se detallan los **4 flujos operativos críticos** que gobiernan AgroStock-APP.

### 2.1 Secuencia de Autenticación Híbrida (Online JWT + Fallback Offline SQLite)

PNG alta resolución (`10192 × 9516 px`): [`03_diagrama_secuencia_autenticacion.png`](./diagramas_png/03_diagrama_secuencia_autenticacion.png)

```mermaid
sequenceDiagram
    autonumber
    actor User as Usuario de Terreno
    participant UI as LoginScreen
    participant Auth as AuthService
    participant API as FastAPI Auth
    participant PG as PostgreSQL
    participant SB as Supabase Mirror
    participant SQLite as SQLite Local

    User->>UI: Ingresa RUT y PIN de 6 dígitos
    UI->>Auth: loginWithRutAndPin(rut, pin)
    Auth->>Auth: normalize_rut() y hashLocalPin()

    alt Conexión disponible con FastAPI
        Auth->>API: POST /api/v1/auth/login {rut, pin}
        API->>PG: SELECT usuario JOIN rol WHERE identificador = rut
        PG-->>API: Registro Usuario + pin_hash (Argon2id)

        alt Cuenta bloqueada (locked_until > now)
            API-->>Auth: HTTP 429 Cuenta bloqueada temporalmente
            Auth-->>UI: Exception (bloqueo temporal)
            UI-->>User: Muestra alerta de bloqueo
        else PIN incorrecto
            API->>PG: failed_attempts++ (bloqueo 5 min si >= 5) + RegistroAuditoria(LOGIN_FALLIDO)
            API--)SB: fire_and_forget mirror_user_and_audit()
            API-->>Auth: HTTP 401 PIN incorrecto
            Auth-->>UI: Exception (PIN incorrecto)
            UI-->>User: Muestra error de credenciales
        else PIN válido
            API->>PG: Resetea failed_attempts + INSERT RefreshToken + RegistroAuditoria(LOGIN_EXITOSO)
            API--)SB: fire_and_forget mirror_user_and_audit()
            API-->>Auth: HTTP 200 TokenResponse (JWT 15m + Refresh 7d + rol)
            Auth->>SQLite: UPSERT usuarios (pin_hash local + tokens)
            Auth-->>UI: UserModel autenticado
            UI-->>User: Navega a MainNavigationScreen
        end
    else Sin conexión / Timeout de red (Modo Offline)
        Auth->>SQLite: SELECT usuarios WHERE rut AND pin_hash AND activo = 1
        alt Credenciales válidas en caché local
            SQLite-->>Auth: Registro local del usuario
            Auth-->>UI: UserModel (sesión offline)
            UI-->>User: Navega a MainNavigationScreen (Modo Offline)
        else Sin coincidencia local
            SQLite-->>Auth: Vacío
            Auth-->>UI: Exception (credenciales inválidas)
            UI-->>User: Muestra mensaje de error
        end
    end
```

---

### 2.2 Secuencia de Retiro Sanitario con Trazabilidad DIIO y FEFO (Offline-First)

PNG alta resolución (`7880 × 7164 px`): [`04_diagrama_secuencia_retiro_diio.png`](./diagramas_png/04_diagrama_secuencia_retiro_diio.png)

```mermaid
sequenceDiagram
    autonumber
    actor Op as Operario Sanitario
    participant UI as QuickMovement o RegistrarRetiro
    participant Auth as AuthService
    participant DB as SQLite Local
    participant Bus as AgroDataBus

    Op->>UI: Selecciona insumo (o escanea SKU) y define cantidad
    UI->>UI: Valida stock disponible y estado FEFO (vencimiento)

    opt Insumo vencido según FEFO
        UI-->>Op: Solicita confirmación explícita de excepción
        Op->>UI: Confirma responsabilidad de uso
    end

    UI->>Auth: Consulta rol de currentUser
    alt Insumo exige DIIO y rol no autorizado
        UI-->>Op: Bloquea operación (requiere OPERARIO_SANITARIO o ADMINISTRADOR)
    else Insumo exige DIIO y rol autorizado
        Op->>UI: Ingresa o selecciona arete DIIO (ej. 152 034 871)
        UI->>DB: buscarAnimalPorDiio(diio)
        DB-->>UI: Registro animal (estado ACTIVO / INACTIVO)

        alt Animal no existe o está INACTIVO
            UI-->>Op: Impide confirmar retiro sanitario
        else Animal ACTIVO
            Op->>UI: Confirma registro de salida
            UI->>DB: descontarStockLocal(insumoId, cantidad) [transacción stock >= qty]
            DB-->>UI: Stock local actualizado (ok = true)
            UI->>UI: Crea SyncTransactionModel (UUID v4, tipo EGRESO, estado PENDIENTE)
            UI->>DB: encolarTransaccion(tx) -> INSERT sync_queue
            DB->>Bus: setPendingSyncCount() + setActiveAlertsCount() + notifyDataChanged()
            Bus-->>UI: Refresca KPIs, alertas de resguardo leche y badge Control
            UI-->>Op: Muestra comprobante local (RetiroSuccessScreen / SnackBar)
        end
    end
```

---

### 2.3 Secuencia de Sincronización Batch Idempotente, Outbox MongoDB y Réplica Supabase

PNG alta resolución (`12904 × 12780 px`): [`05_diagrama_secuencia_sync_batch.png`](./diagramas_png/05_diagrama_secuencia_sync_batch.png)

```mermaid
sequenceDiagram
    autonumber
    participant Net as Connectivity Listener
    participant Sync as SyncService
    participant DB as SQLite Local
    participant Auth as AuthService
    participant API as FastAPI Sync Batch
    participant Svc as MovimientoService
    participant PG as PostgreSQL
    participant SB as Supabase Mirror
    participant Mongo as MongoDB Atlas

    Net->>Sync: Reconexión detectada -> sincronizarColaPendiente()

    rect rgb(235, 248, 242)
        Note over Sync,API: Fase 1 — Subida de productos creados offline (synced = 0)
        Sync->>DB: getInsumosNoSincronizados()
        loop Por cada producto offline pendiente
            Sync->>API: POST /api/v1/insumos (Bearer JWT)
            API->>PG: INSERT producto + RegistroAuditoria
            API-->>Sync: HTTP 201 InsumoOut (id_producto canónico)
            Sync->>DB: marcarInsumoSincronizadoYRemapear(oldId, serverId, sku)
        end
    end

    rect rgb(238, 244, 255)
        Note over Sync,PG: Fase 2 — Sincronización por lote idempotente
        Sync->>DB: getTransaccionesPendientes() (intentos < 5)
        Sync->>API: POST /api/v1/sync/batch {transacciones[]}

        opt HTTP 401 Token expirado
            Sync->>Auth: refreshSession() -> POST /api/v1/auth/refresh
            Auth-->>Sync: Nuevo JWT Access + Refresh rotado
            Sync->>API: Reintenta POST /api/v1/sync/batch con nuevo Bearer JWT
        end

        loop Por cada transacción del lote
            API->>Svc: procesar_movimiento_transaccional(db, user, tx)
            Svc->>PG: SELECT movimiento WHERE id_transaccion_local = uuid
            alt Transacción ya existe (Idempotencia)
                PG-->>Svc: Movimiento existente
                Svc-->>API: estado = YA_PROCESADO (no altera stock)
            else Transacción nueva
                Svc->>Svc: Valida RBAC servidor + Producto + DIIO + Proveedor
                Svc->>PG: UPDATE producto SET stock_actual = ... WHERE stock_actual >= qty
                alt Validación o stock insuficiente falla
                    Svc->>PG: ROLLBACK transacción individual
                    Svc-->>API: Agrega a lista rechazados[] (status_code + detail)
                else Operación válida
                    Svc->>PG: INSERT movimiento + RegistroAuditoria + SyncOutbox(PENDIENTE)
                    Svc->>PG: COMMIT
                    Svc--)SB: fire_and_forget mirror_movimiento_bundle()
                    Svc-->>API: Agrega a lista procesados[] (server_transaction_id)
                end
            end
        end

        API-->>Sync: HTTP 200 {procesados[], rechazados[]}
        Sync->>DB: marcarTransaccionSincronizada() / marcarTransaccionError(permanent)
    end

    rect rgb(252, 246, 234)
        Note over Sync,DB: Fase 3 — Reconciliación de catálogo preservando deltas pendientes
        Sync->>API: GET /api/v1/insumos
        API-->>Sync: Catálogo actualizado desde PostgreSQL
        Sync->>DB: getPendingStockDeltasByInsumo() + UPSERT insumos (preserva FEFO)
        Sync->>DB: refreshReactiveCounters(notifyVersion = true)
    end

    rect rgb(245, 240, 252)
        Note over API,Mongo: Fase 4 — Drenaje asíncrono del Outbox Documental (Admin / Job)
        API->>PG: SELECT sync_outbox WHERE estado IN (PENDIENTE, ERROR)
        API->>Mongo: upsert_sync_event(id_transaccion_local) en sync_events
        Mongo-->>API: Confirmación idempotente
        API->>PG: UPDATE sync_outbox SET estado = ENVIADO, procesado_en = now()
    end
```

---

### 2.4 Secuencia de Ingreso con Guía, Gestión Administrativa y Aprobación de Cuentas

PNG alta resolución (`9424 × 7308 px`): [`06_diagrama_secuencia_ingreso_admin.png`](./diagramas_png/06_diagrama_secuencia_ingreso_admin.png)

```mermaid
sequenceDiagram
    autonumber
    actor Admin as Administrador o Bodeguero
    participant UI as Pantallas Admin e Ingreso
    participant DB as SQLite Local
    participant Sync as SyncService
    participant API as FastAPI Insumos y Admin
    participant PG as PostgreSQL
    participant SB as Supabase Mirror

    alt Recepción de Insumo con Guía de Despacho
        Admin->>UI: Selecciona insumo, cantidad, guía y lote/vencimiento
        UI->>DB: sumarStockLocal(id, qty, bodega, lote, fechaVenc)
        UI->>DB: encolarTransaccion(tipo INGRESO, documentoReferencia)
        DB-->>UI: Stock actualizado y evento encolado (PENDIENTE)
    else Creación / Edición de Producto en Catálogo
        Admin->>UI: Completa formulario CRUD de producto
        UI->>Sync: crearProductoRemoto() o actualizarProductoRemoto()
        alt Servidor accesible
            Sync->>API: POST / PATCH /api/v1/insumos
            API->>PG: INSERT/UPDATE producto + RegistroAuditoria
            API--)SB: fire_and_forget mirror_product_and_audit()
            API-->>Sync: HTTP 200/201 InsumoOut
            Sync-->>UI: Sincronizado con ID canónico
            UI->>DB: Guarda en SQLite (synced = 1)
        else Sin conexión
            UI->>DB: crearInsumoLocal(synced = 0) + auditoria_local
        end
    else Aprobación de Solicitud de Usuario (Solo Administrador)
        Admin->>UI: Aprueba solicitud pendiente en AdminReportesScreen
        UI->>DB: resolverAprobacionUsuario(rut, aprobar = true)
        UI->>Sync: crearUsuarioRemoto(rut, nombre, rol, pin)
        Sync->>API: POST /api/v1/admin/usuarios
        API->>PG: INSERT usuario (Argon2id) + RegistroAuditoria
        API--)SB: fire_and_forget mirror_user_and_audit()
        API-->>Sync: HTTP 201 Usuario creado
    end
```

---

## 3. Diagrama de Casos de Uso

PNG alta resolución (`7064 × 13404 px`): [`07_diagrama_casos_de_uso.png`](./diagramas_png/07_diagrama_casos_de_uso.png)

Modelado a partir de los 4 perfiles RBAC oficiales definidos en [security.py](../backend/security.py) y todas las pantallas y endpoints del sistema.

```mermaid
flowchart LR
    subgraph ActoresPrimarios["Actores Primarios (Jerarquía RBAC)"]
        direction TB
        OP(("Operario General"))
        OPS(("Operario Sanitario"))
        BOD(("Asistente de Bodega"))
        ADM(("Administrador"))

        OPS ==>|"hereda permisos"| OP
        BOD ==>|"hereda permisos"| OP
        ADM ==>|"hereda permisos"| OPS
        ADM ==>|"hereda permisos"| BOD
    end

    subgraph Sistema["Sistema AgroStock — App Flutter Offline-First + API FastAPI"]
        direction TB

        subgraph ModAuth["Autenticación y Sesión"]
            direction LR
            UC01(["CU-01: Iniciar sesión RUT + PIN"])
            UC02(["CU-02: Solicitar creación de cuenta"])
            UC03(["CU-03: Rotar JWT y cerrar sesión"])
            UC04(["CU-04: Bloqueo temporal por 5 fallos"])
        end

        subgraph ModTerreno["Operación en Terreno y Trazabilidad SAG"]
            direction LR
            UC05(["CU-05: Consultar Dashboard KPIs y Catálogo FEFO"])
            UC06(["CU-06: Escanear SKU o buscar insumo"])
            UC07(["CU-07: Registrar egreso general"])
            UC08(["CU-08: Registrar egreso sanitario con DIIO"])
            UC09(["CU-09: Validar arete DIIO activo"])
            UC10(["CU-10: Consultar Ficha Animal y Resguardo Leche"])
            UC11(["CU-11: Traspasar insumos entre bodegas"])
            UC12(["CU-12: Consultar historial / Kardex propio"])
        end

        subgraph ModBodega["Bodega y Control de Alertas"]
            direction LR
            UC13(["CU-13: Registrar ingreso con guía de despacho"])
            UC14(["CU-14: Monitorear alertas Stock Bajo y FEFO"])
        end

        subgraph ModAdmin["Administración, Auditoría y Cloud"]
            direction LR
            UC15(["CU-15: Gestionar catálogo de productos CRUD"])
            UC16(["CU-16: Realizar ajuste físico de inventario"])
            UC17(["CU-17: Gestionar bodegas del predio"])
            UC18(["CU-18: Gestionar usuarios y aprobar solicitudes"])
            UC19(["CU-19: Consultar bitácora global y reportes"])
            UC20(["CU-20: Procesar Outbox MongoDB y réplica Supabase"])
        end

        subgraph ModSync["Resiliencia y Sincronización Offline-First"]
            direction LR
            UC21(["CU-21: Encolar transacción local UUID v4"])
            UC22(["CU-22: Sincronizar lote batch al reconectar"])
            UC23(["CU-23: Reintentar o descartar errores de cola"])
        end
    end

    subgraph ActoresSecundarios["Actores de Sistema"]
        direction TB
        SYS(("Motor Sync / Red"))
        CLOUD(("Servicios Cloud: Supabase y MongoDB"))
    end

    %% Asociaciones por rol (sin redundancia gracias a herencia RBAC)
    OP --> UC01
    OP --> UC02
    OP --> UC03
    OP --> UC05
    OP --> UC06
    OP --> UC07
    OP --> UC11
    OP --> UC12
    OP --> UC14
    OP --> UC23

    OPS --> UC08
    OPS --> UC10

    BOD --> UC13

    ADM --> UC15
    ADM --> UC16
    ADM --> UC17
    ADM --> UC18
    ADM --> UC19
    ADM --> UC20

    %% Asociaciones con actores secundarios
    UC22 --> SYS
    UC20 --> CLOUD

    %% Relaciones UML include / extend
    UC04 -.->|"«extend»"| UC01
    UC07 -.->|"«include»"| UC21
    UC08 -.->|"«include»"| UC09
    UC08 -.->|"«include»"| UC21
    UC13 -.->|"«include»"| UC21
    UC16 -.->|"«include»"| UC21
    UC22 -.->|"«include»"| UC03
```

### Matriz de Permisos RBAC (Verificada en Servidor)

| Permiso / Capacidad | Operario (`OPERARIO`) | Operario Sanitario (`OPERARIO_SANITARIO`) | Asistente Bodega (`ASISTENTE_BODEGA`) | Administrador (`ADMINISTRADOR`) |
| :--- | :---: | :---: | :---: | :---: |
| `EGRESO_GENERAL` (Retiros estándar) | Sí | Sí | Sí | Sí |
| `EGRESO_DIIO` (Fármacos con trazabilidad SAG) | No | **Sí** | No | **Sí** |
| `INGRESO_DOCUMENTO` (Ingresos con guía) | No | No | **Sí** | **Sí** |
| `AJUSTE_STOCK` (Conteo / ajuste físico) | No | No | No | **Sí** |
| `GESTION_PRODUCTOS` (CRUD catálogo y stock mínimo) | No | No | No | **Sí** |
| `GESTION_USUARIOS` (Alta, roles, PIN, aprobaciones) | No | No | No | **Sí** |
| `CONSULTAR_MOVIMIENTOS_PROPIOS` (Kardex propio) | Sí | Sí | Sí | Sí |
| `CONSULTAR_BITACORA_GLOBAL` (Auditoría, reportes, Outbox/Supabase) | No | No | No | **Sí** |

---

## 4. Interacción del Sistema

Esta sección muestra cómo interactúan los componentes móviles, la capa de red, la API FastAPI y la persistencia políglota en la nube, así como el ciclo de vida de los datos.

### 4.1 Diagrama de Interacción de Componentes y Arquitectura Multicapa

PNG alta resolución (`11504 × 10532 px`): [`08_interaccion_sistema_arquitectura.png`](./diagramas_png/08_interaccion_sistema_arquitectura.png)

```mermaid
flowchart TB
    subgraph Mobile["Dispositivo Móvil Android — Flutter App (Offline-First)"]
        direction TB

        subgraph UILayer["Capa de Presentación (UI Flutter)"]
            direction LR
            UIAuth["LoginScreen y PerfilScreen"]
            UINav["MainNavigationScreen (4 Tabs: Inicio, Inventario, Kardex, Control)"]
            UIOps["QuickMovementSheet, RegistrarRetiro, IdentificarAnimal y Traspasos"]
            UISan["FichaAnimalScreen y QuickSkuScannerSheet"]
            UIAdmin["AdminInventarioCrudScreen y AdminReportesScreen"]
        end

        subgraph StateSvc["Capa de Estado, Conectividad y Servicios Dart"]
            direction LR
            Bus["AgroDataBus (ValueNotifiers Reactivos)"]
            Conn["Connectivity Listener (connectivity_plus)"]
            AuthSvc["AuthService (JWT Bearer + Hash PIN Local)"]
            SyncSvc["SyncService (Batch Sync + Merge Deltas FEFO)"]
        end

        subgraph LocalDB["SQLite Local v8"]
            SQLite[("agrostock_offline.db — Tablas: usuarios, insumos, bodegas, animales, sync_queue, auditoria_local")]
        end

        UIAuth --> AuthSvc
        UINav --> UIOps
        UINav --> UISan
        UINav --> UIAdmin
        UIOps --> SQLite
        UISan --> SQLite
        UIAdmin --> SQLite
        UIAdmin --> SyncSvc
        UINav --> SyncSvc
        SQLite --> Bus
        Bus --> UINav
        Conn --> SyncSvc
        SyncSvc --> AuthSvc
        SyncSvc --> SQLite
        AuthSvc --> SQLite
    end

    subgraph CloudAPI["Backend Cloud — FastAPI en Railway (HTTPS / JSON)"]
        direction TB
        CORS["CORS Middleware + Control de Excepciones"]

        subgraph Routers["Capa de Routers REST (/api/v1)"]
            direction LR
            RAuth["Router /auth (Login, Refresh, Logout, Verify-PIN)"]
            RIns["Router /insumos, /bodegas, /categorias, /animales"]
            RMov["Router /movimientos y /sync/*"]
            RAdm["Router /admin/* (Usuarios, Auditoría, Reportes)"]
        end

        subgraph DomainSvc["Seguridad, Lógica Transaccional e Integradores"]
            direction LR
            Sec["Security y RBAC (Argon2id + JWT HS256)"]
            MovSvc["MovimientoService (ACID + Idempotente + DIIO)"]
            SBMirror["SupabaseMirror (PostgREST Fire-and-Forget)"]
            MOutbox["MongoOutbox (Procesador Outbox)"]
        end

        CORS --> RAuth
        CORS --> RIns
        CORS --> RMov
        CORS --> RAdm
        RAuth --> Sec
        RIns --> Sec
        RMov --> Sec
        RAdm --> Sec
        RMov --> MovSvc
        RMov --> MOutbox
        MovSvc --> SBMirror
        RAuth --> SBMirror
        RIns --> SBMirror
        RAdm --> SBMirror
    end

    subgraph DataCloud["Capa de Datos Políglota en la Nube"]
        direction LR
        PG[("PostgreSQL Railway — Fuente de Verdad Relacional")]
        SB[("Supabase — Réplica Espejo vía PostgREST")]
        Mongo[("MongoDB Atlas — Colección sync_events")]
    end

    AuthSvc <-->|"HTTPS JSON (Login / Refresh / Logout)"| CORS
    SyncSvc <-->|"HTTPS JSON + Bearer JWT (Batch / Catálogo / Admin)"| CORS

    RAuth <-->|"SQLAlchemy Async"| PG
    RIns <-->|"SQLAlchemy Async"| PG
    MovSvc <-->|"Transacción ACID + Lock Condicional"| PG
    RAdm <-->|"SQLAlchemy Async"| PG
    MOutbox <-->|"Lee sync_outbox y actualiza estado"| PG

    SBMirror -->|"HTTPS Upsert Idempotente (on_conflict)"| SB
    MOutbox -->|"PyMongo Upsert ($setOnInsert)"| Mongo
```

---

### 4.2 Ciclo de Vida Interactivo de una Transacción Offline-First

PNG alta resolución (`5544 × 5372 px`): [`09_interaccion_ciclo_vida_transaccion.png`](./diagramas_png/09_interaccion_ciclo_vida_transaccion.png)

Este diagrama de estados ilustra la transición exacta de una operación registrada en terreno desde su creación en SQLite hasta su consolidación en PostgreSQL, Supabase y MongoDB Atlas.

```mermaid
stateDiagram-v2
    [*] --> CreadaEnTerreno : Operario confirma EGRESO, INGRESO o AJUSTE
    CreadaEnTerreno --> PendienteSQLite : Actualiza stock local + UUID v4 en sync_queue

    state "App Móvil (SQLite Local)" as Movil {
        state "PENDIENTE" as PendienteSQLite
        state "Enviando Lote" as EnviandoLote
        state "ERROR Reintentable" as ErrorReintentable
        state "ERROR Permanente" as ErrorPermanente
        state "SINCRONIZADO" as SincronizadaLocal
        state "Descartada" as Descartada

        PendienteSQLite --> EnviandoLote : Reconexión o Sync manual
        EnviandoLote --> ErrorReintentable : Error red / 5xx
        ErrorReintentable --> PendienteSQLite : Reintento auto (hasta 5)
        EnviandoLote --> ErrorPermanente : Rechazo 4xx (5 int.)
        ErrorPermanente --> PendienteSQLite : Reintentar desde Control
        ErrorPermanente --> Descartada : Descartar desde Control
        EnviandoLote --> SincronizadaLocal : OK (PROCESADO / YA_PROCESADO)
    }

    state "Backend y Persistencia Cloud" as Cloud {
        state "PROCESADO en PostgreSQL" as ProcesadaPG
        state "Outbox PENDIENTE" as OutboxPendiente
        state "ENVIADO a MongoDB Atlas" as EnviadoMongoDB
        state "Replicado en Supabase" as ReplicadaSupabase

        ProcesadaPG --> OutboxPendiente : Inserta evento JSON en sync_outbox
        ProcesadaPG --> ReplicadaSupabase : Upsert PostgREST asíncrono
        OutboxPendiente --> EnviadoMongoDB : process_outbox_pending() hacia sync_events
    }

    SincronizadaLocal --> ProcesadaPG : Commit ACID (Movimiento + Auditoría)
    Descartada --> [*]
    ReplicadaSupabase --> [*]
    EnviadoMongoDB --> [*]
```

---

### 4.3 Contratos e Interfaces Principales de Interacción

| Interfaz / Canal | Protocolo y Seguridad | Origen → Destino | Propósito y Mecanismo de Resiliencia |
| :--- | :--- | :--- | :--- |
| **Autenticación y Sesión** | HTTPS REST (`POST /api/v1/auth/login`, `/refresh`, `/logout`, `/verify-pin`), Argon2id + JWT HS256 | `AuthService` → `FastAPI` → `PostgreSQL` | Bloqueo temporal de 5 min tras 5 fallos (`HTTP 429`), rotación de Refresh Token y fallback automático a caché local SQLite con PIN hasheado. |
| **Sincronización Batch Offline** | HTTPS REST (`POST /api/v1/sync/batch`), Bearer JWT con auto-refresh ante `401` | `SyncService` → `MovimientoService` → `PostgreSQL` | Procesamiento transaccional individual por ítem con idempotencia por `id_transaccion_local` (UUID v4), `UPDATE` condicional anti-stock negativo y aislamiento de *poison pills* (`intentos >= 5`). |
| **Catálogo y Trazabilidad** | HTTPS REST (`GET/POST/PATCH /api/v1/insumos`, `GET /bodegas`, `/categorias`, `/animales/{diio}`) | `SyncService` ↔ `FastAPI` | Sincronización ascendente de productos creados offline (`synced = 0`) con remapeo de IDs y descarga de catálogo preservando metadatos FEFO y deltas locales pendientes. |
| **Estado Reactivo Intra-App** | Patrón Observer en memoria (`ValueNotifier`) | `DatabaseHelper` → `AgroDataBus` → `Screens` | Propaga en tiempo real conteo de envíos pendientes, alertas de bajo stock/vencimiento, filtro de bodega activa y refresco de KPIs sin recargas manuales. |
| **Réplica Espejo Cloud** | HTTPS PostgREST (`upsert` con `on_conflict` y resolución FK) | `FastAPI` → `SupabaseMirror` → `Supabase` | Ejecución asíncrona *fire-and-forget* que no bloquea la respuesta móvil ni compromete el stock ante caídas de Supabase; soporta sincronización completa manual (`POST /api/v1/admin/sync-supabase`). |
| **Outbox Documental** | Patrón Transactional Outbox (`PyMongo` `upsert` idempotente) | `PostgreSQL (sync_outbox)` → `MongoOutbox` → `MongoDB Atlas` | Desacopla la auditoría documental del commit relacional; los eventos quedan en `PENDIENTE` si MongoDB no está disponible y se drenan vía `POST /api/v1/sync/outbox/process`. |
