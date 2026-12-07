# Modelo de Vistas 4+1 de Kruchten — Diagramas Complementarios (AgroStock-APP)

> [!NOTE]
> Este documento completa todas las vistas del **Modelo de Vistas 4+1 de Kruchten** para **AgroStock-APP**, agregando los **5 diagramas complementarios** (`10` a `14`) junto con los entregados en [DIAGRAMAS_UML_AGROSTOCK.md](./DIAGRAMAS_UML_AGROSTOCK.md) (`01` a `09`). Todos los PNG en alta resolución están almacenados en [`./diagramas_png/`](./diagramas_png/).

## Mapa Completo del Modelo 4+1

| Vista (Kruchten 4+1) | Audiencia / Enfoque | Diagrama | PNG Alta Resolución |
| :--- | :--- | :--- | :--- |
| **Vista Lógica** | Usuario Final · Funcionalidad | Diagrama de Clases (Backend y Flutter) | [`01_diagrama_clases_backend.png`](./diagramas_png/01_diagrama_clases_backend.png), [`02_diagrama_clases_frontend_flutter.png`](./diagramas_png/02_diagrama_clases_frontend_flutter.png) |
| **Vista Lógica** | Usuario Final · Funcionalidad | **Diagrama de Comunicación** | [`10_diagrama_comunicacion.png`](./diagramas_png/10_diagrama_comunicacion.png) |
| **Vista Lógica** | Usuario Final · Funcionalidad | Diagramas de Secuencia (4 flujos clave) | [`03`](./diagramas_png/03_diagrama_secuencia_autenticacion.png), [`04`](./diagramas_png/04_diagrama_secuencia_retiro_diio.png), [`05`](./diagramas_png/05_diagrama_secuencia_sync_batch.png), [`06`](./diagramas_png/06_diagrama_secuencia_ingreso_admin.png) |
| **+1 Vista de Escenarios** | Todos los stakeholders | Diagrama de Casos de Uso | [`07_diagrama_casos_de_uso.png`](./diagramas_png/07_diagrama_casos_de_uso.png) |
| **Vista de Desarrollo** *(Gestión del software)* | Programadores | **Diagrama de Componentes** | [`11_diagrama_componentes.png`](./diagramas_png/11_diagrama_componentes.png) |
| **Vista de Desarrollo** *(Gestión del software)* | Programadores | **Diagrama de Paquetes** | [`12_diagrama_paquetes.png`](./diagramas_png/12_diagrama_paquetes.png) |
| **Vista de Procesos** | Integradores · Rendimiento y Escalabilidad | **Diagrama de Actividad** | [`13_diagrama_actividad.png`](./diagramas_png/13_diagrama_actividad.png) |
| **Vista Física** | Ingenieros de Sistemas · Topología | **Diagrama de Despliegue** | [`14_diagrama_despliegue.png`](./diagramas_png/14_diagrama_despliegue.png) |
| **Interacción del Sistema** *(Complemento)* | Arquitectura y Estados | Arquitectura Multicapa y Ciclo de Vida | [`08_interaccion_sistema_arquitectura.png`](./diagramas_png/08_interaccion_sistema_arquitectura.png), [`09_interaccion_ciclo_vida_transaccion.png`](./diagramas_png/09_interaccion_ciclo_vida_transaccion.png) |

---

## 1. Vista Lógica — Diagrama de Comunicación

Muestra la colaboración estructural entre objetos del sistema con numeración jerárquica UML de mensajes (`1`, `1.1`, `1.2`, `2`, `2.1`, `3`, `3.1`, `4`) para el escenario integral: **retiro sanitario con DIIO en terreno, almacenamiento offline y sincronización cloud idempotente**.

PNG alta resolución (`7752 × 5224 px`): [`10_diagrama_comunicacion.png`](./diagramas_png/10_diagrama_comunicacion.png)

```mermaid
flowchart TB
    OP(("«actor» :OperarioSanitario"))
    UI["«boundary» :QuickMovementSheet"]
    NET["«boundary» :ConnectivityListener"]
    SYNC["«control» :SyncService"]
    AUTH["«control» :AuthService"]
    DB["«entity» :DatabaseHelper (SQLite)"]
    BUS["«control» :AgroDataBus"]
    API["«boundary» :FastAPI_MovimientosRouter"]
    SVC["«control» :MovimientoService"]
    PG[("«entity» :PostgreSQL")]
    SB["«boundary» :SupabaseMirror"]
    MONGO["«boundary» :MongoOutbox"]

    OP -->|"1: registrarSalidaDIIO(insumo, qty, diio)"| UI
    UI -->|"1.1: validarRolSanitario()"| AUTH
    UI -->|"1.2: buscarAnimal(diio) · 1.3: descontarStock() · 1.4: encolarTx(uuid_v4)"| DB
    DB -->|"1.5: notifyDataChanged() y contadores"| BUS
    BUS -->|"1.6: refrescarBadgesYKPIs()"| UI

    NET -->|"2: onConnectivityChanged(ONLINE)"| SYNC
    SYNC -->|"2.1: getPendientes() · 3.5: marcarSincronizada() + mergeCatalogo()"| DB
    SYNC -->|"2.2: obtenerBearerJWT() / refreshSession()"| AUTH
    SYNC <-->|"2.3: POST /api/v1/sync/batch · 3.4: HTTP 200 (procesados, rechazados)"| API

    API -->|"3: procesar_movimiento_transaccional(tx)"| SVC
    SVC -->|"3.1: validarIdempotenciaYRBAC() · 3.2: UPDATE stock + INSERT mov/audit/outbox"| PG
    SVC -.->|"3.3: fire_and_forget mirror_movimiento_bundle()"| SB

    API -.->|"4: process_outbox_pending()"| MONGO
    MONGO -->|"4.1: leer PENDIENTE y marcar ENVIADO"| PG
```

---

## 2. Vista de Desarrollo (Programadores) — Diagrama de Componentes

Representa los componentes de software compilables/desplegables de AgroStock-APP, sus estereotipos `«component»`, las interfaces provistas/requeridas y las librerías críticas declaradas en [`pubspec.yaml`](../pubspec.yaml) y [`requirements.txt`](../requirements.txt).

PNG alta resolución (`10965 × 7212 px`): [`11_diagrama_componentes.png`](./diagramas_png/11_diagrama_componentes.png)

```mermaid
flowchart TB
    subgraph ClientApp["«subsystem» Cliente Móvil Flutter (agrostock_app 1.0.0+1)"]
        direction TB

        subgraph UIComps["Componentes de Interfaz"]
            direction LR
            C_UIAuth["«component» Módulo Auth & Perfil"]
            C_UIOps["«component» Módulo Terreno (Dashboard, Retiros, DIIO, FEFO)"]
            C_UIAdm["«component» Módulo Admin & Control Alertas"]
        end

        subgraph CoreComps["Componentes de Lógica y Persistencia Móvil"]
            direction LR
            C_Bus["«component» AgroDataBus (ValueNotifier)"]
            C_Auth["«component» AuthService (JWT + Hash PIN)"]
            C_Sync["«component» SyncService (http ^1.2.0 + uuid ^4.3.3)"]
            C_Conn["«component» Monitor Conectividad (connectivity_plus ^6.1.0)"]
            C_SQLite["«component» DatabaseHelper (sqflite ^2.3.0 / SQLite v8)"]
        end

        C_UIAuth --> C_Auth
        C_UIOps --> C_SQLite
        C_UIOps --> C_Bus
        C_UIAdm --> C_SQLite
        C_UIAdm --> C_Sync
        C_Conn --> C_Sync
        C_Sync --> C_Auth
        C_Sync --> C_SQLite
        C_Auth --> C_SQLite
        C_SQLite --> C_Bus
    end

    I_REST(("«interface» API REST HTTPS/JSON (/api/v1)"))

    subgraph ServerApp["«subsystem» Backend FastAPI (AgroStock API v2.0.0)"]
        direction TB

        subgraph ApiComps["Componentes de Entrada y Seguridad"]
            direction LR
            C_Gateway["«component» FastAPI App + CORS + Uvicorn 0.54"]
            C_Schemas["«component» Validación Esquemas (Pydantic 2.14)"]
            C_Sec["«component» Seguridad RBAC (Argon2id + PyJWT 2.15)"]
        end

        subgraph BizComps["Componentes de Dominio y Replicación"]
            direction LR
            C_Routers["«component» Routers REST (auth, insumos, movimientos, admin)"]
            C_MovSvc["«component» MovimientoService (ACID + Idempotencia)"]
            C_ORM["«component» Capa Persistencia (SQLAlchemy 2.1 Async + asyncpg)"]
            C_Mirror["«component» SupabaseMirror (httpx 0.28 Async)"]
            C_Outbox["«component» MongoOutbox (PyMongo 4.20)"]
        end

        C_Gateway --> C_Routers
        C_Routers --> C_Schemas
        C_Routers --> C_Sec
        C_Routers --> C_MovSvc
        C_Routers --> C_ORM
        C_MovSvc --> C_ORM
        C_MovSvc --> C_Mirror
        C_Routers --> C_Outbox
        C_Outbox --> C_ORM
    end

    subgraph ExternalComps["«subsystem» Motores de Persistencia Cloud"]
        direction LR
        I_PG(("«interface» PostgreSQL Wire"))
        I_SB(("«interface» PostgREST API"))
        I_MG(("«interface» Mongo Wire"))
        D_PG[("«component» PostgreSQL Railway")]
        D_SB[("«component» Supabase Mirror")]
        D_MG[("«component» MongoDB Atlas")]

        I_PG --> D_PG
        I_SB --> D_SB
        I_MG --> D_MG
    end

    C_Auth -->|"«use»"| I_REST
    C_Sync -->|"«use»"| I_REST
    I_REST --> C_Gateway
    C_ORM -->|"«use»"| I_PG
    C_Mirror -->|"«use»"| I_SB
    C_Outbox -->|"«use»"| I_MG
```

---

## 3. Vista de Desarrollo (Programadores) — Diagrama de Paquetes

Refleja la organización modular real del código fuente en carpetas/paquetes del repositorio `AgroStock-APP` y sus relaciones de importación (`«import»`).

PNG alta resolución (`12054 × 9030 px`): [`12_diagrama_paquetes.png`](./diagramas_png/12_diagrama_paquetes.png)

```mermaid
flowchart TB
    subgraph Repo["«package» AgroStock-APP (Repositorio Full-Stack)"]
        direction TB

        subgraph FlutterPkg["«package» lib (Aplicación Flutter / Dart)"]
            direction TB
            P_Main["«package» main.dart (Entrypoint)"]

            subgraph ScreensPkg["«package» lib.screens"]
                direction LR
                P_SAuth["«package» auth"]
                P_SHome["«package» home"]
                P_SIns["«package» insumos"]
                P_SRet["«package» retiros"]
                P_SAnim["«package» animales"]
                P_SAlert["«package» alertas y sync"]
                P_SHist["«package» historial y perfil"]
                P_SAdm["«package» admin"]
            end

            subgraph AppLogicPkg["«package» Servicios, Modelos y Core"]
                direction LR
                P_Svc["«package» lib.services (auth_service, sync_service)"]
                P_Mod["«package» lib.models (user, insumo, sync_transaction)"]
                P_CoreDB["«package» lib.core.database y state"]
                P_CoreUI["«package» lib.core.widgets, theme y constants"]
            end

            P_Main -.->|"«import»"| P_SAuth
            P_Main -.->|"«import»"| P_CoreDB
            P_Main -.->|"«import»"| P_CoreUI
            ScreensPkg -.->|"«import»"| P_Svc
            ScreensPkg -.->|"«import»"| P_Mod
            ScreensPkg -.->|"«import»"| P_CoreDB
            ScreensPkg -.->|"«import»"| P_CoreUI
            P_Svc -.->|"«import»"| P_Mod
            P_Svc -.->|"«import»"| P_CoreDB
            P_CoreDB -.->|"«import»"| P_Mod
        end

        subgraph BackendPkg["«package» backend (API FastAPI / Python)"]
            direction TB
            P_BApp["«package» backend.app y main.py"]
            P_BRouters["«package» backend.routers (auth, insumos, movimientos, admin)"]
            P_BSvc["«package» backend.services (movimiento_service)"]
            P_BCore["«package» backend.core (models, schemas, security, database, config, seed)"]
            P_BInteg["«package» backend.integrators (supabase_mirror, mongo_outbox)"]

            P_BApp -.->|"«import»"| P_BRouters
            P_BApp -.->|"«import»"| P_BCore
            P_BRouters -.->|"«import»"| P_BSvc
            P_BRouters -.->|"«import»"| P_BCore
            P_BRouters -.->|"«import»"| P_BInteg
            P_BSvc -.->|"«import»"| P_BCore
            P_BSvc -.->|"«import»"| P_BInteg
            P_BInteg -.->|"«import»"| P_BCore
        end

        subgraph SupportPkg["«package» Infraestructura, BD y QA"]
            direction LR
            P_SQL["«package» sql (schema_postgres.sql)"]
            P_TestF["«package» test (Flutter Unit & Responsive Tests)"]
            P_TestB["«package» tests (Pytest E2E + Locustfile)"]
            P_Deploy["«package» deploy (railway.json, nixpacks.toml, Procfile)"]
        end

        P_TestF -.->|"«test»"| FlutterPkg
        P_TestB -.->|"«test»"| BackendPkg
        P_Deploy -.->|"«build»"| P_BApp
        P_BCore -.->|"«mirror»"| P_SQL
    end
```

---

## 4. Vista de Procesos (Integradores / Rendimiento y Escalabilidad) — Diagrama de Actividad

Modela el flujo concurrente y resiliente de extremo a extremo (con decisiones de negocio, manejo de fallos, reintentos y ejecución paralela *fork/join* en servidor) para operaciones de inventario *Offline-First*.

PNG alta resolución (`3174 × 10870 px`): [`13_diagrama_actividad.png`](./diagramas_png/13_diagrama_actividad.png)

```mermaid
flowchart TD
    Start(("Inicio")) --> A1["Operario selecciona insumo o escanea SKU"]
    A1 --> A2["Ingresa cantidad y tipo (EGRESO, INGRESO o AJUSTE)"]
    A2 --> D1{"¿Insumo exige trazabilidad DIIO y es EGRESO?"}

    D1 -->|"Sí"| A3["Validar rol SANITARIO o ADMIN y arete DIIO activo en SQLite"]
    A3 --> D2{"¿Rol autorizado y animal ACTIVO?"}
    D2 -->|"No"| E1["Bloquear operación y notificar en UI"] --> EndErr((("Fin rechazado")))
    D2 -->|"Sí"| D3{"¿Stock local >= cantidad?"}

    D1 -->|"No"| D3
    D3 -->|"No"| E2["Impedir stock negativo y mostrar alerta"] --> EndErr
    D3 -->|"Sí"| A4["Actualizar stock local en transacción SQLite"]
    A4 --> A5["Generar UUID v4 e insertar en sync_queue (PENDIENTE)"]
    A5 --> A6["Actualizar AgroDataBus (KPIs, FEFO, resguardo leche)"]

    A6 --> D4{"¿Dispositivo tiene conectividad y JWT activo?"}
    D4 -->|"No (Modo Offline)"| W1["Operación segura en SQLite esperando reconexión"]
    W1 -->|"Evento connectivity_plus ONLINE"| A7
    D4 -->|"Sí"| A7["Sincronizar productos offline (synced=0) y enviar POST /api/v1/sync/batch"]

    A7 --> D5{"¿HTTP 401 Token expirado?"}
    D5 -->|"Sí"| A8["POST /api/v1/auth/refresh (rotar Refresh Token) y reintentar lote"]
    A8 --> A9
    D5 -->|"No"| A9["Backend itera cada transacción con aislamiento por ítem"]

    A9 --> D6{"¿id_transaccion_local ya existe en PostgreSQL?"}
    D6 -->|"Sí (Idempotencia)"| A10["Retornar YA_PROCESADO sin alterar stock"]
    D6 -->|"No"| D7{"¿RBAC servidor, DIIO y stock >= cantidad válidos?"}

    D7 -->|"No"| A11["ROLLBACK ítem y agregar a rechazados[] (HTTP 4xx)"]
    A11 --> A12["SQLite marca ERROR permanente (intentos = 5) para revisión"]
    A12 --> EndOk((("Fin ciclo")))

    D7 -->|"Sí"| A13["UPDATE atómico stock + INSERT movimiento, auditoría y sync_outbox + COMMIT"]
    A13 --> Fork1["=== Fork: Ejecución Paralela ==="]

    Fork1 --> P1["Responder HTTP 200 procesados[] al móvil"]
    Fork1 --> P2["Fire-and-forget: Upsert espejo en Supabase PostgREST"]
    Fork1 --> P3["Outbox PENDIENTE listo para drenaje a MongoDB Atlas"]

    P1 --> A14["SQLite marca SINCRONIZADO y refresca catálogo preservando deltas"]
    A10 --> A14
    A14 --> Join1["=== Join: Consolidación ==="]
    P2 --> Join1
    P3 --> Join1
    Join1 --> EndOk
```

---

## 5. Vista Física (Ingenieros de Sistemas / Topología) — Diagrama de Despliegue

Muestra la topología física real de ejecución en producción de **AgroStock-APP**, sus nodos de hardware/cloud (`«device»`, `«cloud»`, `«executionEnvironment»`), artefactos reales y protocolos de red.

PNG alta resolución (`7052 × 6364 px`): [`14_diagrama_despliegue.png`](./diagramas_png/14_diagrama_despliegue.png)

```mermaid
flowchart TB
    subgraph NodeMobile["«device» Smartphone / Tablet Android en Terreno (API 21 a 36)"]
        direction TB
        subgraph EnvAndroid["«executionEnvironment» Android OS + Flutter Engine 3.50 (Dart 3.14)"]
            direction LR
            ArtAPK["«artifact» app-release.apk (49.3 MB · Permisos INTERNET y ACCESS_NETWORK_STATE)"]
            ArtSQLite[("«database» SQLite v8 Embebida (agrostock_offline.db)")]
            ArtAPK <-->|"sqflite FFI / SQL local"| ArtSQLite
        end
    end

    subgraph NodeRailway["«cloud» Railway Cloud Platform (Producción PaaS)"]
        direction TB
        subgraph EnvNix["«executionEnvironment» Contenedor Nixpacks (Python 3.11.9 · Restart ON_FAILURE x5)"]
            direction TB
            ArtUvi["«artifact» Uvicorn ASGI 0.54 + FastAPI 0.165 (main:app · Healthcheck GET /health)"]
            ArtWorkers["«artifact» Tareas Async (SupabaseMirror httpx + MongoOutbox PyMongo)"]
            ArtUvi --> ArtWorkers
        end
        subgraph EnvPG["«executionEnvironment» PostgreSQL"]
            DB_PG[("«database» PostgreSQL Railway (Fuente de Verdad ACID · 11 tablas)")]
        end
        ArtUvi <-->|"TCP + TLS · SQLAlchemy Async / asyncpg 0.32"| DB_PG
    end

    subgraph NodeSupabase["«cloud» Supabase Cloud (Réplica Espejo)"]
        direction TB
        subgraph EnvSB["«executionEnvironment» PostgREST API Gateway (/rest/v1/*)"]
            DB_SB[("«database» PostgreSQL Mirror (Upsert idempotente on_conflict)")]
        end
    end

    subgraph NodeMongo["«cloud» MongoDB Atlas (Auditoría Documental)"]
        direction TB
        subgraph EnvMongo["«executionEnvironment» Cluster Gestionado MongoDB"]
            DB_MG[("«database» agrostock_auditoria · Colección sync_events (Índice único id_transaccion_local)")]
        end
    end

    ArtAPK <-->|"HTTPS / TLS 1.3 · JSON + Bearer JWT HS256 (function-bun-production-569d7430.up.railway.app)"| ArtUvi
    ArtWorkers -->|"HTTPS / TLS 1.3 · PostgREST API Key (Fire-and-forget)"| EnvSB
    ArtWorkers -->|"TLS · MongoDB Wire Protocol (PyMongo 4.20 · $setOnInsert)"| EnvMongo
```
