# AgroStock

**Sistema de Control de Bodega e Inventarios Offline-First para Agrícola Moncopulli** (predio lechero, Puyehue, Chile).

AgroStock permite registrar **ingresos, egresos, traspasos entre bodegas y ajustes de inventario** en terreno incluso sin conectividad, manteniendo la integridad de stock, la trazabilidad sanitaria bovina (**DIIO / SAG**), el control de vencimientos (**FEFO**), el **resguardo de leche** y la auditoría distribuida.

---

## Capacidades principales

- **Arquitectura Offline-First (Android / Flutter + SQLite v9)**: operaciones inmediatas sobre `agrostock_offline.db` con cola idempotente (`UUID v4`) en `sync_queue`, reconciliación de productos creados sin red y reintentos controlados.
- **Autenticación híbrida y seguridad reforzada**:
  - Servidor: PINs con **Argon2id**, **JWT (HS256)** de acceso (15 min) y **refresh tokens con rotación** almacenados como hash SHA-256, bloqueo tras 5 intentos fallidos y **rate limiting por IP** (`backend/rate_limit.py`).
  - Móvil: tokens almacenados en **Keystore / Keychain** (`SecureTokenStore` con `flutter_secure_storage`) y verificación offline mediante **PBKDF2-HMAC-SHA256** (`10 000` iteraciones, salt aleatorio de 16 bytes), sin credenciales demo embebidas ni tokens en texto plano en SQLite.
- **Control de acceso basado en roles (RBAC)** verificado en servidor (`ADMINISTRADOR`, `ASISTENTE_BODEGA`, `OPERARIO`, `OPERARIO_SANITARIO`), más flujo remoto de solicitud y aprobación de cuentas (`/api/v1/auth/register-request` y `/api/v1/admin/usuarios/{id}/aprobar`).
- **Trazabilidad sanitaria DIIO / SAG y FEFO**: validación de aretes `CL-XXXXXXXXX`, cálculo offline de días de resguardo de leche y semáforo de stock mínimo/vencimiento.
- **Transactional Outbox y réplica cloud**:
  - Eventos documentales en `sync_outbox` publicados a **MongoDB Atlas** (`sync_events`) mediante worker periódico en `lifespan` y endpoint manual.
  - Réplica espejo hacia **Supabase (PostgREST)** con reintentos/backoff, métricas en `/api/v1/sync/status` y redacción de `pin_hash` (`[REDACTED_IN_MIRROR]`).

---

## Arquitectura

```text
+-----------------------------------+        HTTPS + Bearer JWT        +------------------------------------+
| App Móvil Flutter (Android)       | <------------------------------> | Backend FastAPI (Railway)          |
| - UI / AgroDataBus (ValueNotifier)|                                  | - Auth · Insumos · Movimientos     |
| - AuthService (PBKDF2-SHA256)     |                                  | - Admin · RBAC · Rate Limiter      |
| - SecureTokenStore (Keystore)     |                                  | - SQLAlchemy Async + migrations.py |
| - SyncService (batch & catálogo)  |                                  +----+-----------------+-------------+
| - SQLite agrostock_offline.db v9  |                                       |                 |
+-----------------------------------+                                       v                 v
                                                                 +----------------+  +--------------------+
                                                                 | PostgreSQL     |  | MongoDB Atlas      |
                                                                 | (Fuente verdad)|  | (sync_events)      |
                                                                 +-------+--------+  +--------------------+
                                                                         |
                                                                         v (réplica REST)
                                                                 +----------------+
                                                                 | Supabase       |
                                                                 | (PostgREST)    |
                                                                 +----------------+
```

### Estructura del repositorio

- `backend/` — API FastAPI (`app.py`, `config.py`, `database.py`, `migrations.py`, `models.py`, `schemas.py`, `security.py`, `rate_limit.py`, `seed.py`, `mongo_outbox.py`, `supabase_mirror.py`, `routers/`, `services/`).
- `lib/` — Aplicación móvil Flutter (`main.dart`, `core/`, `models/`, `services/`, `screens/`).
- `sql/schema_postgres.sql` — Esquema DDL de referencia PostgreSQL alineado con el ORM.
- `tests/` — Suite de pruebas backend con `pytest` y prueba de carga con `locustfile.py`.
- `test/` — Pruebas unitarias, responsivas y de widgets en Flutter.
- `postman/AgroStock_API.postman_collection.json` — Colección Postman para verificación de endpoints.
- `docs/` — Diagramas UML, arquitectura 4+1, diagramas PNG y guía para Android Studio.
- `main.py` / `database.py` — Punto de entrada ASGI (`uvicorn main:app`) y re-export limpio de `backend.database`.

---

## Quickstart

### 1. Backend (FastAPI + Python 3.11)

```powershell
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt

copy .env.example .env
# Ajustar JWT_SECRET_KEY (y DATABASE_URL / MONGODB_URI / SUPABASE_* si aplica)

uvicorn main:app --reload
```

- Documentación interactiva Swagger/OpenAPI: `http://127.0.0.1:8000/docs`
- Healthcheck: `http://127.0.0.1:8000/health`
- En desarrollo, si no se define `DATABASE_URL`, utiliza SQLite (`agrostock_dev.db`), crea las tablas, aplica `backend/migrations.py` y siembra datos iniciales (`SEED_DEMO_USERS=true` por defecto en `development`/`test`).

### 2. Aplicación móvil (Flutter / Android)

Requisitos: Flutter SDK (`Dart >=3.0.0 <4.0.0`) y Android SDK (`compileSdk 36`, `targetSdk 35`, Java 17).

```powershell
flutter pub get
flutter analyze
flutter run
```

Para compilar el APK de producción:

```powershell
flutter build apk --release
```

La URL del servidor remoto se configura en `lib/core/constants/api_constants.dart` (`ApiConstants.baseUrl`).

### 3. Pruebas automatizadas

**Backend (`pytest`):**

```powershell
.venv\Scripts\pytest.exe
```

**Flutter (`flutter test` y análisis estático):**

```powershell
flutter analyze
flutter test
```

**Carga (`locust`):**

```bash
locust -f tests/locustfile.py --host https://function-bun-production-569d7430.up.railway.app --users 20 --spawn-rate 5 --run-time 1m --headless
```

---

## Despliegue en Railway

El repositorio incluye la configuración lista para Nixpacks en Railway:

- `railway.json`: builder `NIXPACKS`, comando `uvicorn main:app --host 0.0.0.0 --port $PORT`, healthcheck `/health` (timeout 60 s).
- `nixpacks.toml`: fuerza el proveedor `python` (necesario por la presencia de `pubspec.yaml` en la raíz).
- `Procfile` y `runtime.txt` (`python-3.11.9`).

Variables recomendadas en producción (`ENV=production`):

| Variable | Requerida | Notas |
| :-- | :-: | :-- |
| `ENV` | Sí | Fijar en `production` |
| `DATABASE_URL` | Sí | PostgreSQL (`postgres://` o `postgresql+asyncpg://`) |
| `JWT_SECRET_KEY` | Sí | Mínimo 32 caracteres y **no** comenzar con `dev-` (la API bloquea el arranque si es débil) |
| `CORS_ORIGINS` | Recomendada | Orígenes explícitos separados por coma (si incluye `*`, `allow_credentials` se desactiva) |
| `SEED_DEMO_USERS` | Opcional | Por defecto `false` en `production` |
| `ALLOW_ADMIN_RESET` | Opcional | Por defecto `false` en `production` |
| `RATE_LIMIT_ENABLED` | Opcional | Por defecto `true` (desactivado solo si `ENV=test`) |
| `OUTBOX_POLL_INTERVAL_SECONDS` | Opcional | Intervalo del worker hacia MongoDB (defecto `60`) |
| `MONGODB_URI` / `MONGODB_DB` | Opcional | Habilita publicación automática de auditoría documental |
| `SUPABASE_URL` / `SUPABASE_SECRET_KEY` | Opcional | Habilita réplica espejo hacia Supabase |

---

## Documentación técnica

- [Documentación Técnica Completa (AgroStock)](DOCUMENTACION_COMPLETA_AGROSTOCK.md) — Referencia integral de arquitectura, esquemas de bases de datos, API REST, app Flutter, pruebas y estado de seguridad.
- [Diagramas UML (`docs/DIAGRAMAS_UML_AGROSTOCK.md`)](docs/DIAGRAMAS_UML_AGROSTOCK.md) — Clases, secuencias, casos de uso RBAC e interacción.
- [Modelo 4+1 de Kruchten (`docs/DIAGRAMAS_4MAS1_KRUCHTEN.md`)](docs/DIAGRAMAS_4MAS1_KRUCHTEN.md) — Vistas lógica, de procesos, desarrollo y física.
- [Índice de Diagramas PNG (`docs/diagramas_png/README.md`)](docs/diagramas_png/README.md) — 14 diagramas exportados en alta resolución.
- [Guía Android Studio (`docs/ANDROID_STUDIO_PROMPT.md`)](docs/ANDROID_STUDIO_PROMPT.md) e [Informe de Ejecución (`INFORME_DETALLADO_EJECUCION.md`)](INFORME_DETALLADO_EJECUCION.md).
- [Esquema PostgreSQL (`sql/schema_postgres.sql`)](sql/schema_postgres.sql) y [Colección Postman (`postman/AgroStock_API.postman_collection.json`)](postman/AgroStock_API.postman_collection.json).
#   A g r o S t o c k - A P P - N e w - C o p y - M a i n  
 