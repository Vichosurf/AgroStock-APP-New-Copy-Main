# Registro Consolidado de Pruebas y Evidencias (Anexo E y Anexo F)

**Proyecto:** AgroStock — Control de Bodega Agrícola Offline-First  
**Repositorio:** `TheNiuR/AgroStock-APP` (rama `main`)  
**Backend Producción:** `https://function-bun-production-569d7430.up.railway.app`  
**Fecha de Ejecución:** 18 de Noviembre de 2026  

---

## 1. Matriz de Casos de Prueba Ejecutados (Anexo E)

| ID | Tipo | Resultado Real | Entorno / Herramienta | Estado |
| :--- | :--- | :--- | :--- | :--- |
| **UT-01** | Backend | Ingreso válido con guía `GD-2026-001` incrementa stock exactamente en la cantidad ingresada. | `pytest` + `httpx` (`tests/test_agrostock.py`) | **PASS** |
| **UT-02** | Backend | Egreso con cantidad `<= 0` (`0`, `-5`) rechazado con HTTP `422` y stock sin cambios. | `pytest` + `httpx` | **PASS** |
| **UT-03** | Backend | Egreso mayor al stock disponible rechazado con HTTP `400` (`Stock insuficiente`); stock nunca negativo. | `pytest` + `httpx` | **PASS** |
| **UT-04** | Backend | Producto sanitario (`requires_diio=True`) rechaza egreso sin DIIO (`400`) y acepta con DIIO `CL-123456789` (`201`). | `pytest` + `httpx` | **PASS** |
| **UT-05** | Backend | Doble envío del mismo `id_transaccion_local` retorna `YA_PROCESADO` y descuenta stock una sola vez. | `pytest` + `httpx` | **PASS** |
| **UT-06** | Flutter | `SyncTransactionModel` conserva UUID v4 estable y parsea `requires_diio` (`2/2` tests). | `flutter test` (`test/sync_transaction_test.dart`) | **PASS** |
| **IT-01** | API/DB | Sincronización batch `/api/v1/sync/batch` procesa ítems válidos y reporta rechazados por separado. | `pytest` + `httpx` | **PASS** |
| **IT-02** | Android | APK Release (`51.7 MB`) instalado en `Pixel_5`; login `14821903K` y catálogo sincronizado desde Railway. | Emulador Android `Pixel_5` (`INFORME_DETALLADO_EJECUCION.md`) | **PASS** *(Modo Avión en dispositivo físico por adjuntar capturas)* |
| **IT-03** | RBAC | Matriz de 4 perfiles (`ADMINISTRADOR`, `ASISTENTE_BODEGA`, `OPERARIO`, `OPERARIO_SANITARIO`) retorna `200/201` o `403` según permiso. | `pytest` + `httpx` | **PASS** |
| **SEC-01** | Seguridad | Token ausente, expirado o manipulado retorna `401`; refresh token rota y revoca el anterior. | `pytest` + `httpx` | **PASS** |
| **SEC-02** | Seguridad | 5 intentos fallidos de PIN bloquean la cuenta temporalmente (`429 Too Many Requests`). | `pytest` + `httpx` | **PASS** |
| **RNF-04** | Concurrencia | 5 retiros simultáneos de `10 L` sobre `28 L` disponibles: solo `2` aprueban (`201`), `3` rechazan (`400`), stock final `8.0 L`. | `pytest` + `asyncio.gather` | **PASS** |
| **PERF-01** | Rendimiento | 20 usuarios concurrentes (101 peticiones, `0.00%` fallos): **p50 = 12 ms**, **p95 = 720 ms** ($\le 2000\text{ ms}$ RNF-02), **p99 = 770 ms**, **10.87 req/s**. | `Locust 2.47.0` (`tests/locustfile.py`) sobre `uvicorn` local | **PASS** *(ensayo local controlado)* |
| **DB-01/02** | Documental | Outbox `sync_outbox` retiene eventos en `PENDIENTE` si MongoDB falla y realiza `upsert` idempotente sin secretos al recuperar. | `pytest` + `FakeMongoCollection` | **PASS** *(en memoria; pendiente instancia MongoDB Atlas en Railway)* |
| **UAT-01** | Usabilidad | Teclado numérico amplio y controles táctiles verificados en emulador. | `Pixel_5` + prototipo `agrostock_demo.html` | **Pendiente acta con usuario en terreno** |

---

## 2. Detalle de Medición `PERF-01` (Locust — 20 Usuarios Concurrentes)

Comando ejecutado:
```bash
locust -f tests/locustfile.py --host http://127.0.0.1:8011 --users 20 --spawn-rate 5 --run-time 10s --headless --only-summary
```

| Endpoint | Peticiones | Fallos | Promedio (ms) | p50 (ms) | p95 (ms) | p99 (ms) | RPS |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `POST /api/v1/auth/login` | 20 | 0 (0.00%) | 669 | 670 | 800 | 800 | 2.15 |
| `GET /api/v1/insumos` | 61 | 0 (0.00%) | 23 | 5 | 33 | 540 | 6.57 |
| `POST /api/v1/sync/batch` | 20 | 0 (0.00%) | 42 | 19 | 460 | 460 | 2.15 |
| **Agregado** | **101** | **0 (0.00%)** | **155** | **12** | **720** | **770** | **10.87** |

---

## 3. Verificación de Codificación Segura (Anexo F)

| ID | Control | Estado |
| :--- | :--- | :--- |
| **SC-01** | Validación Pydantic v2 de tipos, rangos (`cantidad > 0`, `stock >= 0`) y PIN de 6 dígitos. | **Verificado** (`backend/schemas.py`) |
| **SC-02** | Consultas vía SQLAlchemy ORM parametrizado. | **Verificado** |
| **SC-03** | Autorización RBAC verificada en servidor desde BD (`get_current_user` + `require_permission`). | **Verificado** (`IT-03`) |
| **SC-04** | Secretos fuera de Git (`.env` retirado del índice; `.env.example` sin secretos). | **Verificado** (`git grep` limpio) |
| **SC-05** | JWT firmado HS256 con expiración (15 min) y rotación/revocación de refresh tokens. | **Verificado** (`SEC-01`) |
| **SC-06** | Logs sin PIN, JWT, refresh token ni cadenas de conexión. | **Verificado** |
| **SC-07** | Manejador global devuelve HTTP 500 controlado sin stack trace al cliente. | **Verificado** (`backend/app.py`) |
| **SC-08** | Dependencias fijadas en `requirements.txt` (UTF-8) y `pubspec.lock`. | **Verificado** |
| **SC-09** | CORS configurable vía `CORS_ORIGINS`. | **Configurado** (restringir en web si aplica) |
| **SC-10** | Movimientos inmutables; correcciones mediante `AJUSTE` auditado. | **Verificado** |
| **SC-11** | Límite de lote (`max_length=100` en `BatchSyncRequest`) y bloqueo por intentos de PIN. | **Verificado** (`SEC-02`) |
| **SC-12** | Sesión offline con revalidación JWT al reconectar. | **Implementado** (`AuthService` + `SyncService`) |
| **SC-13** | DDL de referencia versionado en `sql/schema_postgres.sql`. | **Documentado** (backups gestionados por Railway Postgres) |
| **SC-14** | Outbox + `upsert` idempotente en `sync_events` (`backend/mongo_outbox.py`). | **Implementado y probado en memoria** (pendiente `MONGODB_URI` en Railway) |
