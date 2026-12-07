# Auditoría Integral de Seguridad y Verificación de Datos — AgroStock-APP

> **Auditoría ejecutada por 4 subagentes especializados en paralelo**: *Backend Security Auditor*, *Mobile Security Auditor*, *Data & Form Integrity Auditor* y *Security & Data QA Engineer*.
> Todas las pruebas activas se ejecutaron exclusivamente contra entornos locales aislados (`pytest` + `ASGITransport`, `flutter test`).

---

## 1. Veredicto Ejecutivo y Pruebas Automatizadas

La arquitectura de AgroStock cumple correctamente con los controles base (SQL parametrizado sin SQLi, Argon2id + SHA-256 en backend, PBKDF2-HMAC-SHA256 con salt aleatorio en móvil, `SecureTokenStore`, redacción de `pin_hash` en Supabase, actualización atómica anti-stock-negativo).

Sin embargo, la auditoría detectó **hallazgos Críticos y Altos de flujo de datos y seguridad** introducidos o expuestos tras el rediseño que conviene corregir **antes de distribuir el APK a usuarios reales**:

### Línea Base de Pruebas Verificada
| Suite | Comando | Resultado | Cobertura |
| :--- | :--- | :---: | :--- |
| **Backend (`pytest`)** | `.venv\Scripts\pytest.exe -v` | **34 passed (4.86s)** | `test_agrostock.py` (11), `test_e2e_audit_regression.py` (4), `test_security_and_fixes.py` (10), `test_compras_and_catalogs.py` (3), `test_security_audit_comprehensive.py` (6 nuevos) |
| **Flutter Análisis Estático** | `flutter analyze` | **0 issues (2.0s)** | Todo `lib/` y `test/` |
| **Flutter Tests** | `flutter test` | **25 passed** | `responsive_audit_test.dart`, `sync_transaction_test.dart`, `security_auth_test.dart`, `redesign_screens_test.dart`, `data_integrity_audit_test.dart` (7 nuevos) |

---

## 2. Hallazgos Críticos (Corregir de inmediato)

| # | Área | Hallazgo y Ubicación Exacta | Impacto | Remediación |
| :-: | :-- | :--- | :--- | :--- |
| **C-01** | **Datos / Sync** | **Doble contabilización de stock en Compras**: `admin_ingreso_insumo_screen.dart:592-600` llama `registrarCompraLocal()` (que encola un `INGRESO` por ítem en `sync_queue` con nuevo `client_uuid`), y luego `registrarCompraRemota()` (`sync_service.dart:474-519`) envía `POST /api/v1/compras` (que ya suma stock y crea `Movimiento` en PostgreSQL) sin limpiar esos ítems de `sync_queue`. | Al ejecutarse `sincronizarColaPendiente()`, `POST /api/v1/sync/batch` vuelve a sumar `item.cantidad` en PostgreSQL y duplica el ingreso en Kardex. Si falla sin red, nunca se crea la `Compra` en el servidor. | Pasar `encolarSync: false` cuando la compra se sincroniza vía `POST /api/v1/compras`, o bien eliminar/marcar sincronizados los ítems asociados tras el `201` de `/compras` y agregar cola de reintento para `compras` pendientes. |
| **C-02** | **Datos / Lógica** | **Traspaso entre bodegas mueve 100 % del producto e ignora `cantidad`**: `registrarTraspasoBodegaLocal()` (`database_helper.dart:1238-1243`) y `movimiento_service.py:233-238` hacen `UPDATE bodega = destino WHERE id = ...` moviendo todo el stock y sin validar `origen != destino`. | Si se traspasan `5 kg` de `120 kg`, se mueven los `120 kg` completos aunque el historial registre `5 kg`. | Mientras no se active `stock_bodega` multi-bodega, dejar explícito en UI que se traslada el lote/stock completo del SKU en esa bodega (o activar `stock_bodega`) y validar `bodega_destino != bodega_origen` en backend y móvil. |
| **C-03** | **Seguridad Móvil** | **Chips demo 1-tap con Admin habilitados en builds release**: `_demoProfiles` y `_selectDemoProfile` (`login_screen.dart:24, 32-37, 129-137, 377-388`) permiten iniciar sesión como `ADMINISTRADOR` en 1 toque con PIN `123456` sin restricción `kDebugMode`. | Cualquier usuario con el APK puede entrar como Administrador offline (y online si hay seed demo). | Restringir chips demo con `kDebugMode && const bool.fromEnvironment('ENABLE_DEMO_LOGIN')` y quitar el RUT prellenado en release. |
| **C-04** | **Datos / Admin** | **Switch activo/inactivo en Admin resetea PIN local a `'123456'`**: `admin_reportes_screen.dart:860-874` llama `guardarUsuarioLocal()` sin `pin`, y `database_helper.dart:1497, 1508` sobreescribe `pin_hash` con el hash de `'123456'` y no sincroniza con `PATCH /api/v1/admin/usuarios/{id}`. | Desactivar/reactivar un usuario cambia silenciosamente su PIN local a `123456` y deja desincronizado al backend. | Crear método dedicado `actualizarEstadoUsuarioLocal(rut, activo)` sin tocar `pin_hash`, y sincronizar con `PATCH /api/v1/admin/usuarios/{id}`. |

---

## 3. Hallazgos Altos (Seguridad y Consistencia)

### Backend
1. **BOLA / Falta de RBAC en `GET /api/v1/compras`** (`backend/routers/compras.py:211-215`): solo usa `get_current_user`. Cualquier `OPERARIO` recibe `200` y ve montos CLP, folios y proveedores. **Fix**: exigir `INGRESO_DOCUMENTO` o `CONSULTAR_BITACORA_GLOBAL`.
2. **Fuerza bruta sin límite en `POST /api/v1/auth/verify-pin`** (`backend/routers/auth.py:211-221`): no tiene `rate_limit_dependency` ni incrementa `failed_attempts` / `locked_until`. **Fix**: aplicar rate limit estricto + política de bloqueo.
3. **`Infinity` y valores extremos en `ProductoCreate` / `ProductoUpdate`** (`backend/schemas.py:69-85`): aceptan `float('inf')` (verificado en `.venv`), lo que provoca fallo `NumericValueOutOfRangeError` (500) en PostgreSQL o fallo de serialización JSON. **Fix**: `allow_inf_nan=False` / `math.isfinite` y cotas `le=...` acordes a `Numeric(14,3)` / `Numeric(14,2)`.
4. **Guardia `ENV == "production"` frágil + Proxy IP** (`backend/config.py:21-22, 37-51`; `backend/rate_limit.py:50`): usar *fail-closed* (`ENV not in ("development", "test")`) para exigir `JWT_SECRET_KEY` robusto; y tras reverse proxy (Railway), configurar `ProxyHeadersMiddleware` confiable para no compartir límite de IP entre todos los usuarios.

### Móvil y Datos
5. **Bypass de rechazos del servidor (`403`/`422`/`5xx`) al login offline** (`lib/services/auth_service.dart:170-195`): mensajes `403` de solicitud `PENDIENTE`/`RECHAZADA` no coinciden con las subcadenas relanzadas y caen al login offline SQLite. **Fix**: lanzar excepción tipada ante cualquier respuesta HTTP `4xx`/`5xx` y caer a offline solo ante errores de red/timeout.
6. **CSV Formula Injection (CWE-1236) en `ReportExporter`** (`lib/services/report_exporter.dart:53-59`): `_csvCell` no neutraliza celdas que inician con `=`, `+`, `-`, `@`, `\t` o `\r`. **Fix**: prefijar `'` cuando la celda comience por esos caracteres.
7. **Sin bloqueo de intentos fallidos offline y PBKDF2 10k iteraciones** (`auth_service.dart:17, 197-217`, `login_screen.dart:473`): el límite de 5 intentos / 5 min solo opera online. **Fix**: persistir contador/bloqueo offline por RUT.
8. **Firma `release` Android hace fallback a `debug` keystore** (`android/app/build.gradle.kts:51-70`): sin `key.properties` fuera de CI firma `release` con debug key y sin `isMinifyEnabled`. **Fix**: fallar el build release si falta keystore y habilitar R8.
9. **Desalineación RBAC en `ASISTENTE_BODEGA` creando productos** (`admin_ingreso_insumo_screen.dart:367`): permite crear producto nuevo en UI aunque el servidor exige `ADMINISTRADOR` (`403`), dejándolo local `synced=0`. **Fix**: ocultar `'Nuevo producto'` a no-Administradores y abortar si el servidor devuelve `403`.
10. **Sincronización pisa `AJUSTE` pendiente + `SyncTransactionModel.isSalida` clasifica `AJUSTE` como salida** (`database_helper.dart:962-981`, `sync_transaction_model.dart:49-51`): `isSalida => !isIngreso && !isTraspaso` muestra `-cantidad` rojo en `AJUSTE`, y `getPendingStockDeltasByInsumo` lo ignora. **Fix**: agregar `bool get isAjuste` y aplicar `AJUSTE` pendiente en el cálculo efectivo.
11. **Descartar errores no revierte `TRASPASO`/`AJUSTE` ni limpia `compras`** (`database_helper.dart:1664-1678`, `control_alertas_screen.dart:405`): además falta diálogo de confirmación al descartar.
12. **Input cantidad en Kardex deja valor stale y fuerza mínimo `1.0`** (`historial_screen.dart:181, 925-928`): impide usar decimales `< 1.0` con stepper y mantiene el valor anterior si se borra el campo.
13. **Aprobación/CRUD de usuarios desconectados del servidor** (`admin_reportes_screen.dart:42-46, 133-143, 235-250, 738-777`): `_loadAdminData` no consulta `/api/v1/admin/usuarios/pendientes` ni `/usuarios`, y el crear/aprobar ignora errores HTTP del servidor.
14. **Resguardo de leche trunca horas y no sincroniza tratamientos remotos** (`database_helper.dart:848-851`, `ficha_animal_screen.dart:266`): `.inHours` subestima por hasta 59 min; y `SyncService` no descarga `GET /api/v1/movimientos`, por lo que tratamientos de otros dispositivos no se ven en `FichaAnimalScreen`.
15. **RBAC y filtro de bodega en `InformesScreen`** (`informes_screen.dart:91-116`): `Compras` visible a `OPERARIO`, invitado sin RUT ve todo `Kardex`, y solo `Inventarios` respeta `selectedBodega`.

---

## 4. Hallazgos Medios y Bajos (Resumen)

- **Backend (Medios/Bajos)**:
  - `NaN`/`Infinity` en JSON disparan `ValueError` → HTTP 500 en el handler de validación en lugar de `422` (confirmado en test).
  - Enumeración de usuarios/estados en `/login` y `/register-request` (`backend/routers/auth.py:60-110, 163-168`).
  - Condición de carrera en rotación de `RefreshToken` (sin `with_for_update()` ni revocación en cadena ante reuso) y cambio de PIN/rol por Admin no revoca refresh tokens activos (`auth.py:233-277`, `admin.py:190-203`).
  - Idempotencia en `movimiento_service.py:60-72` verificada antes de RBAC (oráculo de `tx_id`).
  - `id_transaccion_local` admite 64 chars en `MovimientoItemIn` vs `String(36)` en SQL; `ValueError` en `POST /movimientos` no capturado; `mes=9999-12` en `GET /compras` fuera de `try/except`; `limit=-1` permitido en `/movimientos` y `/admin/auditoria`; `PATCH /insumos/{id}` no valida existencia de `id_bodega`/`id_categoria`.
  - Fuga de memoria en `SlidingWindowRateLimiter` (sin purga de claves expiradas) y fuga de `MongoClient` en `get_mongo_collection()`; `CORS_ORIGINS=*` y Swagger `/docs` habilitados sin guardia en producción; auto-desactivación de Admin permitida.
- **Móvil y Datos (Medios/Bajos)**:
  - `android:allowBackup` omitido en `AndroidManifest.xml` (permite respaldo de SQLite) y falta `usesCleartextTraffic="false"` explícito.
  - `ReportExporter` copia PII/costos automáticamente al portapapeles (`copyToClipboard = true` por defecto).
  - `SecureTokenStore` mantiene copia en RAM (`_memory`) y tokens de usuario anterior si no cerró sesión.
  - `formatClp(-0.4)` retorna `'-$0'` (`agro_ui_components.dart`).
  - Los 4 RUT demo no cumplen Módulo 11 (`login_screen.dart:32-37`); el modal de registro no valida dígitos ni Módulo 11 y no hace `dispose()` de controllers.
  - `HomeScreen` KPI `Movimientos hoy` no filtra por bodega y `Cola Offline` no suma compras/productos offline; `Producto.precio_referencia` actualizado en compra local es pisado por el servidor al sincronizar catálogo; `database_helper.dart` no ejecuta `VACUUM` tras limpiar tokens en v9.

---

## 5. Plan de Remediación Inmediata (Priorizado)

1. **Bloque P0 (Integridad de Stock y Seguridad Crítica — ~1 ronda con agentes)**:
   - Eliminar la doble contabilización de `Compras` (no duplicar en `sync_queue` cuando va a `/compras` y añadir sync pendiente de `compras`).
   - Arreglar `Switch` activo en Admin (sin resetear PIN a `123456`) + conectar lectura/aprobación/PIN al backend.
   - Proteger `GET /api/v1/compras` con RBAC (`INGRESO_DOCUMENTO` / `CONSULTAR_BITACORA_GLOBAL`) y ocultar pestaña `Compras` a `OPERARIO` en UI.
   - Restringir chips demo 1-tap con `kDebugMode` y corregir fallback offline ante `403`/`422`/`5xx`.
   - Agregar rate limiting + lockout a `/verify-pin` y validación `allow_inf_nan=False` + cotas en schemas.
2. **Bloque P1 (Hardening y Precisión — ~1 ronda)**:
   - Neutralizar CSV formula injection en `ReportExporter` y quitar auto-copiado por defecto si se exporta a archivo, o avisar explícitamente.
   - Corregir `isSalida` vs `isAjuste`, cálculo de resguardo de leche (minutos en vez de truncar horas) + descarga de `/movimientos`, validación de decimales `< 1.0` en Kardex, y `allowBackup="false"` en Android.
   - Validar `bodega_destino != bodega_origen` y clarificar comportamiento del traspaso hasta activar `stock_bodega`.
