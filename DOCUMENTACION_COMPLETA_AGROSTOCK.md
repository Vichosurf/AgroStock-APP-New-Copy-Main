# AgroStock — Documentación Técnica Completa del Proyecto

> **Sistema de Control de Bodega e Inventarios Offline-First para Agrícola Moncopulli** (predio lechero, Puyehue, Chile).
> Este documento describe de punta a punta la **aplicación móvil (Flutter/Android)**, la **API (FastAPI)** y **todas las bases de datos** (SQLite local, PostgreSQL/SQLite servidor, MongoDB de auditoría y réplica Supabase). Está elaborado leyendo directamente el código fuente del repositorio.

| Dato | Valor |
| :-- | :-- |
| Repositorio | `AgroStock-APP` (GitHub: `TheNiuR/AgroStock-APP`) |
| App móvil | `agrostock_app` · versión `1.0.0+1` · Flutter/Dart SDK `>=3.0.0 <4.0.0` |
| API | **AgroStock API** · versión `2.0.0` · FastAPI |
| Paquete Android | `cl.moncopulli.agrostock` |
| URL API en producción | `https://function-bun-production-569d7430.up.railway.app` (Railway) |
| BD servidor | PostgreSQL (Railway) · SQLite en desarrollo/pruebas |
| BD móvil | SQLite `agrostock_offline.db` (esquema versión **9**) |
| Auditoría documental | MongoDB Atlas (colección `sync_events`) — opcional |
| Réplica | Supabase (PostgREST) — opcional |
| Python (runtime) | `3.11.9` |

---

## Tabla de contenidos

1. [Resumen ejecutivo](#1-resumen-ejecutivo)
2. [Estructura del repositorio](#2-estructura-del-repositorio)
3. [Arquitectura global](#3-arquitectura-global)
4. [Roles, permisos (RBAC) y usuarios demo](#4-roles-permisos-rbac-y-usuarios-demo)
5. [Base de datos](#5-base-de-datos)
6. [API REST (FastAPI)](#6-api-rest-fastapi)
7. [Aplicación móvil (Flutter / Android)](#7-aplicación-móvil-flutter--android)
8. [Flujos end-to-end](#8-flujos-end-to-end)
9. [Pruebas y calidad](#9-pruebas-y-calidad)
10. [Despliegue y operación](#10-despliegue-y-operación)
11. [Documentación y activos auxiliares](#11-documentación-y-activos-auxiliares)
12. [Observaciones, divergencias y riesgos detectados](#12-observaciones-divergencias-y-riesgos-detectados)
13. [Glosario](#13-glosario)

---

## 1. Resumen ejecutivo

AgroStock permite a los trabajadores de un predio lechero **registrar entradas, salidas, traspasos y ajustes de insumos** (fertilizantes, herbicidas, fungicidas, fármacos veterinarios, detergentes de sala de ordeña, sales minerales, etc.) **incluso sin conexión a Internet**. Cada movimiento se guarda de inmediato en SQLite en el teléfono, se encola con un **UUID v4** (idempotencia) y se envía por lotes a la API cuando hay red.

Capacidades principales:

- **Offline-First**: stock local actualizado al instante, cola de sincronización con reintentos y reconciliación de IDs.
- **Autenticación híbrida**: login contra la API (JWT + refresh token) con **fallback offline** contra SQLite.
- **RBAC** de 4 roles verificado **en el servidor** (el rol se resuelve desde BD, no solo desde el claim del JWT).
- **Trazabilidad sanitaria DIIO/SAG**: los productos de categorías que exigen trazabilidad (p. ej. *Sanitario Animal*, *Identificación y SAG*) solo se retiran asociados a un arete DIIO válido y activo.
- **FEFO** (First Expired, First Out): lote, fecha de vencimiento, alertas de vencimiento (<30 días) y vencidos.
- **Resguardo de leche**: cálculo 100 % offline de animales en período de resguardo tras un tratamiento.
- **Stock mínimo y semáforo** de 3 niveles (Óptimo / Bajo / Crítico) y alertas.
- **Auditoría**: tabla `registro_auditoria` en el servidor, `auditoria_local` en el móvil y eventos documentales en MongoDB (patrón *Transactional Outbox*).
- **Réplica a Supabase**: espejo automático de todas las tablas (opcional).
- **Administración**: CRUD de productos, bodegas y usuarios, aprobación de cuentas, ajuste directo de stock, reportes, forzado de réplica y reset de datos transaccionales.

---

## 2. Estructura del repositorio

```text
AgroStock-APP/
├── lib/                          # App Flutter (Dart)
│   ├── main.dart
│   ├── core/
│   │   ├── constants/            # api_constants.dart, app_colors.dart
│   │   ├── database/             # database_helper.dart (SQLite v9, 1529 líneas)
│   │   ├── state/                # agro_data_bus.dart (bus reactivo)
│   │   ├── theme/                # app_theme.dart
│   │   └── widgets/              # agro_header, agro_ui_components, movement_timeline_card, quick_sku_scanner_sheet
│   ├── models/                   # insumo_model, sync_transaction_model, user_model
│   ├── services/                 # auth_service, secure_token_store, sync_service
│   └── screens/
│       ├── admin/                # ingreso, inventario CRUD, reportes/administración
│       ├── alertas/              # alertas_stock_screen, control_alertas_screen
│       ├── animales/             # ficha_animal_screen
│       ├── auth/                 # login_screen + widgets (logo, keypad, pin dots)
│       ├── historial/            # historial_screen (Kardex)
│       ├── home/                 # home_screen, main_navigation_screen
│       ├── insumos/              # insumos_screen, insumo_detail_screen
│       ├── perfil/               # perfil_screen
│       ├── retiros/              # identificar_animal, quick_movement_sheet, registrar_retiro, retiro_success, transferencia_bodega_sheet
│       └── sync/                 # sync_queue_screen
├── android/                      # Proyecto nativo Android (Gradle Kotlin DSL)
├── assets/images/                # logo_agrostock.png
├── backend/                      # API FastAPI
│   ├── app.py, config.py, database.py, migrations.py, models.py, rate_limit.py, schemas.py, security.py, seed.py
│   ├── mongo_outbox.py, supabase_mirror.py
│   ├── routers/                  # auth.py, insumos.py, movimientos.py, admin.py
│   └── services/                 # movimiento_service.py
├── sql/schema_postgres.sql       # DDL de referencia PostgreSQL alineado con el ORM
├── tests/                        # pytest (API) + locustfile.py (carga)
├── test/                         # Pruebas Flutter (unitarias y widget)
├── postman/                      # Colección Postman de la API
├── docs/                         # Diagramas UML / 4+1 (MD + 14 PNG), prompt Android Studio
├── main.py                       # Punto de entrada uvicorn (reexporta backend.app:app)
├── database.py                   # Re-export limpio de backend.database (compatibilidad de imports)
├── requirements.txt, runtime.txt, pytest.ini
├── Procfile, Procfile.txt, nixpacks.toml, railway.json   # Despliegue Railway
├── pubspec.yaml, pubspec.lock, analysis_options.yaml     # Flutter
├── .env.example, .gitignore, .gitattributes
├── INFORME_DETALLADO_EJECUCION.md  # Informe de provisión/compilación/ejecución del APK
└── README.md                       # README técnico principal del proyecto AgroStock
```

Carpetas generadas/entorno (no versionadas o auxiliares): `.dart_tool/`, `.idea/`, `.venv/`, `.pytest_cache/`, `build/`, `__pycache__/`.

---

## 3. Arquitectura global

```mermaid
flowchart TB
    subgraph MOVIL["Teléfono Android — App Flutter"]
        UI["Pantallas (lib/screens)"]
        BUS["AgroDataBus (ValueNotifiers)"]
        AUTH["AuthService (PBKDF2-SHA256)"]
        TSTORE["SecureTokenStore (Keystore/Keychain)"]
        SYNC["SyncService"]
        DBH["DatabaseHelper"]
        SQLITE[("SQLite agrostock_offline.db v9")]
        UI --> BUS
        UI --> DBH
        UI --> AUTH
        UI --> SYNC
        DBH --> SQLITE
        SYNC --> DBH
        AUTH --> DBH
        AUTH --> TSTORE
    end

    subgraph API["Railway — FastAPI (backend/)"]
        ROUT["Routers: auth · insumos · movimientos · admin"]
        RL["rate_limit.py (ventana deslizante por IP)"]
        SEC["security.py (Argon2id · JWT · RBAC)"]
        SVC["movimiento_service (transacción atómica)"]
        ORM["SQLAlchemy Async ORM + migrations.py"]
        PG[("PostgreSQL / SQLite dev")]
        OUTBOX["mongo_outbox.py (+ worker lifespan)"]
        MIRROR["supabase_mirror.py"]
        ROUT --> RL
        ROUT --> SEC
        ROUT --> SVC
        SVC --> ORM
        ORM --> PG
        SVC --> OUTBOX
        SVC --> MIRROR
    end

    MONGO[("MongoDB Atlas\nsync_events")]
    SUPA[("Supabase\nPostgREST")]

    SYNC -- "HTTPS JSON + Bearer JWT" --> ROUT
    AUTH -- "HTTPS /auth" --> ROUT
    OUTBOX -- "upsert idempotente" --> MONGO
    MIRROR -- "upsert REST" --> SUPA
```

### 3.1 Patrones aplicados

| Patrón | Dónde | Descripción |
| :-- | :-- | :-- |
| **Offline-First** | `DatabaseHelper`, `SyncService` | El stock local se modifica antes de la red; la cola `sync_queue` se vacía al reconectar. |
| **Idempotencia** | `id_transaccion_local` / `client_transaction_id` (UUID v4) | `UNIQUE` en `movimiento`; reenvíos devuelven `YA_PROCESADO` sin tocar stock. |
| **Transactional Outbox + Worker** | `sync_outbox` + `mongo_outbox.py` + `app.py` | El evento documental se guarda en la **misma transacción** que el movimiento; un worker periódico en `lifespan` (cada `OUTBOX_POLL_INTERVAL_SECONDS`) y el endpoint manual lo publican a MongoDB. |
| **Réplica fire-and-forget + backoff** | `supabase_mirror.py` | Tras cada commit relevante se lanza una tarea en segundo plano con hasta 3 reintentos y backoff exponencial (`0.5s * 2^attempt`), redactando `pin_hash`. |
| **Actualización atómica de stock** | `movimiento_service.py` | `UPDATE producto SET stock = stock - :q WHERE id=:id AND stock >= :q` (evita carreras y stock negativo). |
| **Rotación de refresh tokens** | `routers/auth.py` | Cada refresh revoca el anterior y emite uno nuevo (marcado `SC-05`). |
| **Almacén seguro de tokens y PBKDF2** | `SecureTokenStore`, `AuthService` | JWT/refresh tokens fuera de SQLite (Keystore/Keychain) y verificación offline con PBKDF2-HMAC-SHA256 (`10 000` iteraciones + salt aleatorio). |
| **Rate limiting por IP** | `backend/rate_limit.py` | Ventana deslizante en memoria sobre `login`, `register-request` y `refresh`. |
| **Migraciones ligeras idempotentes** | `backend/migrations.py` | Tabla `schema_migrations` y columnas incrementales para PostgreSQL y SQLite en el arranque. |
| **Bus de estado reactivo** | `AgroDataBus` | `ValueNotifier` globales sin paquetes externos de estado. |
| **Mensajes de error controlados** | `app.py` | Handler global de excepciones: no filtra stack trace (marcado `SC-07`). |

### 3.2 Códigos de requisito/seguridad referenciados en el código

`SC-05` (rotación de refresh token), `SC-07` (errores sin stack trace), `DOC-01..DOC-06` y `DB-01/DB-02` (MongoDB sin secretos, idempotencia y recuperación), `PERF-01 / RNF-02` (prueba de carga), `UT-01..UT-06`, `IT-01..IT-03`, `SEC-01`, `P0-01..P0-03` y `P2-01..P2-05` (regresiones/auditorías), y secciones **8.3 (matriz RBAC)**, **Anexo C (esquema relacional)** y **Anexo D (documento de evento)** del *Informe Técnico de Arquitectura y Desarrollo*.

---

## 4. Roles, permisos (RBAC) y usuarios demo

### 4.1 Roles

| Rol (`nombre_rol`) | Descripción (seed) |
| :-- | :-- |
| `ADMINISTRADOR` | Gestión completa de catálogo, usuarios, reportes y auditoría |
| `ASISTENTE_BODEGA` | Ingresos con guía y egresos generales de bodega |
| `OPERARIO` | Operario de terreno: egresos generales y consulta propia |
| `OPERARIO_SANITARIO` | Operario sanitario: egresos generales y con DIIO |

### 4.2 Matriz de permisos (`backend/security.py → ROLE_PERMISSIONS`)

| Permiso | ADMINISTRADOR | ASISTENTE_BODEGA | OPERARIO | OPERARIO_SANITARIO |
| :-- | :-: | :-: | :-: | :-: |
| `egreso_general` | ✅ | ✅ | ✅ | ✅ |
| `egreso_diio` | ✅ | ❌ | ❌ | ✅ |
| `ingreso_documento` | ✅ | ✅ | ❌ | ❌ |
| `ajuste_stock` | ✅ | ❌ | ❌ | ❌ |
| `traspaso_bodega` | ✅ | ✅ | ❌ | ❌ |
| `reset_sistema` | ✅ | ❌ | ❌ | ❌ |
| `gestion_productos` | ✅ | ❌ | ❌ | ❌ |
| `gestion_usuarios` | ✅ | ❌ | ❌ | ❌ |
| `configurar_stock_minimo` | ✅ | ❌ | ❌ | ❌ |
| `consultar_bitacora_global` | ✅ | ❌ | ❌ | ❌ |
| `consultar_movimientos_propios` | ✅ | ✅ | ✅ | ✅ |

### 4.3 Usuarios de demostración (sembrados por `seed.py` cuando `SEED_DEMO_USERS=true`, PIN `123456`)

> En `ENV=development` o `ENV=test`, `SEED_DEMO_USERS` es `true` por defecto; en `ENV=production` es `false` salvo override explícito.

| Identificador (servidor) | RUT mostrado (móvil) | Nombre (servidor) | Rol |
| :-- | :-- | :-- | :-- |
| `14821903K` | `14.821.903-K` | Operario Agrícola Moncopulli | `OPERARIO` |
| `151112223` | `15.111.222-3` | Administrador AgroStock | `ADMINISTRADOR` |
| `162223334` | `16.222.333-4` | Asistente de Bodega | `ASISTENTE_BODEGA` |
| `173334445` | `17.333.444-5` | Operario Sanitario | `OPERARIO_SANITARIO` |

El servidor guarda el identificador **normalizado** (`normalize_rut`: sin puntos ni guiones, mayúsculas). El PIN siempre es de **6 dígitos numéricos**.

---

## 5. Base de datos

AgroStock usa **cuatro almacenes** con roles distintos:

| Almacén | Tecnología | Rol |
| :-- | :-- | :-- |
| BD local móvil | SQLite (`sqflite`) | Operación offline, cola de sincronización, caché de catálogo |
| BD central | PostgreSQL (Railway) vía SQLAlchemy async + `asyncpg`; SQLite (`aiosqlite`) en dev/test | Fuente de verdad transaccional |
| Auditoría documental | MongoDB Atlas (`pymongo`) | Eventos de movimientos (Transactional Outbox) |
| Réplica | Supabase (REST/PostgREST vía `httpx`) | Espejo de todas las tablas |

### 5.1 Base de datos central (servidor)

#### 5.1.1 Conexión y migraciones (`backend/database.py`, `backend/config.py`, `backend/migrations.py`, `database.py`)

- Motor asíncrono `create_async_engine(DATABASE_URL, echo=False, future=True, pool_pre_ping=True)`.
- Para SQLite se pasa `connect_args={"check_same_thread": False}`.
- Sesiones: `async_sessionmaker(..., class_=AsyncSession, expire_on_commit=False)`; dependencia FastAPI `get_db()`.
- `database.py` en la raíz es un re-export limpio de `backend.database` (`Base`, `get_engine`, `get_session_maker`, `get_db`) que mantiene compatibilidad con imports históricos sin crear engines propios ni requerir `.env`.
- `config.py` normaliza `postgres://` → `postgresql+asyncpg://` y `postgresql://` → `postgresql+asyncpg://` (formato entregado por Railway/Heroku).
- Valor por defecto: `sqlite+aiosqlite:///./agrostock_dev.db`.
- Al arrancar (`init_db_and_seed()`): se ejecutan `Base.metadata.create_all`, **`run_schema_migrations(engine)`** (`backend/migrations.py`, idempotente para PostgreSQL y SQLite, registra versiones en la tabla `schema_migrations`: `2026_01_usuario_estado_aprobacion` y `2026_02_movimiento_id_bodega_destino`) y luego `seed_initial_data`.

#### 5.1.2 Diagrama entidad-relación

```mermaid
erDiagram
    ROL ||--o{ USUARIO : "tiene"
    BODEGA ||--o{ PRODUCTO : "almacena"
    CATEGORIA ||--o{ PRODUCTO : "clasifica"
    USUARIO ||--o{ MOVIMIENTO : "registra"
    PRODUCTO ||--o{ MOVIMIENTO : "afecta"
    ANIMAL ||--o{ MOVIMIENTO : "recibe (DIIO)"
    PROVEEDOR ||--o{ MOVIMIENTO : "suministra"
    USUARIO ||--o{ REGISTRO_AUDITORIA : "genera"
    MOVIMIENTO ||--o{ SYNC_OUTBOX : "publica"
    USUARIO ||--o{ REFRESH_TOKEN : "posee"

    ROL { int id_rol PK
          string nombre_rol UK
          text descripcion }
    USUARIO { string id_usuario PK
              int id_rol FK
              string identificador UK
              string nombre_completo
              text pin_hash
              bool activo
              string estado_aprobacion
              int failed_attempts
              datetime locked_until
              datetime creado_en }
    BODEGA { int id_bodega PK
             string nombre_ubicacion
             string sector_predio
             bool activo }
    CATEGORIA { int id_categoria PK
                string nombre_categoria UK
                bool exige_trazabilidad }
    PRODUCTO { int id_producto PK
               int id_bodega FK
               int id_categoria FK
               string codigo_sku UK
               string descripcion
               text detalle_tecnico
               numeric stock_actual
               numeric stock_minimo
               string unidad_medida
               bool activo }
    ANIMAL { string id_animal PK
             string diio UK
             string estado }
    PROVEEDOR { int id_proveedor PK
                string identificador UK
                string razon_social
                bool activo }
    MOVIMIENTO { string id_movimiento PK
                 string id_transaccion_local UK
                 string id_usuario FK
                 int id_producto FK
                 string id_animal FK
                 int id_proveedor FK
                 int id_bodega_destino FK
                 string tipo_operacion
                 numeric cantidad
                 bool requiere_diio
                 string documento_referencia
                 text observacion
                 datetime fecha_hora_cliente
                 datetime recibido_en
                 string estado_sincronizacion }
    REGISTRO_AUDITORIA { string id_auditoria PK
                         string id_usuario FK
                         string accion
                         string entidad
                         string id_entidad
                         datetime creado_en
                         json detalle }
    SYNC_OUTBOX { string id_evento PK
                  string id_movimiento FK
                  string id_transaccion_local
                  json documento_json
                  string estado
                  int intentos
                  string last_error_code
                  datetime creado_en
                  datetime procesado_en }
    REFRESH_TOKEN { string id_token PK
                    string id_usuario FK
                    string token_hash UK
                    datetime expires_at
                    bool revoked
                    datetime creado_en }
```

#### 5.1.3 Tablas en detalle (ORM `backend/models.py`)

> Los IDs de tipo UUID se guardan como `String(36)` generados con `uuid.uuid4()`. Las fechas son `DateTime(timezone=True)` con `utcnow()` por defecto.

**`rol`**

| Columna | Tipo | Restricciones |
| :-- | :-- | :-- |
| `id_rol` | Integer | PK, autoincrement |
| `nombre_rol` | String(40) | UNIQUE, NOT NULL |
| `descripcion` | Text | NULL |

**`usuario`**

| Columna | Tipo | Restricciones / Default |
| :-- | :-- | :-- |
| `id_usuario` | String(36) | PK, default UUID |
| `id_rol` | Integer | FK → `rol.id_rol`, NOT NULL |
| `identificador` | String(30) | UNIQUE, NOT NULL (RUT normalizado) |
| `nombre_completo` | String(120) | NOT NULL |
| `pin_hash` | Text | NOT NULL (Argon2id) |
| `activo` | Boolean | NOT NULL, default `True` |
| `estado_aprobacion` | String(20) | NOT NULL, default `'APROBADO'`; CHECK `IN ('PENDIENTE', 'APROBADO', 'RECHAZADO')` |
| `failed_attempts` | Integer | NOT NULL, default `0` |
| `locked_until` | DateTime(tz) | NULL |
| `creado_en` | DateTime(tz) | NOT NULL, default `utcnow` |

**`bodega`**: `id_bodega` (Integer PK), `nombre_ubicacion` String(100) NOT NULL, `sector_predio` String(100) NULL, `activo` Boolean default `True`.

**`categoria`**: `id_categoria` (Integer PK), `nombre_categoria` String(80) UNIQUE, `exige_trazabilidad` Boolean default `False` (si es `True` el egreso exige DIIO).

**`producto`**

| Columna | Tipo | Restricciones / Default |
| :-- | :-- | :-- |
| `id_producto` | Integer | PK, autoincrement |
| `id_bodega` | Integer | FK → `bodega`, NOT NULL |
| `id_categoria` | Integer | FK → `categoria`, NOT NULL |
| `codigo_sku` | String(60) | UNIQUE, NOT NULL |
| `descripcion` | String(180) | NOT NULL |
| `detalle_tecnico` | Text | NULL |
| `stock_actual` | Numeric(14, 3, asdecimal=False) | NOT NULL, default `0.0` |
| `stock_minimo` | Numeric(14, 3, asdecimal=False) | NOT NULL, default `0.0` |
| `unidad_medida` | String(20) | NOT NULL |
| `activo` | Boolean | NOT NULL, default `True` |

CHECK: `ck_producto_stock_actual_nonneg` (`stock_actual >= 0`), `ck_producto_stock_minimo_nonneg` (`stock_minimo >= 0`).

**`animal`**: `id_animal` String(36) PK, `diio` String(40) UNIQUE (formato canónico `CL-XXXXXXXXX`), `estado` String(20) default `ACTIVO`; CHECK `ck_animal_estado IN ('ACTIVO','INACTIVO')`.

**`proveedor`**: `id_proveedor` Integer PK, `identificador` String(30) UNIQUE, `razon_social` String(160), `activo` Boolean.

**`movimiento`**

| Columna | Tipo | Restricciones / Default |
| :-- | :-- | :-- |
| `id_movimiento` | String(36) | PK, UUID |
| `id_transaccion_local` | String(36) | UNIQUE, NOT NULL (clave de idempotencia) |
| `id_usuario` | String(36) | FK → `usuario` |
| `id_producto` | Integer | FK → `producto` |
| `id_animal` | String(36) | FK → `animal`, NULL |
| `id_proveedor` | Integer | FK → `proveedor`, NULL |
| `id_bodega_destino` | Integer | FK → `bodega.id_bodega`, NULL (usado en `TRASPASO`) |
| `tipo_operacion` | String(12) | NOT NULL (`INGRESO`/`EGRESO`/`AJUSTE`/`TRASPASO`) |
| `cantidad` | Numeric(14, 3, asdecimal=False) | NOT NULL (`> 0`, o `>= 0` si `tipo_operacion = 'AJUSTE'`) |
| `requiere_diio` | Boolean | NOT NULL, default `False` |
| `documento_referencia` | String(100) | NULL (guía/factura) |
| `observacion` | Text | NULL |
| `fecha_hora_cliente` | DateTime(tz) | NULL (hora del teléfono) |
| `recibido_en` | DateTime(tz) | NOT NULL, default `utcnow` |
| `estado_sincronizacion` | String(16) | NOT NULL, default `PROCESADO` |

CHECK: `ck_movimiento_tipo` (`INGRESO`, `EGRESO`, `AJUSTE`, `TRASPASO`), `ck_movimiento_cantidad_pos` (`(cantidad > 0) OR (tipo_operacion = 'AJUSTE' AND cantidad >= 0)`), `ck_movimiento_estado_sync IN ('RECIBIDO','PROCESADO','RECHAZADO')`, `ck_movimiento_diio` (`NOT requiere_diio OR id_animal IS NOT NULL`).
Índices: `idx_movimiento_fecha(recibido_en)`, `idx_movimiento_producto_fecha(id_producto, recibido_en)`, `idx_movimiento_usuario_fecha(id_usuario, recibido_en)`.

**`registro_auditoria`**: `id_auditoria` PK UUID, `id_usuario` FK, `accion` String(60), `entidad` String(60), `id_entidad` String(80) NULL, `creado_en` DateTime(tz), `detalle` JSON default `{}`.

Acciones de auditoría emitidas por el código: `LOGIN_EXITOSO`, `LOGIN_FALLIDO`, `SOLICITUD_REGISTRO`, `APROBAR_USUARIO`, `RECHAZAR_USUARIO`, `CREAR_PRODUCTO`, `ACTUALIZAR_PRODUCTO`, `CREAR_USUARIO`, `ACTUALIZAR_USUARIO`, `MOVIMIENTO_INGRESO`, `MOVIMIENTO_EGRESO`, `MOVIMIENTO_AJUSTE`, `MOVIMIENTO_TRASPASO`.

**`sync_outbox`**: `id_evento` PK UUID, `id_movimiento` FK NULL, `id_transaccion_local` String(36), `documento_json` JSON NOT NULL, `estado` default `PENDIENTE` (CHECK `PENDIENTE|PROCESANDO|ENVIADO|ERROR`), `intentos` Integer default `0` (CHECK `>= 0`), `last_error_code` String(60) NULL, `creado_en`, `procesado_en` NULL. Índice `idx_outbox_estado_fecha(estado, creado_en)`.

**`refresh_token`**: `id_token` PK UUID, `id_usuario` FK, `token_hash` String(128) UNIQUE (SHA-256 del token en claro; el token en claro **nunca** se almacena), `expires_at` DateTime(tz), `revoked` Boolean default `False`, `creado_en`.

**`schema_migrations`**: `version` String(60) PK, `applied_at` DateTime/Timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP (gestionada por `backend/migrations.py`).

#### 5.1.4 DDL de referencia PostgreSQL (`sql/schema_postgres.sql`)

Script basado en el *Anexo C* del informe técnico y **alineado con el ORM** (`backend/models.py`). Usa `CREATE TABLE IF NOT EXISTS` y tipos nativos de PostgreSQL: `BIGINT GENERATED BY DEFAULT AS IDENTITY`, `UUID`, `TIMESTAMPTZ DEFAULT now()`, `NUMERIC(14,3)` para stock/cantidades, `JSONB` para `detalle` y `documento_json`, `usuario.estado_aprobacion`, `movimiento.id_bodega_destino`, `tipo_operacion` con `TRASPASO`, `cantidad` con `AJUSTE >= 0` y `estado_sincronizacion DEFAULT 'PROCESADO'`. Crea las 11 tablas principales (`rol`, `usuario`, `bodega`, `categoria`, `producto`, `animal`, `proveedor`, `movimiento`, `registro_auditoria`, `sync_outbox`, `refresh_token`), `schema_migrations` y 4 índices (`idx_movimiento_fecha` en `recibido_en DESC`, `idx_movimiento_producto_fecha`, `idx_movimiento_usuario_fecha`, `idx_outbox_estado_fecha`).

#### 5.1.5 Datos semilla (`backend/seed.py`)

`init_db_and_seed()` crea tablas, ejecuta `seed_initial_data` (idempotente: inserta solo si no existe) y, si Supabase está habilitado, lanza `sync_all_to_supabase()` en segundo plano.

**Bodegas (7)**

| # | Nombre | Sector |
| :-: | :-- | :-- |
| 1 | Bodega Central Moncopulli | Sector Principal Puyehue |
| 2 | Bodega de Fertilizantes | Sector Norte · Galpón Praderas |
| 3 | Bodega de Fitosanitarios | Sector Químicos Certificados SAG |
| 4 | Bodega de Higiene y Sala | Sala de Ordeña y Estanque Frío |
| 5 | Bodega Sanitaria y Medicamentos | Clínica Veterinaria y Manga |
| 6 | Bodega de Nutrición Animal | Patio de Alimentación y Silos |
| 7 | Bodega de Repuestos y SAG | Taller de Herramientas y Trazabilidad |

**Categorías (7)** — *exige_trazabilidad*: Fertilizante (no), Herbicida (no), Fungicida (no), **Sanitario Animal (sí)**, Higiene y Sala (no), Nutrición Animal (no), **Identificación y SAG (sí)**.

**Productos (13)** — IDs 1–9 alineados con Railway/Supabase; 10–13 catálogo de lechería

| SKU | Descripción | Categoría | Stock | Mín. | Unidad | Bodega |
| :-- | :-- | :-- | --: | --: | :-- | :-- |
| INS-001 | Urea Granulada | Fertilizante | 120 | 20 | kg | Central |
| INS-002 | Glifosato | Herbicida | 45 | 10 | L | Central |
| INS-003 | Fosfato Diamónico | Fertilizante | 200 | 30 | kg | Central |
| INS-004 | Atrazina | Herbicida | 28 | 10 | L | Central |
| INS-005 | Sulfato de Amonio | Fertilizante | 150 | 25 | kg | Central |
| INS-006 | 2,4-D | Herbicida | 60 | 15 | L | Central |
| INS-007 | Cloruro de Potasio | Fertilizante | 300 | 40 | kg | Central |
| INS-008 | Mancozeb | Fungicida | 75 | 15 | kg | Central |
| INS-009 | Cefalexina Lactancia (Mastitis) | Sanitario Animal (DIIO) | 40 | 10 | dosis | Sanitaria y Medicamentos |
| HIG-0010 | Detergente Alcalino Clorado CIP | Higiene y Sala | 80 | 30 | L | Higiene y Sala |
| HIG-0011 | Detergente Ácido Desincrustante CIP | Higiene y Sala | 25 | 30 | L | Higiene y Sala |
| SAL-0012 | Sales Minerales Magnesianas 25 kg | Nutrición Animal | 500 | 100 | kg | Nutrición Animal |
| FAR-0013 | Ivermectina 1 % · 500 ml | Sanitario Animal (DIIO) | 24 | 10 | frascos | Sanitaria y Medicamentos |

**Animales (4)**: `CL-123456789` ACTIVO, `CL-987654321` ACTIVO, `CL-152034871` ACTIVO, `CL-000000000` INACTIVO.
**Proveedor (1)**: `761234567` — *Insumos Agrícolas del Sur Ltda.*

> Nota: `INS-009` está alineado en *Bodega Sanitaria y Medicamentos* tanto en `backend/seed.py` como en el seed local del móvil.

### 5.2 Base de datos local del móvil (SQLite — `database_helper.dart`)

- Archivo: **`agrostock_offline.db`** (en `getDatabasesPath()`), versión de esquema **9**, patrón *singleton* `DatabaseHelper.instance`.
- Al abrir la BD se llama `refreshReactiveCounters()` para actualizar el bus reactivo.

#### 5.2.1 Tablas

**`usuarios`**

| Columna | Tipo | Notas |
| :-- | :-- | :-- |
| `rut` | TEXT PK | Formato con puntos y guion (p. ej. `14.821.903-K`); deduplicado por RUT normalizado |
| `nombre` | TEXT NOT NULL | |
| `rol` | TEXT NOT NULL | |
| `pin_hash` | TEXT | Hash criptográfico PBKDF2-HMAC-SHA256 (`pbkdf2_sha256$10000$<saltHex>$<hashHex>`) |
| `token` | TEXT | Siempre `NULL` (los JWT se almacenan en `SecureTokenStore`) |
| `refresh_token` | TEXT | Siempre `NULL` (los refresh tokens se almacenan en `SecureTokenStore`) |
| `isGuest` | INTEGER NOT NULL DEFAULT 0 | |
| `activo` | INTEGER NOT NULL DEFAULT 1 | |
| `estado_aprobacion` | TEXT NOT NULL DEFAULT `'APROBADO'` | `APROBADO` / `PENDIENTE` / `RECHAZADO` |

**`insumos`**

| Columna | Tipo | Notas |
| :-- | :-- | :-- |
| `id` | TEXT PK | ID del servidor (o local si `synced=0`) |
| `codigo` | TEXT NOT NULL | SKU |
| `nombre`, `categoria` | TEXT NOT NULL | |
| `descripcion` | TEXT | |
| `stock_actual` | REAL NOT NULL, `CHECK(stock_actual >= 0)` | |
| `stock_minimo` | REAL NOT NULL DEFAULT 30.0 | |
| `unidad_medida` | TEXT NOT NULL | |
| `requires_diio` | INTEGER NOT NULL DEFAULT 0 | |
| `bodega` | TEXT NOT NULL DEFAULT `'Bodega Central Moncopulli'` | Nombre (no FK) |
| `activo` | INTEGER NOT NULL DEFAULT 1 | Baja lógica |
| `presentacion` | TEXT | Ej. *Saco 25 kg* |
| `lote` | TEXT | FEFO |
| `fecha_vencimiento` | TEXT | ISO `YYYY-MM-DD` |
| `dias_resguardo_leche` | INTEGER NOT NULL DEFAULT 0 | |
| `synced` | INTEGER NOT NULL DEFAULT 1 | `0` = creado offline pendiente de subir |

**`sync_queue`** (cola de sincronización **y** Kardex/historial)

| Columna | Tipo | Notas |
| :-- | :-- | :-- |
| `client_uuid` | TEXT PK | UUID v4 (idempotencia) |
| `insumo_id`, `insumo_codigo`, `insumo_nombre` | TEXT NOT NULL | |
| `tipo_movimiento` | TEXT NOT NULL | `EGRESO`, `INGRESO`, `AJUSTE`, `TRASPASO`, `RETIRO` |
| `cantidad` | REAL NOT NULL | |
| `unidad_medida` | TEXT NOT NULL | |
| `observacion` | TEXT | |
| `diio` | TEXT | |
| `documento_referencia` | TEXT | |
| `fecha_local` | TEXT NOT NULL | ISO-8601 |
| `rut_usuario` | TEXT NOT NULL | |
| `sync_status` | TEXT NOT NULL DEFAULT `'PENDIENTE'` | `PENDIENTE` / `SINCRONIZADO` / `ERROR` |
| `server_id` | TEXT | ID del movimiento en servidor |
| `error_mensaje` | TEXT | |
| `intentos` | INTEGER NOT NULL DEFAULT 0 | Tope 5 |
| `stock_resultante` | REAL | |
| `centro_costo` | TEXT | |
| `lote` | TEXT | |
| `bodega_destino` | TEXT | Destino en operaciones `TRASPASO` |

**`bodegas`**: `id` INTEGER PK AUTOINCREMENT, `nombre` TEXT UNIQUE NOT NULL, `sector` TEXT NOT NULL, `responsable` TEXT NOT NULL DEFAULT `'Administración Moncopulli'`, `activo` INTEGER DEFAULT 1.

**`auditoria_local`**: `id` PK AUTOINCREMENT, `titulo`, `detalle`, `usuario`, `rol`, `entidad`, `accion`, `fecha` (todos TEXT NOT NULL).

**`animales`**: `diio` TEXT PK (solo 9 dígitos, sin prefijo `CL-`), `lote` TEXT, `raza` TEXT, `estado` TEXT DEFAULT `'ACTIVO'`.

#### 5.2.2 Migraciones (`_upgradeDB`)

| Versión | Cambio |
| :-: | :-- |
| 2 | `usuarios.refresh_token`, `sync_queue.documento_referencia` |
| 3 | `insumos.bodega` |
| 4 | `insumos.stock_minimo`, `insumos.activo`, `usuarios.activo`; crea `bodegas` y `auditoria_local`; siembra bodegas |
| 5 | `usuarios.estado_aprobacion`, `sync_queue.intentos`; crea y siembra `animales` |
| 6 | Limpia `sync_queue`, `auditoria_local` y usuarios `PENDIENTE`; re-siembra bodegas, animales e insumos |
| 7 | Metadatos FEFO (`presentacion`, `lote`, `fecha_vencimiento`, `dias_resguardo_leche`) y Kardex ampliado (`stock_resultante`, `centro_costo`, `lote`); enriquece catálogo existente |
| 8 | `insumos.synced`; marca como `synced=0` los insumos con `id > 12` |
| 9 | Agrega `sync_queue.bodega_destino`; limpia `usuarios.token` y `usuarios.refresh_token` a `NULL` (migración a `SecureTokenStore`); deduplica RUTs normalizados y convierte PINs de 6 dígitos en claro a PBKDF2-HMAC-SHA256 (`_migrateUsuariosV9`) |

#### 5.2.3 Datos semilla locales

- **7 bodegas** idénticas a las del servidor, con responsable (Administrador General, Asistente de Bodega, Operario Lechería, Operario Sanitario…).
- **4 animales** con `lote` y `raza`: `152034871` *Lote Ordeña Alta Producción · Potrero Norte* (Holstein Friesian, ACTIVO), `123456789` *Lote Vaquillas Reemplazo · Sector Puyehue* (Jersey × Holstein, ACTIVO), `987654321` *Lote Vacas Secas Preparto · Manga Central* (Overo Negro, ACTIVO), `000000000` *Baja Histórica · Predio Moncopulli* (Holstein Friesian, INACTIVO).
- **13 insumos** con presentación, lote y vencimientos relativos a hoy (p. ej. Cefalexina vence en +14 días con 4 días de resguardo; Ivermectina ya vencida hace 3 días con 28 días de resguardo; Detergente Ácido +24 días).
- **4 usuarios** (PIN `123456` almacenado con hash PBKDF2-HMAC-SHA256): María Soto (OPERARIO), Administrador General AgroStock, Rosa Vera (ASISTENTE_BODEGA), Pedro Muñoz (OPERARIO_SANITARIO).

#### 5.2.4 API pública de `DatabaseHelper`

| Grupo | Métodos |
| :-- | :-- |
| Núcleo | `database`, `refreshReactiveCounters({notifyVersion})`, `limpiarDatosTransaccionalesLocales({vaciarCatalogoProductos})` |
| Animales / DIIO | `normalizeDiioDigits`, `formatDiioDisplay` (→ `152 034 871`), `buscarAnimalPorDiio`, `getAllAnimales`, `getMovimientosPorDiio`, `getAnimalesEnResguardoLeche` |
| Insumos | `getAllInsumos({includeInactive})`, `getInsumoById`, `getInsumoByCodigo`, `getInsumosNoSincronizados`, `marcarInsumoSincronizadoYRemapear`, `getPendingStockDeltasByInsumo`, `getInsumosBajoStock`, `getInsumosConAlertaVencimiento`, `getInsumosOrdenadosFefo`, `getMovimientosPorInsumo`, `crearInsumoLocal`, `actualizarInsumoLocal`, `eliminarInsumoLocal({hardDelete})`, `restaurarInsumoLocal` |
| Stock | `descontarStockLocal` (transaccional, rechaza stock insuficiente), `sumarStockLocal` (actualiza bodega/lote/vencimiento), `registrarTraspasoBodegaLocal`, `ajustarStockDirectoLocal` |
| Bodegas | `getAllBodegas`, `crearBodegaLocal`, `actualizarBodegaLocal` (propaga el renombre a `insumos`), `eliminarBodegaLocal` (baja lógica) |
| Usuarios | `getAllUsuariosLocales`, `getUsuariosPendientesAprobacion`, `registrarSolicitudCuentaLocal`, `resolverAprobacionUsuario`, `guardarUsuarioLocal` |
| Auditoría | `registrarAuditoriaLocal`, `getAuditoriaReciente({limit=25})` |
| Cola de sync | `encolarTransaccion`, `getTransaccionesPendientes` (`PENDIENTE` o `ERROR` con `intentos < 5`), `getTransaccionesConError`, `getHistorialMovimientos`, `countTransaccionesPendientes`, `marcarTransaccionSincronizada`, `marcarTransaccionError({permanent})`, `reintentarTransaccionError`, `descartarTransaccionError` |

Reglas relevantes:

- **Resguardo de leche**: para cada salida con DIIO de un insumo con `dias_resguardo_leche > 0`, `fin = fecha_aplicación + días`; si aún no vence, el animal figura en resguardo con `dias_restantes = ceil(horas/24)`; ordenado ascendente.
- **Poison pills**: `marcarTransaccionError(permanent: true)` fija `intentos = 5`; los errores transitorios incrementan `MIN(5, intentos+1)`. Con `intentos >= 5` el evento deja de reenviarse hasta que el usuario pulse *Reintentar*.
- **Traspaso**: actualiza `insumos.bodega` localmente, inserta en `sync_queue` con `tipo_movimiento = 'TRASPASO'`, `bodega_destino`, `sync_status = 'PENDIENTE'`, `server_id = null` y registra auditoría local `TRASPASO_BODEGA`. Al sincronizar vía `/api/v1/sync/batch`, el servidor actualiza `producto.id_bodega` y registra el movimiento `TRASPASO`.
- **Ajuste directo**: actualiza stock local y, si `nuevoStock >= 0` (permite ajustar a `0`), encola un movimiento `AJUSTE` con `cantidad = nuevoStock` (el servidor interpreta `AJUSTE` como **valor absoluto**).
- Acciones de auditoría local: `CREAR_PRODUCTO`, `ACTUALIZAR_PRODUCTO`, `ELIMINAR_PRODUCTO`, `REACTIVAR_PRODUCTO`, `TRASPASO_BODEGA`, `AJUSTE_INVENTARIO`, `CREAR_BODEGA`, `ACTUALIZAR_BODEGA`, `ELIMINAR_BODEGA`, `SOLICITUD_REGISTRO`, `APROBAR_USUARIO`, `RECHAZAR_USUARIO`, `GESTION_USUARIO`, `INGRESO`.

### 5.3 MongoDB — auditoría documental y patrón Outbox (`backend/mongo_outbox.py`)

- **Opcional**: sin `MONGODB_URI` los eventos permanecen en `sync_outbox` con estado `PENDIENTE`.
- Cliente `MongoClient` con `serverSelectionTimeoutMS=2500` y `connectTimeoutMS=2500`; BD `MONGODB_DB` (por defecto `agrostock_auditoria`), colección **`sync_events`** con índice **único** en `id_transaccion_local`.
- Los errores de conexión se registran sin exponer credenciales.

**Documento de evento** (Anexo D, `build_event_document`):

```json
{
  "event_id": "<uuid4>",
  "schema_version": 1,
  "id_transaccion_local": "<uuid>",
  "received_at": "2026-11-25T14:03:11.123456+00:00",
  "event_type": "MOVEMENT_ACCEPTED",
  "payload": { "id_producto": 1, "tipo_operacion": "EGRESO", "cantidad": 2.0, "diio": null },
  "processing": { "status": "PROCESSED", "attempts": 1, "last_error_code": null }
}
```

No incluye PIN, tokens ni secretos (verificado por pruebas).

**Procesamiento** (`process_outbox_pending(db, collection=None, limit=50)`): toma eventos `PENDIENTE`/`ERROR` ordenados por antigüedad, incrementa `intentos`, hace `upsert` idempotente con `$setOnInsert`; éxito → `ENVIADO` + `procesado_en`; fallo → vuelve a `PENDIENTE` con `last_error_code = <tipo de excepción>`. Devuelve `{procesados, fallidos, disponible}`. Se ejecuta automáticamente de forma periódica mediante `_outbox_worker` en `lifespan` (`backend/app.py`, cada `OUTBOX_POLL_INTERVAL_SECONDS` s cuando `MONGODB_URI` está definido y `ENV != "test"`) y también puede dispararse manualmente con `POST /api/v1/sync/outbox/process`.

### 5.4 Supabase — réplica espejo (`backend/supabase_mirror.py`)

- **Habilitado** si existen `SUPABASE_URL` y una clave (`SUPABASE_SECRET_KEY` → `SUPABASE_SERVICE_ROLE_KEY` → `SUPABASE_PUBLISHABLE_KEY` → `SUPABASE_KEY`, en ese orden de prioridad).
- Cabeceras: `apikey`, `Content-Type: application/json`, `Prefer: resolution=merge-duplicates,return=minimal`; si la clave empieza con `eyJ` también `Authorization: Bearer`.
- **`supabase_upsert(table, records, on_conflict)`**: `POST /rest/v1/{table}?on_conflict=…` (timeout 10 s) con **hasta 3 intentos y backoff exponencial** (`0.5s * 2^attempt`) ante errores de red o HTTP 5xx. Si Supabase responde que falta una columna (`Could not find the '<col>' column`), la descarta, la recuerda en `_UNSUPPORTED_COLS` y reintenta (hasta 8 veces). Ante `409/23505` (UNIQUE) hace upsert fila por fila y, si persiste, `PATCH` por la columna natural (`rol→nombre_rol`, `categoria→nombre_categoria`, `producto→codigo_sku`, `usuario→identificador`, `animal→diio`, `proveedor→identificador`).
- **Métricas en memoria**: `get_supabase_mirror_stats()` y `reset_supabase_mirror_stats()` exponen contadores `{"ok", "fallos", "reintentos"}` consultables en `GET /api/v1/sync/status`.
- **`supabase_fetch_map(table, key, val)`**: lee `{key: val}` para remapear claves foráneas por nombre natural.
- **Serializadores**: `serialize_rol/usuario/bodega/categoria/producto/animal/proveedor/movimiento/auditoria/outbox` (incluye `estado_aprobacion` en usuario e `id_bodega_destino` en movimiento). Por seguridad, `serialize_usuario` **redacta `pin_hash`** enviando `"[REDACTED_IN_MIRROR]"`.
- **Sincronizaciones**: `mirror_movimiento_bundle` (usuario + producto + movimiento + auditoría + outbox), `mirror_user_and_audit`, `mirror_product_and_audit` (remapea `id_bodega`/`id_categoria` por nombre), `sync_all_to_supabase` (orden por claves foráneas: roles → usuarios → bodegas → categorías → productos → animales → proveedores → movimientos → auditoría → outbox; remapea IDs por nombre/SKU) y `supabase_clean_transactional_data` (borra `sync_outbox`, `movimiento`, `registro_auditoria` y los usuarios que no sean los 4 base).
- `fire_and_forget_supabase(coro)` programa la tarea con `loop.create_task`.

---

## 6. API REST (FastAPI)

### 6.1 Configuración y ciclo de vida

- **Entrada**: `main.py` (`from backend.app import app`), servida con `uvicorn main:app`. Fábrica `create_app()` en `backend/app.py`.
- **Metadatos**: título *AgroStock API*, descripción *Backend oficial Offline-First para el control de bodega agrícola AgroStock*, versión `2.0.0`.
- **`lifespan`**: al iniciar ejecuta `init_db_and_seed()` (crea tablas, aplica `run_schema_migrations` y siembra datos iniciales). Si `MONGODB_URI` está definido y `ENV != "test"`, lanza el worker periódico `_outbox_worker(OUTBOX_POLL_INTERVAL_SECONDS)` y lo cancela ordenadamente al cerrar.
- **Guardia de secreto JWT (`backend/config.py`)**: si `ENV == "production"` y `JWT_SECRET_KEY` está ausente, comienza con `"dev-"` o tiene menos de 32 caracteres, lanza `RuntimeError` impidiendo arrancar con una clave débil.
- **CORS**: `allow_origins = CORS_ORIGINS` (por defecto `*`), **`allow_credentials = "*" not in settings.CORS_ORIGINS`** (es `False` cuando se usa `*`), métodos y cabeceras `*`.
- **Handler global**: cualquier `Exception` → HTTP 500 `{"detail": "Error interno del servidor."}` (solo registra el nombre del tipo de excepción).
- **Routers**: `auth`, `insumos`, `movimientos`, `admin`.

**Variables de entorno** (`backend/config.py` / `.env.example`)

| Variable | Defecto | Descripción |
| :-- | :-- | :-- |
| `ENV` | `development` | Entorno (`development`, `test`, `production`) |
| `DATABASE_URL` | `sqlite+aiosqlite:///./agrostock_dev.db` | Cadena de conexión (se normaliza a `postgresql+asyncpg://`) |
| `JWT_SECRET_KEY` | `dev-insecure-secret-change-in-production-agrostock-2026` | Clave HS256 (**en `production` exige ≥32 chars sin prefijo `dev-`**) |
| (fijo) `JWT_ALGORITHM` | `HS256` | |
| `ACCESS_TOKEN_EXPIRE_MINUTES` | `15` | |
| `REFRESH_TOKEN_EXPIRE_DAYS` | `7` | |
| `SEED_DEMO_USERS` | `true` en dev/test, `false` en prod | Siembra los 4 usuarios demo iniciales si no existen |
| `ALLOW_ADMIN_RESET` | `true` en dev/test, `false` en prod | Habilita `POST /api/v1/admin/reset-transacciones?confirm=true` |
| `RATE_LIMIT_ENABLED` | `true` (salvo `ENV=test` → `false`) | Activa el limitador de tasa por IP (`backend/rate_limit.py`) |
| `OUTBOX_POLL_INTERVAL_SECONDS` | `60` | Intervalo en segundos del worker periódico del Outbox hacia MongoDB |
| `MONGODB_URI` | *(vacío)* | Habilita el outbox a MongoDB |
| `MONGODB_DB` | `agrostock_auditoria` | |
| `SUPABASE_URL` | *(vacío)* | Habilita la réplica |
| `SUPABASE_SECRET_KEY` (alias `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_KEY`) | *(vacío)* | Clave de Supabase |
| `CORS_ORIGINS` | `*` | Lista separada por comas (`*` desactiva `allow_credentials`) |

### 6.2 Seguridad (`backend/security.py`, `backend/rate_limit.py`)

- **PIN**: `argon2-cffi` `PasswordHasher()` (Argon2id). `verify_pin` devuelve `False` ante cualquier error.
- **JWT de acceso** (HS256): claims `sub` (= `id_usuario`), `rol`, `type="access"`, `iat`, `exp`. Duración 15 min por defecto.
- **Refresh token**: `secrets.token_urlsafe(48)`; se guarda **solo su hash SHA-256**; 7 días; rotación en cada uso.
- **`get_current_user`**: exige esquema `Bearer`; valida firma, expiración y `type == "access"`; **recarga el usuario y su rol desde BD** y exige `activo`. Respuestas 401 con `WWW-Authenticate: Bearer` y mensajes: *Credenciales de autenticación requeridas.*, *Token expirado.*, *Token inválido.*, *Tipo de token inválido.*, *Token sin identificador de usuario.*, *Usuario no encontrado o inactivo.*
- **`require_permission(Permission)`**: dependencia que responde `403` con *El perfil '<rol>' no tiene permiso para esta operación.*
- **Normalización**: `normalize_rut` (quita `.`/`-`, mayúsculas) y `normalize_diio` (cualquier formato de 9 dígitos → `CL-XXXXXXXXX`; en otro caso devuelve el texto en mayúsculas).
- **Bloqueo de cuenta**: 5 intentos fallidos (`MAX_FAILED_ATTEMPTS`) → bloqueo de 5 minutos (`LOCKOUT_MINUTES`) y contador a 0.
- **Rate limiting por IP (`backend/rate_limit.py`)**: `SlidingWindowRateLimiter` en memoria con ventana deslizante (controlado por `RATE_LIMIT_ENABLED`). Al exceder el límite responde `429` con cabecera `Retry-After`:
  - `POST /api/v1/auth/login`: `20` req / `60` s (`auth_login`)
  - `POST /api/v1/auth/register-request`: `10` req / `300` s (`auth_register`)
  - `POST /api/v1/auth/refresh`: `30` req / `60` s (`auth_refresh`)

### 6.3 Esquemas Pydantic (`backend/schemas.py`)

| Esquema | Campos y validaciones |
| :-- | :-- |
| `LoginRequest` | `identificador?` (3–30), `rut?` (3–30), `pin` (regex `^\d{6}$`); `get_identificador()` usa `identificador` o `rut` |
| `VerifyPinRequest` | `pin` (6 dígitos) |
| `RefreshTokenRequest` | `refresh_token` (16–256) |
| `TokenResponse` | `access_token`, `refresh_token`, `token_type="bearer"`, `expires_in` (s), `id_usuario`, `rut`, `nombre`, `rol` |
| `InsumoOut` | `id` (str), `id_producto`, `codigo`, `nombre`, `categoria`, `descripcion`, `stock_actual`, `stock_minimo`, `unidad_medida`, `requires_diio`, `bodega`, `bajo_stock` |
| `ProductoCreate` | `id_bodega` ≥1, `id_categoria` ≥1, `codigo_sku` (2–60), `descripcion` (2–180), `detalle_tecnico?` (≤500), `stock_actual` ≥0 (def. 0), `stock_minimo` ≥0 (def. 0), `unidad_medida` (1–20) |
| `ProductoUpdate` | todos opcionales: `descripcion`, `detalle_tecnico`, `stock_minimo`, `unidad_medida`, `id_bodega`, `id_categoria`, `activo` |
| `MovimientoItemIn` | `id_transaccion_local?`/`client_transaction_id?` (8–64); `id_producto?`/`insumo_id?`/`insumo_codigo?`; `tipo_operacion?`/`tipo_movimiento?` ∈ {`INGRESO`,`EGRESO`,`AJUSTE`,`TRASPASO`,`RETIRO`} (`RETIRO` ≡ `EGRESO`); `cantidad` (`≥ 0` para `AJUSTE`, `> 0` para el resto, ≤1 000 000); `diio?`, `id_animal?`, `id_proveedor?`, `id_bodega_destino?`, `bodega_destino?` (≤100), `documento_referencia?` (≤100), `observacion?` (≤500), `fecha_hora_cliente?`/`fecha_movimiento?` |
| `BatchSyncRequest` | `timestamp?`, `transacciones` (1–100 ítems) |
| `UsuarioCreate` | `identificador` (3–30), `nombre_completo` (2–120), `pin` (6 dígitos), `nombre_rol` ∈ 4 roles |
| `UsuarioUpdate` | `nombre_completo?`, `nombre_rol?`, `activo?`, `pin?` |
| `RegisterRequest` | `identificador` (3–30), `nombre_completo` (2–120), `pin` (6 dígitos), `nombre_rol` ∈ {`OPERARIO`, `OPERARIO_SANITARIO`, `ASISTENTE_BODEGA`} |
| `ApprovalRequest` | `aprobar: bool` |

El contrato admite **dos "dialectos"** de campos (servidor: `id_transaccion_local`, `id_producto`, `tipo_operacion`; móvil: `client_transaction_id`, `insumo_id`, `tipo_movimiento`) resueltos por `resolve_tx_id()`, `resolve_producto_id()`, `resolve_tipo()` y `resolve_fecha_cliente()`.

### 6.4 Catálogo de endpoints

Base URL producción: `https://function-bun-production-569d7430.up.railway.app`. Todos los endpoints bajo `/api/v1` requieren `Authorization: Bearer <access_token>` salvo `login`, `register-request` y `refresh`.

| # | Método | Ruta | Permiso / Rol | Descripción |
| :-: | :-: | :-- | :-- | :-- |
| 1 | GET | `/` | Público | `{"message":"Bienvenido a la API de AgroStock","version":"2.0.0"}` |
| 2 | GET | `/health` | Público | `SELECT 1`; `200 {"status":"ok","database":"connected","result":1}` o `503 {"status":"error","database":"disconnected"}` |
| 3 | POST | `/api/v1/auth/login` | Público (rate limit 20/60s) | Login con RUT/identificador + PIN |
| 4 | POST | `/api/v1/auth/register-request` | Público (rate limit 10/300s) | Solicitud de registro (`PENDIENTE` e inactiva hasta aprobación) |
| 5 | POST | `/api/v1/auth/verify-pin` | Autenticado | Verifica el PIN del usuario actual |
| 6 | POST | `/api/v1/auth/refresh` | Público (refresh token, 30/60s) | Renueva tokens con rotación |
| 7 | POST | `/api/v1/auth/logout` | Autenticado | Revoca un refresh token |
| 8 | GET | `/api/v1/insumos` | Autenticado | Lista productos activos ordenados por descripción |
| 9 | GET | `/api/v1/insumos/{id_producto}` | Autenticado | Detalle de un producto activo |
| 10 | POST | `/api/v1/insumos` | `gestion_productos` | Crea producto (SKU `AUTO`) |
| 11 | PATCH | `/api/v1/insumos/{id_producto}` | `gestion_productos` | Actualiza/archiva producto |
| 12 | GET | `/api/v1/bodegas` | Autenticado | Bodegas activas |
| 13 | GET | `/api/v1/categorias` | Autenticado | Categorías |
| 14 | GET | `/api/v1/animales/{diio}` | Autenticado | Valida un DIIO |
| 15 | POST | `/api/v1/movimientos` | Autenticado + RBAC por operación | Registra un movimiento (`INGRESO`/`EGRESO`/`AJUSTE`/`TRASPASO`) |
| 16 | GET | `/api/v1/movimientos?limit=50` | Autenticado | Lista movimientos (propios o globales) |
| 17 | POST | `/api/v1/sync/batch` | Autenticado + RBAC por operación | Sincronización por lotes |
| 18 | GET | `/api/v1/sync/status` | Autenticado | Contadores del outbox + stats de réplica Supabase |
| 19 | POST | `/api/v1/sync/outbox/process` | `consultar_bitacora_global` | Publica el outbox a MongoDB |
| 20 | GET | `/api/v1/admin/usuarios` | `gestion_usuarios` | Lista usuarios (incluye `estado_aprobacion`) |
| 21 | GET | `/api/v1/admin/usuarios/pendientes` | `gestion_usuarios` | Lista solicitudes con `estado_aprobacion == 'PENDIENTE'` |
| 22 | POST | `/api/v1/admin/usuarios/{id_usuario}/aprobar` | `gestion_usuarios` | Aprueba (`activo=True`, `APROBADO`) o rechaza (`activo=False`, `RECHAZADO`) |
| 23 | POST | `/api/v1/admin/usuarios` | `gestion_usuarios` | Crea usuario |
| 24 | PATCH | `/api/v1/admin/usuarios/{id_usuario}` | `gestion_usuarios` | Actualiza usuario |
| 25 | GET | `/api/v1/admin/auditoria?limit=100` | `consultar_bitacora_global` | Bitácora (máx. 500) |
| 26 | GET | `/api/v1/admin/reportes/stock` | `consultar_bitacora_global` | Reporte de stock |
| 27 | POST | `/api/v1/admin/sync-supabase` | `consultar_bitacora_global` | Réplica manual a Supabase |
| 28 | POST | `/api/v1/admin/reset-transacciones?confirm=true` | `reset_sistema` | Limpia datos transaccionales (requiere `ALLOW_ADMIN_RESET=true` y `confirm=true`) |

#### 6.4.1 Autenticación (`routers/auth.py`, tag *Autenticación*)

**`POST /api/v1/auth/login`**

Request: `{"rut": "14821903K", "pin": "123456"}` (acepta `identificador` en vez de `rut`).
Proceso: normaliza el identificador → busca usuario con rol → si `estado_aprobacion != "APROBADO"` responde `403` (*pendiente de aprobación* o *rechazada*) → si no existe o está inactivo responde `401 "Usuario no encontrado o inactivo."` → si `locked_until` futuro → `429 "Cuenta bloqueada temporalmente por múltiples intentos fallidos."` → si el PIN es incorrecto: `failed_attempts += 1`; al llegar a 5 → `locked_until = ahora + 5 min` y contador a 0; registra auditoría `LOGIN_FALLIDO`, replica a Supabase y responde `401 "PIN incorrecto."` → si es correcto: reinicia contador/bloqueo, emite JWT + refresh token (hash en BD), registra `LOGIN_EXITOSO` y replica.
Response `200` (`TokenResponse`):

```json
{
  "access_token": "<jwt>",
  "refresh_token": "<token urlsafe 48 bytes>",
  "token_type": "bearer",
  "expires_in": 900,
  "id_usuario": "<uuid>",
  "rut": "14821903K",
  "nombre": "Operario Agrícola Moncopulli",
  "rol": "OPERARIO"
}
```

Errores: `401`, `403`, `422` (PIN no numérico de 6 dígitos o falta identificador), `429` (bloqueo de cuenta o rate limit con `Retry-After`).

**`POST /api/v1/auth/register-request`** (`201`) — body `RegisterRequest`: `{"identificador", "nombre_completo", "pin", "nombre_rol"}` (`OPERARIO`, `OPERARIO_SANITARIO` o `ASISTENTE_BODEGA`). Normaliza el RUT, verifica duplicados (`409`) y rol válido (`400`), crea usuario con `activo=False`, `estado_aprobacion="PENDIENTE"`, `pin_hash` Argon2id, auditoría `SOLICITUD_REGISTRO` y mirror a Supabase. Responde `{"id_usuario", "identificador", "estado_aprobacion": "PENDIENTE", "mensaje"}`. Rate limit: 10 req / 300 s por IP.

**`POST /api/v1/auth/verify-pin`** — body `{"pin":"123456"}`; `200 {"valid":true,"id_usuario":"…"}` o `401 "PIN incorrecto."`.

**`POST /api/v1/auth/refresh`** — body `{"refresh_token":"…"}`. Valida que exista, no esté revocado ni vencido y que el usuario siga activo; **revoca el token usado** y devuelve un `TokenResponse` nuevo. Errores `401`: *Refresh token inválido o revocado.*, *Refresh token expirado.*, *Usuario inactivo o no encontrado.* Rate limit: 30 req / 60 s por IP.

**`POST /api/v1/auth/logout`** — body `{"refresh_token":"…"}`; revoca el token si pertenece al usuario; `200 {"status":"ok","mensaje":"Sesión cerrada correctamente."}`.

#### 6.4.2 Catálogo y trazabilidad (`routers/insumos.py`, tag *Catálogo y Trazabilidad*)

- **`GET /api/v1/insumos`** → `list[InsumoOut]`. `bajo_stock = stock_actual <= stock_minimo`; `requires_diio = categoria.exige_trazabilidad`; `descripcion = detalle_tecnico or descripcion`; `nombre = descripcion` del producto.
- **`GET /api/v1/insumos/{id_producto}`** → `InsumoOut` o `404 "Insumo no encontrado."` (solo productos activos).
- **`POST /api/v1/insumos`** (`201`) — si `codigo_sku` está vacío o es `AUTO` se genera `INS-{max(id)+1:03d}`; SKU en mayúsculas; `409 "Ya existe un producto con ese código SKU."`; `400 "Bodega o categoría inexistente."`; registra auditoría `CREAR_PRODUCTO` y replica (`mirror_product_and_audit`).
- **`PATCH /api/v1/insumos/{id_producto}`** — actualiza campos informados (incluye `activo` para archivar/restaurar); `404 "Producto no encontrado."`; auditoría `ACTUALIZAR_PRODUCTO`.
- **`GET /api/v1/bodegas`** → `[{"id_bodega","nombre","sector"}]` (sector por defecto `"Sector Principal"`).
- **`GET /api/v1/categorias`** → `[{"id_categoria","nombre","exige_trazabilidad"}]`.
- **`GET /api/v1/animales/{diio}`** — normaliza el DIIO (`152 034 871` → `CL-152034871`); `404 "No se encontró ningún animal con DIIO …"`; `400 "El animal … se encuentra INACTIVO."`; `200 {"id_animal","diio","estado"}`.

#### 6.4.3 Movimientos y sincronización (`routers/movimientos.py`)

- **`POST /api/v1/movimientos`** (`201`) → `procesar_movimiento_transaccional` (ver 6.5).
- **`POST /api/v1/sync/batch`** (`200`) — procesa cada transacción de forma independiente; si una falla hace `rollback` y continúa con las demás. Extrae `actor_id` y `actor_role` **antes** de cualquier rollback (evita `MissingGreenlet`, regresión P0-01).

```json
{
  "procesados": [
    {"estado":"PROCESADO","mensaje":"…","client_transaction_id":"…","id_transaccion_local":"…","server_transaction_id":"…"}
  ],
  "rechazados": [
    {"client_transaction_id":"…","status_code":400,"detail":"Stock insuficiente. Stock actual: 12.0, solicitado: 999999.0"}
  ],
  "total_recibidos": 2
}
```

  Códigos en `rechazados`: los de `HTTPException` (400/403/404…), `422` para `ValueError`, `500` para el resto (`"Error interno al procesar transacción (<Tipo>)."`).
- **`GET /api/v1/sync/status`** → `{"outbox_pendientes": n, "outbox_enviados": n, "supabase_mirror": {"ok": n, "fallos": n, "reintentos": n}}`.
- **`POST /api/v1/sync/outbox/process`** → `{procesados, fallidos, disponible}`.
- **`GET /api/v1/movimientos?limit=50`** — máx. 200, orden descendente por `recibido_en`; si el rol **no** tiene `consultar_bitacora_global` solo ve los suyos. Campos: `id_movimiento`, `id_transaccion_local`, `id_usuario`, `id_producto`, `id_animal`, `tipo_operacion`, `id_bodega_destino`, `cantidad`, `requiere_diio`, `documento_referencia`, `observacion`, `recibido_en`, `estado_sincronizacion`.

#### 6.4.4 Administración y reportes (`routers/admin.py`, tag *Administración y Reportes*)

- **`GET /api/v1/admin/usuarios`** → `[{id_usuario, identificador, nombre_completo, rol, activo, estado_aprobacion}]`.
- **`GET /api/v1/admin/usuarios/pendientes`** → lista usuarios con `estado_aprobacion == "PENDIENTE"` ordenados por `creado_en ASC` (`[{id_usuario, identificador, nombre_completo, rol, activo, estado_aprobacion, creado_en}]`).
- **`POST /api/v1/admin/usuarios/{id_usuario}/aprobar`** — body `ApprovalRequest` (`{"aprobar": true|false}`). Activa y marca `APROBADO` o desactiva y marca `RECHAZADO`; registra auditoría `APROBAR_USUARIO` / `RECHAZAR_USUARIO` y replica a Supabase. Responde `{"id_usuario", "activo", "estado_aprobacion"}` (`404` si no existe).
- **`POST /api/v1/admin/usuarios`** (`201`) — `409 "Ya existe un usuario con ese identificador."`, `400 "Rol inválido."`; guarda PIN con Argon2; auditoría `CREAR_USUARIO`; replica.
- **`PATCH /api/v1/admin/usuarios/{id}`** — actualiza nombre, rol, `activo`, PIN; `404 "Usuario no encontrado."`; auditoría `ACTUALIZAR_USUARIO`; responde `{id_usuario, activo}`.
- **`GET /api/v1/admin/auditoria?limit=100`** — máx. 500, orden descendente.
- **`GET /api/v1/admin/reportes/stock`** → `{generado_en_utc, total_productos, alertas_bajo_stock, items:[{id_producto, codigo_sku, descripcion, categoria, bodega, stock_actual, stock_minimo, unidad_medida, alerta_bajo_stock}]}`.
- **`POST /api/v1/admin/sync-supabase`** → `{"status":"ok"|"disabled","tablas_sincronizadas":{tabla: n}}`.
- **`POST /api/v1/admin/reset-transacciones?confirm=true`** — requiere permiso `Permission.RESET_SISTEMA`, `ALLOW_ADMIN_RESET=true` (`403` si está deshabilitado) y parámetro `confirm=true` (`400` en caso contrario). Elimina `sync_outbox`, `movimiento`, `registro_auditoria`, `refresh_token`; borra usuarios que no sean los 4 base; re-siembra catálogo y stock; vacía `sync_events` en MongoDB; limpia y re-replica Supabase. Responde `{"status":"ok","mensaje":"Bases de datos limpiadas y listas para pruebas.","mongo_eventos_eliminados": n}`.

### 6.5 Lógica de negocio: `procesar_movimiento_transaccional`

Orden de validación y ejecución (`backend/services/movimiento_service.py`):

1. **Resolver identificadores**: `tx_id`, `prod_id` (o, si falta, se exige `insumo_codigo`), tipo (`RETIRO`→`EGRESO`), fecha cliente.
2. **Idempotencia**: si existe `Movimiento.id_transaccion_local == tx_id` devuelve `estado: YA_PROCESADO` con el `server_transaction_id` previo, **sin tocar stock**.
3. **RBAC por operación**: `EGRESO` → `egreso_general` (403 *No tiene permiso para registrar egresos.*); `INGRESO` → `ingreso_documento`; `AJUSTE` → `ajuste_stock`; `TRASPASO` → `traspaso_bodega`.
4. **Ingreso exige documento**: `400 "El ingreso requiere un número de guía o documento de referencia."`
5. **Producto**: por `id_producto` activo; *fallback* por `insumo_codigo` (SKU en mayúsculas); `404 "El producto especificado no existe o está inactivo."`
6. **Trazabilidad DIIO** (si la categoría `exige_trazabilidad` y es `EGRESO`): exige permiso `egreso_diio` (403), exige `diio` o `id_animal` (400), busca animal (404) y exige `ACTIVO` (400).
7. **Proveedor** (si viene): debe existir y estar activo (404).
8. **Bodega destino en `TRASPASO`**: requiere `id_bodega_destino` o `bodega_destino` (`400`); valida que exista (`404`) y esté activa (`400`).
9. **Stock / Bodega atómicos**: `EGRESO` → `UPDATE … WHERE stock_actual >= cantidad` (`rowcount == 0` → `400 "Stock insuficiente. Stock actual: X, solicitado: Y"`); `INGRESO` → suma; `TRASPASO` → `UPDATE producto SET id_bodega = bodega_destino_id`; `AJUSTE` → **fija** `stock_actual = cantidad` (acepta `0`).
10. **Inserta `Movimiento`** (`estado_sincronizacion = PROCESADO`, `id_bodega_destino`, `requiere_diio` solo si es egreso con trazabilidad).
11. **Auditoría + Outbox** en la misma transacción (`MOVIMIENTO_<TIPO>`, con `stock_anterior`/`stock_nuevo` en `AJUSTE` e `id_bodega_origen`/`id_bodega_destino` en `TRASPASO`; evento `MOVEMENT_ACCEPTED`), `commit`.
12. **Réplica a Supabase** (si está habilitada) en segundo plano.

Respuesta: `{"estado":"PROCESADO","mensaje":"Movimiento sincronizado con éxito y stock actualizado.","client_transaction_id","id_transaccion_local","server_transaction_id"}`.

### 6.6 Colección Postman (`postman/AgroStock_API.postman_collection.json`)

*AgroStock API v2 (Railway)*: variables `baseUrl` (URL de Railway) y `accessToken`; contiene el *Healthcheck*, *Login Operario (14821903K)* con script de test que guarda el token, y peticiones de verificación de JWT, RBAC, trazabilidad DIIO y `POST /api/v1/sync/batch` con `{{$guid}}` como `client_transaction_id`.

---

## 7. Aplicación móvil (Flutter / Android)

### 7.1 Configuración del proyecto

**`pubspec.yaml`** — `name: agrostock_app`, `publish_to: none`, `version: 1.0.0+1`, `sdk: >=3.0.0 <4.0.0`, `uses-material-design: true`, assets `assets/images/` (contiene `logo_agrostock.png`).

| Dependencia | Versión | Uso |
| :-- | :-- | :-- |
| `sqflite` | ^2.3.0 | SQLite local |
| `path` | ^1.8.3 | Ruta de la BD |
| `shared_preferences` | ^2.2.2 | Declarada (persistencia ligera) |
| `http` | ^1.2.0 | Cliente REST |
| `connectivity_plus` | ^6.1.0 | Detección de red / auto-sync |
| `uuid` | ^4.3.3 | UUID v4 de transacciones |
| `intl` | ^0.19.0 | Formato |
| `crypto` | ^3.0.6 | Derivación PBKDF2-HMAC-SHA256 de PIN local |
| `flutter_secure_storage` | ^9.2.2 | Almacenamiento seguro de tokens en Keystore/Keychain |
| `flutter_test`, `flutter_lints` (^3.0.0) | dev | Pruebas y lint (`analysis_options.yaml`) |

**Android nativo** (`android/app/build.gradle.kts`): `namespace` y `applicationId` = `cl.moncopulli.agrostock`; `compileSdk = 36`, `targetSdk = 35`, `minSdk = flutter.minSdkVersion`; Java/Kotlin **17**; firma *release* con `key.properties` si existe (si no, cae a firma *debug* con aviso; en CI con variable `CI` se **exige** keystore). `MainActivity.kt` en `kotlin/cl/moncopulli/agrostock/`.
**`AndroidManifest.xml`**: permisos `INTERNET` y `ACCESS_NETWORK_STATE`; etiqueta de la app **AgroStock**; `launchMode=singleTop`; `windowSoftInputMode=adjustResize`; `flutterEmbedding=2`.

**Arranque (`lib/main.dart`)**: `WidgetsFlutterBinding.ensureInitialized()` → abre/siembra SQLite (errores solo a `debugPrint`) → barra de estado transparente con iconos oscuros → `runApp(AgroStockApp)`. `MaterialApp` con título *AgroStock - Agrícola Moncopulli*, tema `AppTheme.lightTheme`, sin banner de debug y `home: LoginScreen`.

### 7.2 Capa *core*

#### Constantes de API (`api_constants.dart`)

`baseUrl` = URL de Railway. Rutas: `login /api/v1/auth/login`, `registerRequest /api/v1/auth/register-request`, `verifyPin`, `refreshToken /api/v1/auth/refresh`, `logout`, `insumos /api/v1/insumos`, `insumoDetail /api/v1/insumos/`, `bodegas`, `categorias`, `syncBatch /api/v1/sync/batch`, `syncStatus`, `movimientos`, `animales /api/v1/animales/`, `adminUsuarios`, `adminUsuariosPendientes /api/v1/admin/usuarios/pendientes`, `adminAuditoria`, `adminSyncSupabase`, `adminResetTransacciones /api/v1/admin/reset-transacciones?confirm=true`.

#### Sistema de diseño

- **Paleta (`AppColors`)**: primario *Verde Bosque* `#1B5E20` (hover/dark `#144818`), esmeralda `#10B981`/`#059669`, fondo `#F8FAFC`, tarjeta blanca, texto `#1E293B` / secundario `#64748B` / mudo `#94A3B8`, borde `#E2E8F0`, éxito `#166534` (fondo `#DCFCE7`), advertencia `#92400E` (fondo `#FEF3C7`, acento `#F59E0B`), error `#991B1B` (barra `#DC2626`, fondo `#FEE2E2`), salida/egreso `#C2410C`, info `#1E40AF` (acento `#2563EB`), offline `#92400E`.
- **Tema (`AppTheme`)**: Material 3 con `ColorScheme.fromSeed`; espaciado `screenPadding 16`, `cardGap 12`, `cardPadding 16`, `cardRadius 14`, `sheetRadius 22`, `buttonRadius 12`, `minTouchHeight 48`; estilos `kpiNumberStyle` (26 px, w800, cifras tabulares), `screenTitleStyle` (20), `itemTitleStyle` (16), `metadataStyle` (12.5), `sectionLabelStyle` (13).

#### Estado global reactivo (`AgroDataBus`, singleton)

| `ValueNotifier` | Contenido |
| :-- | :-- |
| `version` (int) | Se incrementa con `notifyDataChanged()` cuando cambian insumos/movimientos/bodegas/cola |
| `pendingSyncCount` (int) | Transacciones `PENDIENTE`/`ERROR` en la cola local |
| `activeAlertsCount` (int) | Insumos con bajo stock o alerta de vencimiento |
| `selectedBodega` (String, `'Todas'`) | Bodega activa del dashboard |
| `controlTabSegment` (int) | Segmento inicial de *Control* (0 Stock Bajo, 1 Vencimientos, 2 Envíos) |

#### Widgets reutilizables (`lib/core/widgets`)

| Widget | Descripción |
| :-- | :-- |
| `AgroNetworkPill`, `AgroHeader` | Píldora de conectividad (online/offline) y encabezado verde con título, subtítulo y botón atrás |
| `AgroStatusBadge` (+ `AgroBadgeTone`: optimal, warning, critical, info, neutral) | Insignias de estado |
| `AgroCategoryIcon`, `AgroEmptyState`, `AgroFilterChipPill` | Icono por categoría, estado vacío con acción, chip de filtro |
| `formatStockNumber`, `formatBodegaShort` | Utilidades (quita prefijos *Bodega* / *Bodega de*) |
| `MovementTimelineCard` | Tarjeta de línea de tiempo (dirección, centro de costo, stock resultante, estado de sync) |
| `showQuickSkuScannerSheet` | Hoja inferior para escanear/seleccionar SKU (visor con esquinas, lista del catálogo) |

### 7.3 Modelos

- **`InsumoModel`**: `id`, `codigo`, `nombre`, `categoria`, `descripcion`, `stockActual`, `stockMinimo` (def. 30), `unidadMedida`, `requiresDiio`, `bodega`, `activo`, `presentacion?`, `lote?`, `fechaVencimiento?` (ISO), `diasResguardoLeche`. Derivados:
  - `bajoStock = stock <= mínimo`; `agotado = stock <= 0`.
  - **Semáforo** `stockStatus`: *crítico* si `stock <= 0` o `stock <= 50 % del mínimo`; *advertencia* si `stock <= mínimo`; *óptimo* en otro caso. Etiquetas: *Agotado*, *Crítico*, *Bajo*, *Óptimo*. `nivelStockRatio` = `stock / (2·mínimo)` acotado a 0.05–1.0.
  - **Vencimiento** `expiryStatus`: *none*, *valid*, *expiringSoon* (≤ 30 días), *expired* (< 0). `diasParaVencer`, `tieneAlertaVencimiento`, `fechaVencimientoFormatted` (`dd-MM-yyyy`) y `expiryBadgeLabel` (*Sin vencimiento*, *Vencido hace N d*, *Vence hoy*, *Vence en N d*, *Vigente · fecha*).
  - `copyWith`, `fromMap`, `toMap`.
- **`SyncTransactionModel`**: ver columnas de `sync_queue` (incluye `bodegaDestino`); genera `clientUuid` con `Uuid().v4()` y `fechaLocal` ISO-8601 si no se entregan. `isIngreso`, `isTraspaso`, `isSalida` (= ni ingreso ni traspaso), `shortUuid` (`abcd…wxyz`). **`toApiPayload()`**: `client_transaction_id`, `insumo_id`, `insumo_codigo`, `tipo_movimiento`, `cantidad`, `observacion` (antepone el centro de costo si no está incluido), `diio` (canónico `CL-XXXXXXXXX` si tiene 9 dígitos), `documento_referencia`, `fecha_movimiento` y `bodega_destino` (si aplica).
- **`UserModel`**: `rut`, `nombre`, `rol`, `token?`, `refreshToken?`, `isGuest`; fábrica `guest()` (`INVITADO`, *Operario Invitado*, rol `Invitado`); `fromJson` acepta `token` o `access_token`.

### 7.4 Servicios

#### `SecureTokenStore` (`lib/services/secure_token_store.dart`, singleton)

- Almacén seguro de `access_token` y `refresh_token` por RUT normalizado sobre `FlutterSecureStorage` con `AndroidOptions(encryptedSharedPreferences: true)` (Keystore en Android / Keychain en iOS).
- Incluye respaldo en memoria ante `MissingPluginException` / `PlatformException` (útil en entornos de pruebas unitarias sin canal nativo).
- Métodos: `saveTokens(rut, {accessToken, refreshToken})`, `readAccessToken(rut)`, `readRefreshToken(rut)`, `clearTokens(rut)`.

#### `AuthService` (`lib/services/auth_service.dart`, singleton)

- `currentUser`, `hasRemoteSession` (hay JWT), `authHeaders` (JSON + `Bearer`).
- **`hashLocalPin(cleanRut, pin)` / `verifyLocalPin(cleanRut, pin, storedHash)`**: hash criptográfico **PBKDF2-HMAC-SHA256** (`10 000` iteraciones, clave de 32 bytes, salt aleatorio de 16 bytes con `Random.secure()`) sobre `<RUT_NORMALIZADO>:<pin>`, almacenado como `pbkdf2_sha256$10000$<saltHex>$<hashHex>` y verificado en tiempo constante.
- **`loginWithRutAndPin`** — dos etapas (sin credenciales demo embebidas):
  1. **Remota**: `POST /auth/login` con `{rut, pin}` (timeout 7 s). `200` → guarda JWT/refresh en **`SecureTokenStore`** y persiste el usuario en SQLite con `pin_hash` PBKDF2 y `token: null`, `refresh_token: null`. `429` → error de bloqueo; `401/403` → error de credenciales/aprobación (se respeta el rechazo del servidor).
  2. **Offline**: ante fallo de red/timeout consulta `usuarios` (`activo = 1`) comparando RUT normalizado y verificando `verifyLocalPin` (PBKDF2), recuperando los tokens desde `SecureTokenStore`. **No existe fallback con PIN en claro ni credenciales demo embebidas en código.**
- `loginAsGuest()`, `refreshSession()` (`POST /auth/refresh`, timeout 5 s, lee y actualiza tokens en `SecureTokenStore`) y `logout()` (limpia `SecureTokenStore` y notifica `POST /auth/logout`, timeout 3 s, ignorando errores).

#### `SyncService` (singleton)

- **`_sendAuthorized`**: ejecuta la petición con el JWT; ante `401` intenta `refreshSession()` y reintenta una vez.
- **Catálogo → servidor**: `_resolveCatalogForeignKeys` (resuelve `id_bodega`/`id_categoria` por nombre; *fallback* bodega 1 y categoría 4 si exige DIIO, si no 1), `crearProductoRemoto`, `actualizarProductoRemoto`, `sincronizarProductosLocalesPendientes` (sube insumos con `synced = 0`, remapea IDs/SKU local → servidor; ante `409` reconcilia por SKU).
- **`sincronizarColaPendiente()`**: requiere sesión con JWT; sube productos pendientes; envía `POST /sync/batch` con `{timestamp, transacciones}` (timeout 10 s, incluye `TRASPASO` con `bodega_destino` y `AJUSTE` incluso a `0`). Procesa la respuesta: *procesados* → `marcarTransaccionSincronizada`; *rechazados* → `marcarTransaccionError`, **permanente** si el código es 400/403/404/422. Devuelve `SyncResult(success, totalProcesados, totalRechazados, mensaje)`. Maneja `401` (*Sesión expirada…*), otros errores HTTP y falta de conexión (*Las transacciones siguen seguras en SQLite*).
- **`sincronizarCatalogoDesdeApi()`**: `GET /insumos`; para cada ítem calcula `stock efectivo = stock servidor + delta de movimientos PENDIENTE` (no pisa trabajo offline), conserva metadatos FEFO locales (presentación, lote, vencimiento, resguardo) cuando el servidor no los envía, guarda con `synced = 1` y elimina ítems `synced = 1` que ya no existen en el servidor.
- **Registro, aprobación y administración**: `solicitarCuentaRemota` (`POST /api/v1/auth/register-request`), `resolverAprobacionUsuarioRemota` (`GET /api/v1/admin/usuarios/pendientes` + `POST /api/v1/admin/usuarios/{id}/aprobar`), `crearUsuarioRemoto` (`POST /api/v1/admin/usuarios`), `postAdminAction(path)` (`sync-supabase` / `reset-transacciones?confirm=true`, timeout 12 s).
- `ApiActionResult(ok, statusCode, message, data)`.

### 7.5 Navegación y pantallas

```mermaid
flowchart LR
    LOGIN["LoginScreen"] --> NAV["MainNavigationScreen (4 pestañas)"]
    NAV --> T0["Inicio — HomeScreen"]
    NAV --> T1["Inventario — InsumosScreen"]
    NAV --> T2["Kardex — HistorialScreen"]
    NAV --> T3["Control — ControlAlertasScreen"]
    T1 --> DET["InsumoDetailScreen"]
    T0 --> QM["Hoja QuickMovementSheet"]
    T0 --> TRASP["Hoja TransferenciaBodega"]
    T0 --> FICHA["FichaAnimalScreen"]
    DET --> RET["RegistrarRetiroScreen"]
    RET --> IDA["IdentificarAnimalScreen (DIIO)"]
    RET --> OK["RetiroSuccessScreen"]
    IDA --> OK
    PERFIL["PerfilScreen"] --> ADM["AdminReportesScreen"]
    ADM --> CRUD["AdminInventarioCrudScreen"]
    ADM --> ING["AdminIngresoInsumoScreen"]
```

La navegación inferior tiene **4 pestañas** (`IndexedStack`): **Inicio**, **Inventario**, **Kardex** y **Control** (con insignia roja = alertas + pendientes de envío, tope `99+`). `MainNavigationScreen`:

- Al iniciar y cada vez que **se recupera la conexión** (`connectivity_plus`) ejecuta `sincronizarColaPendiente()` + `sincronizarCatalogoDesdeApi()` (con guarda `_isSyncing`) y muestra un *SnackBar* si se procesaron operaciones.
- Cambiar de pestaña refresca contadores reactivos y da *feedback* háptico.

| Pantalla | Archivo | Funcionalidad |
| :-- | :-- | :-- |
| **Login** | `auth/login_screen.dart` | RUT + teclado numérico propio (`NumericKeypad`) + `PinDotsIndicator` de 6 dígitos + `AgroStockLogo`. Chips de acceso rápido *Admin*, *Bodeguero*, *Sanitario*, *Operario* (RUT demo). Botón *Ingresar*. *Crear cuenta · pendiente de aprobación*: formulario (RUT, nombre, PIN de 6 dígitos, rol `OPERARIO`/`OPERARIO_SANITARIO`/`ASISTENTE_BODEGA`) que envía la solicitud al backend (`SyncService.solicitarCuentaRemota` → `POST /api/v1/auth/register-request`) y la registra localmente como `PENDIENTE` hasta que un administrador la apruebe. |
| **Inicio** | `home/home_screen.dart` | Saludo por rol (*Administrador*, *Bodeguero*, *Sanitario*, *Operario* · Agrícola Moncopulli), selector de bodega (`selectedBodega`), KPIs: **Stock bajo mínimo**, **Próximos a vencer**, **Movimientos hoy**, **Ítems activos**; *Acciones rápidas*: **Registrar Salida**, **Registrar Entrada** (solo Bodeguero/Admin: *Solo roles Bodeguero y Administrador pueden registrar entradas.*), **Traspaso bodegas**, **Escanear / DIIO** (código de insumo QR/SKU o ficha de animal por arete); *Actividad reciente* con `MovementTimelineCard`. |
| **Inventario** | `insumos/insumos_screen.dart` | Catálogo con buscador, filtros por categoría, chip *Solo alertas*, filtro por bodega activa, tarjetas con semáforo de stock, insignias *DIIO*, vencimiento y *Resg. Nd*. Acceso admin a gestión. |
| **Ficha de insumo** | `insumos/insumo_detail_screen.dart` | Especificaciones (lote, presentación, vencimiento, bodega, resguardo), botones **Registrar salida**, **Ingresar stock** (solo Bodeguero/Admin), **Traspasar a otra bodega**, y *Últimos movimientos de este insumo*. |
| **Kardex** | `historial/historial_screen.dart` | Historial cronológico agrupado por fecha, filtros y resumen (*N entradas*, *N salidas*, *N trasp.*), registro de movimiento rápido. |
| **Control** | `alertas/control_alertas_screen.dart` | 3 segmentos: **Stock Bajo** (con *Reponer* para Bodeguero/Admin), **Vencimientos** (FEFO) y **Envíos** (cola con contadores Pendientes/Enviados, *Sincronizar ahora*, *Reintentar*, *Descartar*, modo Offline). |
| **Alertas de stock** | `alertas/alertas_stock_screen.dart` | Lista de insumos bajo mínimo filtrable por categoría, con acción *Reponer*. |
| **Movimiento rápido** | `retiros/quick_movement_sheet.dart` (`QuickMovementMode.salida/entrada`) | Hoja inferior por pasos: elegir insumo (o escanear SKU), cantidad con *steppers* e incrementos según unidad, centro de costo, DIIO inline si el insumo lo exige (validado contra el maestro local), y para entradas: proveedor, N.º de guía/factura (obligatorio), bodega destino, lote. **Salida**: `descontarStockLocal` (rechaza *Stock insuficiente…*), crea `EGRESO` `PENDIENTE`, encola y da *feedback* háptico. **Entrada**: `sumarStockLocal` + auditoría local `INGRESO` + `INGRESO` `PENDIENTE` con `documento_referencia`. |
| **Registrar retiro (2 pasos)** | `retiros/registrar_retiro_screen.dart` → `identificar_animal_screen.dart` → `retiro_success_screen.dart` | Paso 1: insumo, cantidad, observación. Si el insumo exige DIIO solo los roles **Sanitario y Administrador** continúan (*Solo roles Sanitario y Administrador pueden retirar fármacos con DIIO.*). Paso 2 *Validación DIIO SAG*: visor de escáner, entrada de 9 dígitos, validación contra el maestro local (el botón *Confirmar retiro sanitario* se habilita solo con DIIO **válido y activo**), muestra el resguardo de leche si aplica. Éxito → comprobante con detalle. |
| **Traspaso** | `retiros/transferencia_bodega_sheet.dart` | Traspaso entre bodegas (actualiza SQLite y encola `TRASPASO` con `bodega_destino` para sincronizar con el servidor, ver 5.2.4). |
| **Ficha de animal** | `animales/ficha_animal_screen.dart` | Consulta por DIIO (ej. `152 034 871`): estado (*Activo/Inactivo/No registrado*), banner **EN RESGUARDO DE LECHE (N d restantes)** con fecha de liberación, historial de insumos sanitarios aplicados y atajo *Registrar tratamiento para este animal*. |
| **Envíos** | `sync/sync_queue_screen.dart` | Cola de sincronización Offline-First (contadores, estado de red, sincronizar, estados *Enviado/Error/Pendiente*). |
| **Mi cuenta** | `perfil/perfil_screen.dart` | Datos del usuario (RUT, rol; modo invitado *MODO INVITADO (DEMO)*), estado de red/sync con botón *Sincronizar*, acceso a *Panel de Administración y Auditoría* (solo `ADMINISTRADOR`) y *Cerrar sesión* (vuelve a `LoginScreen`). |
| **Administración** | `admin/admin_reportes_screen.dart` | Panel exclusivo de Administrador con pestañas **Usuarios**, **Inventario CRUD**, **Bodegas** y **Auditoría**: crear usuario, restablecer PIN, **aprobar/rechazar** solicitudes pendientes (sincronizado vía `resolverAprobacionUsuarioRemota`), nueva bodega, resumen de inventario (*N productos activos*, *N bajo mínimo*) con accesos a *Gestor CRUD* e *Ingresar*; menú de opciones cloud: *Sincronizar cola y catálogo ahora*, *Forzar réplica Railway → Supabase* y reinicio de datos transaccionales (`reset-transacciones?confirm=true`). |
| **Inventario CRUD** | `admin/admin_inventario_crud_screen.dart` | Alta/edición/archivado/restauración de productos (nombre, SKU `Auto si vacío`, categoría, unidad `kg/L/unidades/dosis/sacos/frascos`, presentación, lote, vencimiento, resguardo, bodega, stock mínimo) y **ajuste directo de stock** con motivo. |
| **Ingreso de insumo (admin/bodega)** | `admin/admin_ingreso_insumo_screen.dart` | *Registrar entrada*: proveedor, documento de referencia (Guía/Factura, ej. `GD-2026-0842`), producto (o **crear nuevo producto** en un modal), cantidad, bodega destino, lote, vencimiento (`YYYY-MM-DD` con selector de fecha); valida cantidad > 0 y documento obligatorio. |

**Reglas de rol en la UI** (complementan las del servidor): *Entradas/Reponer* → `ADMINISTRADOR` o `ASISTENTE_BODEGA`; *Retiro con DIIO* → `OPERARIO_SANITARIO` o `ADMINISTRADOR`; *Administración* → solo `ADMINISTRADOR`.

---

## 8. Flujos end-to-end

### 8.1 Autenticación híbrida

```mermaid
sequenceDiagram
    participant U as Usuario
    participant A as AuthService
    participant API as FastAPI
    participant TS as SecureTokenStore
    participant S as SQLite (v9)
    U->>A: RUT + PIN (6 dígitos)
    A->>API: POST /api/v1/auth/login (7 s)
    alt 200 OK
        API-->>A: JWT + refresh + rol
        A->>TS: saveTokens(rut, access, refresh)
        A->>S: upsert usuarios (pin_hash PBKDF2, tokens NULL)
    else 401/403/429
        API-->>A: error → se muestra al usuario
    else Sin red / timeout
        A->>S: busca RUT normalizado (activo=1)
        A->>A: verifyLocalPin (PBKDF2-HMAC-SHA256)
        A->>TS: lee tokens almacenados
    end
    A-->>U: Sesión iniciada → MainNavigationScreen
```

### 8.2 Retiro sanitario con DIIO y FEFO (offline-first)

```mermaid
sequenceDiagram
    participant U as Operario Sanitario
    participant UI as RegistrarRetiro / IdentificarAnimal
    participant DB as DatabaseHelper (SQLite)
    participant SYNC as SyncService
    participant API as FastAPI
    U->>UI: Insumo + cantidad
    UI->>UI: ¿exige DIIO? → rol Sanitario/Admin
    UI->>DB: buscarAnimalPorDiio (maestro local)
    DB-->>UI: animal ACTIVO
    UI->>DB: descontarStockLocal (transacción)
    UI->>DB: encolarTransaccion (EGRESO, PENDIENTE, UUID v4)
    Note over DB: Stock local y Kardex actualizados al instante
    SYNC->>API: POST /sync/batch (cuando hay red)
    API->>API: Idempotencia · RBAC · DIIO CL-XXXXXXXXX · UPDATE atómico
    API-->>SYNC: procesados / rechazados
    SYNC->>DB: SINCRONIZADO o ERROR (permanente si 400/403/404/422)
```

### 8.3 Sincronización batch, Outbox y réplica

```mermaid
sequenceDiagram
    participant M as Móvil
    participant API as FastAPI
    participant PG as PostgreSQL
    participant MG as MongoDB
    participant SB as Supabase
    M->>API: POST /sync/batch (≤100 tx)
    loop por transacción
        API->>PG: movimiento + stock + auditoría + sync_outbox (1 commit)
        API-->>SB: mirror_movimiento_bundle (fire-and-forget)
    end
    API-->>M: procesados[] / rechazados[]
    Note over API,MG: Automático cada OUTBOX_POLL_INTERVAL_SECONDS (lifespan) o POST /sync/outbox/process
    API->>MG: upsert $setOnInsert (id_transaccion_local único)
    API->>PG: sync_outbox → ENVIADO (o PENDIENTE si falla)
```

### 8.4 Ciclo de vida de una transacción local

`PENDIENTE` → (batch OK) → `SINCRONIZADO` · `PENDIENTE` → (rechazo permanente o 5 fallos) → `ERROR` con `intentos = 5` (se detiene el reenvío) → *Reintentar* (vuelve a `PENDIENTE`, `intentos = 0`) o *Descartar* (se elimina). Un evento `ERROR` por producto inexistente se re-encola automáticamente cuando el producto offline se sincroniza y se remapea (`marcarInsumoSincronizadoYRemapear`).

---

## 9. Pruebas y calidad

### 9.1 Backend (`pytest`, `pytest.ini`: `pythonpath = .`, `testpaths = tests`, `asyncio_mode = auto`)

`tests/conftest.py` crea un entorno aislado (`ENV=test`, SQLite `test_agrostock.db`, `JWT_SECRET_KEY` de pruebas, `MONGODB_URI` vacío), siembra la BD una vez por sesión y la elimina al finalizar; fixture `client` con `httpx.AsyncClient(ASGITransport)`.

| Prueba | Verifica |
| :-- | :-- |
| `test_health_check` | `/health` → ok/connected |
| `test_ut01_ingreso_valido_aumenta_stock` | Asistente registra ingreso con guía y el stock sube |
| `test_ut02_egreso_cantidad_no_positiva_rechazado` | Cantidades 0 y −5 → 422, stock intacto |
| `test_ut03_egreso_mayor_al_stock_rechazado` | 400 *Stock insuficiente*, stock intacto |
| `test_ut04_producto_exige_diio…` | Sin DIIO → 400; con `CL-123456789` → 201 y descuenta |
| `test_ut05_idempotencia_doble_envio_mismo_uuid` | Segundo envío → `YA_PROCESADO`, un solo descuento |
| `test_it01_batch_sync_flutter_contract` | Lote con 1 válida y 1 de 999 999 → 1 procesada / 1 rechazada |
| `test_it03_rbac_cuatro_perfiles` | 403 para ingreso de Operario, DIIO de Operario, auditoría de Asistente, usuarios de Sanitario; 200 para Admin |
| `test_sec01_tokens…rotacion` | Sin token, manipulado y expirado → 401; el refresh rota y el antiguo no se puede reusar |
| `test_db01_db02_mongo_outbox…` | Caída de Mongo mantiene `PENDIENTE`; recuperación → `ENVIADO`; documento `schema_version=1` sin PIN/token; sin duplicados |
| `test_supabase_mirror_sync_all` | `sync-supabase` replica ≥4 roles, ≥9 productos, ≥1 auditoría |
| `test_p0_01_batch_sync_no_lanza_500…` | Regresión *MissingGreenlet*: un fallo (404) no rompe el resto del lote |
| `test_p0_02_crear_producto_sku_auto…` | SKU `AUTO` → `INS-XXX`; resolución por SKU con `insumo_id` desfasado |
| `test_p0_03_diio_con_espacios…` | `152 034 871` → `CL-152034871` en GET y POST |
| `test_catalogos_bodegas_y_categorias_disponibles` | ≥7 bodegas y ≥7 categorías |
| `test_traspaso_bodega_asistente_y_rbac_operario` | `TRASPASO` permitido a Asistente/Admin y bloqueado (403) para Operario |
| `test_ajuste_cantidad_cero_permitido_y_egreso_cero_rechazado` | `AJUSTE` a `0` aceptado y `EGRESO` `0` rechazado (422) |
| `test_flujo_registro_pendiente_y_aprobacion_admin` | `register-request` → `PENDIENTE` (403 en login) → `/usuarios/pendientes` → `/aprobar` → login OK |
| `test_admin_reset_transacciones_confirm_y_flag_deshabilitado` | Exige `?confirm=true` (400) y respeta `ALLOW_ADMIN_RESET=false` (403) |
| `test_rate_limit_login_por_ip_devuelve_429_con_retry_after` | Rate limiting por IP responde 429 con `Retry-After` |
| `test_jwt_secret_debil_en_produccion_lanza_runtime_error` | Guardia de `JWT_SECRET_KEY` en `ENV=production` |
| `test_cors_wildcard_desactiva_allow_credentials` | `allow_credentials=False` cuando `CORS_ORIGINS=*` |
| `test_supabase_mirror_redacta_pin_hash` | `serialize_usuario` envía `[REDACTED_IN_MIRROR]` |
| `test_ins_009_sembrado_en_bodega_sanitaria_y_medicamentos` | `INS-009` sembrado en *Bodega Sanitaria y Medicamentos* |
| `test_run_schema_migrations_es_idempotente` | `run_schema_migrations` idempotente y registra `schema_migrations` |

Ejecutar: `.venv\Scripts\pytest.exe` (o `pytest` con el `.venv` activo; 25 pruebas).

### 9.2 Carga (`tests/locustfile.py`, PERF-01 / RNF-02)

`AgroStockFieldUser` (espera 1–3 s): login con `14821903K`/`123456`; tarea ×3 `GET /api/v1/insumos`; tarea ×1 `POST /api/v1/sync/batch` con un `EGRESO` de 0.1 del insumo 1.

```bash
locust -f tests/locustfile.py --host https://function-bun-production-569d7430.up.railway.app --users 20 --spawn-rate 5 --run-time 1m --headless
```

### 9.3 Flutter (`flutter test`)

- `test/sync_transaction_test.dart` — **UT-06**: `SyncTransactionModel` genera UUID v4 estable y payload válido; `InsumoModel` parsea flags DIIO; semáforo de 3 niveles y alertas FEFO; smoke tests de `MovementTimelineCard` y `AgroEmptyState`.
- `test/responsive_audit_test.dart` — **P2-01..P2-05**: `formatBodegaShort`; `LoginScreen` sin *overflow* y teclas ≥ 48 dp en varios viewports con `textScale 1.2`; `RetiroSuccessScreen` y `MovementTimelineCard` sin *overflow*.
- Análisis estático: `flutter analyze` (0 errores/advertencias según el informe de ejecución), con `analysis_options.yaml` y `flutter_lints`.

---

## 10. Despliegue y operación

### 10.1 Backend en Railway

| Archivo | Contenido |
| :-- | :-- |
| `railway.json` | Builder `NIXPACKS`; `startCommand: uvicorn main:app --host 0.0.0.0 --port $PORT`; `healthcheckPath: /health` (timeout 60 s); reinicio `ON_FAILURE` (máx. 5) |
| `nixpacks.toml` | `providers = ["python"]` (fuerza Python porque `pubspec.yaml` en la raíz haría que Nixpacks detecte Dart) |
| `Procfile` | `web: uvicorn main:app --host 0.0.0.0 --port ${PORT:-8000}` (`Procfile.txt` contiene una variante sin valor por defecto) |
| `runtime.txt` | `python-3.11.9` |
| `requirements.txt` | `fastapi==0.165.0`, `uvicorn[standard]==0.54.0`, `sqlalchemy[asyncio]==2.1.9`, `asyncpg==0.32.0`, `aiosqlite==0.22.1`, `pydantic==2.14.3`, `python-dotenv==1.2.4`, `argon2-cffi==25.1.0`, `PyJWT==2.15.1`, `pymongo==4.20.0`, `pytest==9.2.0`, `httpx==0.28.1`, `pytest-asyncio==1.5.0` |

Configurar en Railway: `ENV=production`, `DATABASE_URL` (PostgreSQL), `JWT_SECRET_KEY` (**obligatorio ≥32 caracteres y sin prefijo `dev-`**), `CORS_ORIGINS` (orígenes explícitos), y opcionalmente `SEED_DEMO_USERS`, `ALLOW_ADMIN_RESET`, `RATE_LIMIT_ENABLED`, `OUTBOX_POLL_INTERVAL_SECONDS`, `MONGODB_URI`/`MONGODB_DB`, `SUPABASE_URL`/`SUPABASE_SECRET_KEY`.

### 10.2 Ejecución local del backend

```powershell
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env      # ajustar JWT_SECRET_KEY y, si se desea, DATABASE_URL/MONGODB/SUPABASE
uvicorn main:app --reload   # http://127.0.0.1:8000  (docs en /docs)
```

Con la configuración por defecto se usa SQLite (`agrostock_dev.db`), se crean las tablas y se siembran los datos automáticamente.

### 10.3 Ejecución y compilación de la app

```powershell
flutter pub get
flutter analyze
flutter test
flutter run                      # emulador/dispositivo
flutter build apk --release      # build\app\outputs\flutter-apk\app-release.apk
```

Para apuntar a otro backend se debe editar `ApiConstants.baseUrl`. Para firmar el APK de producción se debe crear `android/key.properties` (`keyAlias`, `keyPassword`, `storeFile`, `storePassword`); sin él se usa firma de depuración.

El archivo `INFORME_DETALLADO_EJECUCION.md` documenta la ejecución real en Windows 11 (Android Studio, Android SDK 36, Flutter 3.50 stable, JDK 17, AVD `Pixel_5`): APK release de ~49.3 MB, pruebas unitarias 2/2 y validación en emulador contra el backend de Railway.

---

## 11. Documentación y activos auxiliares

| Recurso | Contenido |
| :-- | :-- |
| `docs/DIAGRAMAS_UML_AGROSTOCK.md` | Diagramas de clases (backend y Flutter), secuencias (autenticación híbrida, retiro DIIO/FEFO, sync batch + outbox + Supabase, ingreso/CRUD/aprobaciones), casos de uso con matriz RBAC e interacción del sistema (en Mermaid) |
| `docs/DIAGRAMAS_4MAS1_KRUCHTEN.md` | Modelo 4+1: comunicación, componentes, paquetes, actividad y despliegue |
| `docs/diagramas_png/` | 14 diagramas PNG de alta resolución (01 clases backend … 14 despliegue) y su `README.md` con índice |
| `docs/ANDROID_STUDIO_PROMPT.md` | Prompt para provisionar, compilar y probar la app Flutter en Android Studio |
| `INFORME_DETALLADO_EJECUCION.md` | Informe técnico de la ejecución (instalación de Flutter, SDK, compilación APK, pruebas) |
| `postman/AgroStock_API.postman_collection.json` | Colección Postman |
| `assets/images/logo_agrostock.png` | Logo de la app |

---

## 12. Observaciones, divergencias y riesgos detectados

> **Estado actual: todas las observaciones, divergencias y riesgos detectados fueron resueltos.** A continuación se documenta cada hallazgo original junto con su implementación exacta en el código vigente.

### Divergencias entre esquemas (resueltas)

1. **DDL SQL vs ORM — Resuelto**:
   - `backend/models.py` ahora usa `Numeric(14, 3, asdecimal=False)` para `producto.stock_actual`, `producto.stock_minimo` y `movimiento.cantidad`, añade `usuario.estado_aprobacion` y `movimiento.id_bodega_destino`, incluye `'TRASPASO'` en `tipo_operacion` y admite `cantidad >= 0` para `'AJUSTE'`.
   - `sql/schema_postgres.sql` fue alineado con el ORM: incluye `estado_aprobacion`, `id_bodega_destino`, `'TRASPASO'`, `AJUSTE` con `cantidad >= 0`, `estado_sincronizacion DEFAULT 'PROCESADO'` y la tabla `schema_migrations`.
2. **DIIO y RUT — Resuelto / Estandarizado**:
   - DIIO se normaliza en `SyncTransactionModel.toApiPayload()` y `backend/security.py → normalize_diio()` al formato canónico `CL-XXXXXXXXX`.
   - RUT se normaliza en ambos lados (`AuthService.normalizeRut` / `backend/security.py → normalize_rut`); además, la migración SQLite v9 (`_migrateUsuariosV9`) deduplica filas con el mismo RUT normalizado.
3. **Bodega de `INS-009` — Resuelto**:
   - `backend/seed.py` ubica ahora `INS-009` en `Bodega Sanitaria y Medicamentos`, coincidiendo con el seed local del móvil, y la reconciliación de catálogo usa `codigo_sku` (`INS-009`) más traspasos con `id_bodega_destino`.
4. **`TRASPASO` sincronizable — Resuelto**:
   - SQLite v9 añade `sync_queue.bodega_destino` y encola los traspasos con `sync_status = 'PENDIENTE'` y `server_id = null` (`SyncTransactionModel` incluye `bodega_destino` en `toApiPayload()`).
   - El backend (`MovimientoItemIn`, `movimiento` y `procesar_movimiento_transaccional`) acepta `TRASPASO`, valida permiso `Permission.TRASPASO_BODEGA`, resuelve `id_bodega_destino` (por ID o nombre), actualiza `producto.id_bodega` atómicamente y registra auditoría `MOVIMIENTO_TRASPASO`.
5. **`AJUSTE` a `0` — Resuelto**:
   - Tanto `DatabaseHelper.ajustarStockDirectoLocal` (`if (encolarSync && nuevoStock >= 0)`) como `MovimientoItemIn._validar_cantidad_segun_tipo` y el `CheckConstraint` `ck_movimiento_cantidad_pos` permiten `AJUSTE` con `cantidad = 0`, fijando el stock absoluto en `0` de forma consistente.
6. **`database.py` de la raíz — Resuelto**:
   - Reemplazado por un re-export limpio de `backend.database` (`Base`, `get_engine`, `get_session_maker`, `get_db`) sin crear engines propios, sin `echo=True` y sin requerir `.env`.

### Seguridad (resuelta)

- **Guardia de `JWT_SECRET_KEY` en producción (`backend/config.py`)**: si `ENV == "production"` y la clave falta, empieza con `"dev-"` o tiene `< 32` caracteres, la API lanza `RuntimeError` al iniciar.
- **Seed de usuarios demo controlado (`backend/config.py`, `backend/seed.py`)**: gobernado por `SEED_DEMO_USERS` (activo por defecto en `development`/`test`, desactivado en `production` salvo override explícito).
- **Eliminación de credenciales demo embebidas offline (`lib/services/auth_service.dart`)**: se removió la etapa de contingencia con los 4 RUT demo y PIN `123456`; el login offline solo autentica usuarios presentes en SQLite con hash válido.
- **PIN local criptográfico (`lib/services/auth_service.dart`, `lib/core/database/database_helper.dart`)**: reemplazado el hash no criptográfico y el PIN en claro por **PBKDF2-HMAC-SHA256** (`pbkdf2_sha256$10000$<saltHex>$<hashHex>`, salt aleatorio de 16 bytes, comparación en tiempo constante). La migración v9 convierte cualquier PIN de 6 dígitos en claro existente en SQLite.
- **Tokens fuera de SQLite (`lib/services/secure_token_store.dart`, `database_helper.dart` v9)**: JWT y refresh tokens se guardan en `SecureTokenStore` (`FlutterSecureStorage` / `EncryptedSharedPreferences` en Android Keystore / iOS Keychain, con fallback en memoria para tests). La migración v9 limpia `usuarios.token` y `usuarios.refresh_token` a `NULL`.
- **CORS seguro (`backend/app.py`)**: `allow_credentials = "*" not in settings.CORS_ORIGINS`, evitando combinar `*` con credenciales habilitadas.
- **Redacción de `pin_hash` en Supabase (`backend/supabase_mirror.py`)**: `serialize_usuario()` reemplaza el hash Argon2id por `"[REDACTED_IN_MIRROR]"`.
- **Registro y aprobación remotos (`backend/routers/auth.py`, `backend/routers/admin.py`, `lib/services/sync_service.dart`)**: implementados `POST /api/v1/auth/register-request` (crea cuenta `PENDIENTE` inactiva), `GET /api/v1/admin/usuarios/pendientes` y `POST /api/v1/admin/usuarios/{id_usuario}/aprobar`, con verificación de `estado_aprobacion == 'APROBADO'` en `login`.
- **Protección de reset transaccional (`backend/routers/admin.py`, `backend/security.py`)**: `POST /api/v1/admin/reset-transacciones?confirm=true` exige el permiso dedicado `Permission.RESET_SISTEMA`, la bandera `ALLOW_ADMIN_RESET=true` (por defecto `false` en producción) y confirmación explícita `?confirm=true`.
- **Rate limiting por IP (`backend/rate_limit.py`, `backend/routers/auth.py`)**: `SlidingWindowRateLimiter` en memoria (controlado por `RATE_LIMIT_ENABLED`, activo por defecto salvo `ENV=test`) aplicado a `/login` (20/60s), `/register-request` (10/300s) y `/refresh` (30/60s), devolviendo `429` con `Retry-After`.

### Operación (resuelta)

- **Migraciones incrementales (`backend/migrations.py`)**: `run_schema_migrations(engine)` ejecutado en `init_db_and_seed()` crea `schema_migrations` y añade columnas faltantes de forma idempotente en PostgreSQL y SQLite.
- **Worker periódico del Outbox (`backend/app.py`)**: `_outbox_worker` en `lifespan` publica automáticamente los eventos `PENDIENTE`/`ERROR` hacia MongoDB cada `OUTBOX_POLL_INTERVAL_SECONDS` (60 s por defecto) cuando `MONGODB_URI` está definido y `ENV != "test"`.
- **Visibilidad y resiliencia de réplica Supabase (`backend/supabase_mirror.py`, `backend/routers/movimientos.py`)**: `supabase_upsert` reintenta hasta 3 veces con backoff exponencial ante errores de red/5xx y expone contadores `{"ok", "fallos", "reintentos"}` en `GET /api/v1/sync/status`.
- **Documentación raíz (`README.md`, `.env.example`)**: `README.md` reemplazado por documentación técnica completa del proyecto y `.env.example` actualizado con todas las variables vigentes.

---

## 13. Glosario

| Término | Significado |
| :-- | :-- |
| **DIIO** | Dispositivo de Identificación Individual Oficial — arete de trazabilidad bovina del SAG (Chile), 9 dígitos |
| **SAG** | Servicio Agrícola y Ganadero (Chile) |
| **FEFO** | *First Expired, First Out*: se despacha primero lo que vence antes |
| **Kardex** | Registro cronológico de movimientos de inventario |
| **Resguardo de leche** | Días tras un tratamiento durante los cuales la leche del animal no puede comercializarse |
| **Offline-First** | Diseño donde la app funciona sin red y sincroniza después |
| **Idempotencia** | Reenviar la misma transacción no duplica sus efectos |
| **Outbox** | Patrón que guarda el evento en la misma transacción que el cambio y lo publica después |
| **RBAC** | Control de acceso basado en roles |
| **RUT** | Rol Único Tributario (identificador chileno) |
| **CIP** | *Cleaning In Place*: limpieza en circuito cerrado de equipos de ordeña |
| **SKU** | Código de producto (`INS-001`, `HIG-0010`…) |
