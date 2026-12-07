# Analítica Integral ANTES vs. DESPUÉS — AgroStock-APP

> **Auditoría completa de lógica, arquitectura, datos y UX/UI** comparando el estado actual verificado de **AgroStock** (`Flutter + SQLite v9 + FastAPI + PostgreSQL/MongoDB/Supabase`, commit `ccce416`) frente a los nuevos diseños en **Google Stitch** (*Rediseño UI/UX Simple y Rápido*, `projects/2766453863024223648`, Design System **AgroStock Field** + **11 pantallas**).

---

## 1. Resumen Ejecutivo y Scorecard Comparativo (ANTES vs. DESPUÉS)

La aplicación actual posee una **base técnica sólida** (Offline-First con SQLite v9, PBKDF2-HMAC-SHA256, `SecureTokenStore`, idempotencia UUID v4, RBAC en servidor, 25/25 tests en backend y 14/14 en Flutter), pero su **UI/UX actual** presenta fricciones en terreno (defaults riesgosos en DIIO y guía, traspaso solo de stock total, formularios dispersos en hojas/pantallas, falta de valorización de compras e informes exportables).

El nuevo diseño **AgroStock Field** en Stitch reorganiza la app en un flujo mucho más claro para uso bajo luz solar y en tablet/móvil, pero **introduce nuevos requerimientos de datos y backend** (precios/costos `$`, compras multipunto con detalle, traspaso con cantidad parcial / stock por bodega, informes exportables Excel/PDF y preferencias de usuario) que deben resolverse antes o durante la implementación para no dejar la UI desconectada de la realidad.

| Dimensión | ANTES (Actual) | DESPUÉS (Stitch + Brechas resueltas) | Delta | Observación clave |
| :--- | :---: | :---: | :---: | :--- |
| **1. Ergonomía en Terreno (luz solar, ≥48dp, contraste)** | 7.0 / 10 | **9.5 / 10** | +2.5 | Design System *AgroStock Field* (`#F7FBF1`, bordes `1px`, tipografía `Archivo` + `Lato` + `Spline Sans Mono`, `tabular-nums`, colores semánticos inequívocos: verde ingreso / terracota salida). |
| **2. Velocidad de Registro (taps/segundos)** | 7.5 / 10 | **9.0 / 10** | +1.5 | Kardex directo como pestaña 2 (`SALIDA`/`INGRESO` en 1 vista con `+1/+5/+10/+25`), eliminando saltos innecesarios y manteniendo accesos desde Inicio. |
| **3. Arquitectura de Navegación** | 7.0 / 10 | **9.2 / 10** | +2.2 | Barra superior fija (`AgroStock` + píldora `Online` → Cola Offline + Avatar → Mi Cuenta) + 4 pestañas limpias (`Inicio`, `Kardex`, `Stock`, `Informes`) + soporte responsivo Tablet (`Sidebar`). |
| **4. Trazabilidad Sanitaria DIIO & Resguardo** | 8.0 / 10 | **9.2 / 10** | +1.2 | Ficha Animal dedicada con banner de resguardo (`EN RESGUARDO` vs `APTA PARA ORDEÑA`), fecha de liberación y botón directo de tratamiento. *Requiere quitar el auto-relleno ciego de DIIO.* |
| **5. Control FEFO y Vencimientos** | 7.5 / 10 | **9.0 / 10** | +1.5 | Alertas claras (`Por vencer` / `Vencido · Retirar de uso`) + ficha técnica en Stock. *Requiere persistir `lote`, `fecha_vencimiento` y `dias_resguardo_leche` también en PostgreSQL/API.* |
| **6. Analítica, Compras e Informes ($)** | 3.5 / 10 | **9.0 / 10** | +5.5 | **Mayor salto del rediseño**: nueva pantalla `Ingreso Compras` multipunto con precios `$` y nueva pestaña `Informes` (Kardex, Compras, Inventarios + exportación Excel/PDF). |
| **7. Resiliencia Offline-First y Sync** | 8.5 / 10 | **9.3 / 10** | +0.8 | Cola local SQLite visible en Header y pantalla dedicada `Control y Envíos`. *Requiere corregir reversión al descartar errores y reconciliación de `AJUSTE` pendiente.* |
| **8. Seguridad, RBAC y Consistencia** | 8.5 / 10 | **9.2 / 10** | +0.7 | Backend/Flutter recién blindados (`ccce416`). *Falta ocultar acciones no permitidas según RBAC en Inicio/Perfil y quitar el auto-submit demo 1-tap en producción.* |

---

## 2. Arquitectura de Navegación y Flujos (ANTES vs. DESPUÉS)

### 2.1 Comparación de Navegación Principal

```mermaid
flowchart LR
    subgraph ANTES["ANTES — Navegación Actual"]
        A_LOGIN["LoginScreen"] --> A_NAV["MainNavigation (4 tabs)"]
        A_NAV --> A_T0["0. Inicio"]
        A_NAV --> A_T1["1. Inventario"]
        A_NAV --> A_T2["2. Kardex"]
        A_NAV --> A_T3["3. Control (Stock Bajo + FEFO + Envíos)"]
        A_T0 -.-> A_SHEET["QuickMovementSheet (Modal)"]
        A_T0 -.-> A_PERFIL["PerfilScreen (Push)"]
        A_PERFIL -.-> A_ADM["AdminReportesScreen"]
    end

    subgraph DESPUES["DESPUÉS — Arquitectura Stitch (AgroStock Field)"]
        D_LOGIN["Acceso (Login)"] --> D_SHELL["App Shell (Header Fijo + 4 Tabs Móvil / Sidebar Tablet)"]
        D_SHELL --> D_T0["0. Inicio"]
        D_SHELL --> D_T1["1. Kardex (Movimiento Rápido)"]
        D_SHELL --> D_T2["2. Stock (Consultar + Conteo Manual)"]
        D_SHELL --> D_T3["3. Informes (Kardex + Compras + Inventarios + Export)"]
        D_HEADER["Header Fijo: Logo · Pill Online · Avatar"] --> D_OFF["Control Offline y Alertas"]
        D_HEADER --> D_PERFIL["Configuración y Perfil"]
        D_PERFIL --> D_ADM["Administración y Usuarios"]
        D_T0 --> D_COMP["Ingreso Compras ($)"]
        D_T0 --> D_DIIO["Ficha Animal (DIIO)"]
        D_T0 --> D_TRASP["Traspaso Bodegas"]
    end
```

### 2.2 Impacto en Taps y Fricción por Tarea Crítica

| Tarea Crítica | ANTES (taps / flujo) | DESPUÉS (taps / flujo) | Veredicto |
| :--- | :--- | :--- | :--- |
| **1. Login** | 1 tap (chip demo) o 6–7 taps (PIN manual con auto-submit). | Similar (chips rápidos + teclado numérico), pero con botón explícito `Ingresar` y nota clara de reinicio por Admin. | **Mantener**: conservar auto-registro *"Solicitar cuenta"* del código actual (no presente en el mock Stitch) y desactivar chips demo cuando `ENV=production`. |
| **2. Salida Rápida** | 4–5 taps vía modal `QuickMovementSheet` (o 2–3 desde Inventario). | **2–3 taps** directos desde tab `Kardex` (tab `SALIDA` + insumo + `+1/+5/+10/+25` + `Confirmar Salida`) o acceso desde `Inicio`/`Stock`. | **Mejora**: Kardex como pantalla de primer nivel acelera el trabajo continuo en bodega. |
| **3. Retiro Sanitario con DIIO** | 5–7 taps (`QuickMovementSheet` o flujo 2 pasos). Riesgo: prellena el primer animal automáticamente. | Tab `Kardex` → insumo sanitario muestra campo `Arete DIIO SAG (obligatorio)` + días de resguardo inline. O directo desde `Ficha Animal`. | **Mejora**, siempre que el campo DIIO **no se prellene automáticamente** sino con chips/escáner explícito y pase `?diio=` al ir desde Ficha Animal. |
| **4. Ingreso con Guía / Compra** | 6–9 taps (`QuickMovementSheet` o `AdminIngresoInsumoScreen`), **1 solo producto por envío**, sin precios. | **Ingreso Compras multipunto**: Proveedor + Guía/Factura + N° Folio + N ítems con precios `$` y total automático. | **Gran mejora operativa**: evita registrar 10 ingresos separados por cada factura de proveedor. |
| **5. Traspaso entre Bodegas** | 4–6 taps, pero **solo mueve el 100% del stock** cambiando la bodega del producto. | `Traspaso de Bodega` con correlativo `TRASP-XXX`, origen, destino y **stepper de cantidad parcial** (`-5 / +5` o manual). | **Corrección crítica**: requiere modelo de stock por bodega o creación/actualización atómica en destino. |
| **6. Consulta Ficha Animal y Cola Offline** | 1–3 taps (Ficha Animal) / 1–2 taps (Control → Envíos). | 1 tap en `Online` del Header (Cola Offline) o 1 tap en `Inicio → DIIO / Resguardo`. | **Más consistente**: la píldora de red en el Header siempre lleva a Cola Offline sin ocupar una pestaña principal. |

---

## 3. Auditoría Detallada Pantalla por Pantalla (11 Pantallas Stitch vs. Actual)

### 1. Acceso (Login) — `node_5171971931910304231` vs. `login_screen.dart`
- **En Stitch**: Logo PNG centrado + badge `"Modo Online · Listo Offline"` + 4 chips de prueba (`Bodega`, `Operario`, `Sanitario`, `Admin`) + campo RUT + 6 dots PIN + teclado numérico (`1–9`, `Borrar`, `0`, backspace) + botón `Ingresar` + pie *"¿Olvidaste tu PIN? Solicita reinicio al Administrador"*.
- **Qué falta en el mock vs. el código actual**: El código actual ya tiene el modal **"Solicitar creación de cuenta"** conectado a `POST /api/v1/auth/register-request` y SQLite, además de la seguridad PBKDF2-HMAC-SHA256 + `SecureTokenStore`.
- **Acción al implementar**: Aplicar el look & feel limpio de Stitch **preservando** el botón/modal de solicitud de cuenta, el login offline contra SQLite PBKDF2 (sin auto-login demo en producción) y el tamaño táctil ≥48dp validado por `responsive_audit_test.dart`.

### 2. Inicio — `node_14714865493143372945` vs. `home_screen.dart`
- **En Stitch**: Saludo por rol y nombre (`Asistente de Bodega` / `Hola, Rosa Vera`), selector de bodega activa (`Todas (7 bodegas)`), **3 KPIs clicables** (`Bajo mínimo`, `Movimientos hoy`, `Cola Offline`), acciones rápidas (`Registrar Salida`, `Registrar Ingreso`, `DIIO / Resguardo`, `Traspaso bodega`, card full-width `Ingresar Compra con Guía / Factura`), y feed `Últimos movimientos`.
- **Diferencias clave con actual**:
  - Actual tiene 4 KPIs (incluye `Próximos a vencer`) + banner rojo de resguardo de leche + acceso a Admin desde Home.
  - En Stitch, *Bajo mínimo* apunta a `ControlOffline.html` (error de enlace del mock: debería ir a `Stock` filtrado por *Bajo mínimo* o a `Control Offline → Alertas`).
- **Acción al implementar**: Mantener el banner de resguardo de leche (es de altísimo valor en lechería), ocultar `Registrar Ingreso` / `Ingresar Compra` / `Traspaso` a roles no autorizados (RBAC visual, no solo SnackBar de error), y asegurar que cada KPI navegue al filtro exacto.

### 3. Kardex (Movimiento Rápido) — `node_9646072364396136519` vs. `historial_screen.dart` + `quick_movement_sheet.dart`
- **En Stitch**: Se convierte en la **Pestaña 2**. Selector `SALIDA` / `INGRESO` con folio correlativo (`SAL-0148` / `ING-0842`), selector de insumo con stock disponible y bodega, campo condicional **Arete DIIO SAG** (si `SALIDA` y `requiresDiio`) con alerta de resguardo (`Resguardo de leche: 4 días`), campo **N° Guía** (si `INGRESO`), stepper `-` / `+` y botones rápidos `+1`, `+5`, `+10`, `+25`.
- **Brecha funcional importante**: En la app actual, la pestaña `Kardex` (`HistorialScreen`) mostraba el **listado cronológico histórico** (timeline con filtros *Hoy / 7 días / Entradas / Salidas / Pendientes*). En Stitch, el listado histórico se movió a **Informes → Tab Kardex**, mientras la pestaña `Kardex` pasa a ser **Captura Rápida**.
- **Acción al implementar**: Conservar una sección colapsable o enlace rápido *"Ver historial de hoy"* al pie de la pantalla de Movimiento Rápido para que el operario verifique al instante su último registro sin cambiar de pestaña.

### 4. Ingreso Compras — `node_10442993198457649756` vs. `admin_ingreso_insumo_screen.dart`
- **En Stitch**: Cabecera `"Ingreso de Compras"` + badge `"Con Guía"`. Datos de cabecera: `Proveedor`, `Documento` (`Guía Despacho` / `Factura Elect.`), `N° Folio`. Lista dinámica de ítems recibidos con **precio unitario y subtotal (`$`)**, botón `"Agregar ítem"` y **`TOTAL COMPRA` en CLP**.
- **Brecha crítica (P0)**: Hoy **no existe** tabla/entidad `compras` ni `compras_detalle`, ni campo `precio_unitario` / `costo_unitario` en `Producto` o `Movimiento`, ni soporte multipunto en un único POST atómico.
- **Acción al implementar**: Crear modelo/endpoint de compras multipunto con costos y generar automáticamente los movimientos `INGRESO` en Kardex por cada línea (con opción de ingresar `lote` y `fecha_vencimiento` FEFO que hoy sí tiene `admin_ingreso_insumo_screen.dart` y faltan en el mock).

### 5. Inventario (Stock Real) — `node_11555095612258986738` vs. `insumos_screen.dart` + `insumo_detail_screen.dart`
- **En Stitch**: Pestaña `Stock` con 2 sub-tabs: **`Consultar Stock`** (buscador + filter pills `Todos`, `Bajo mínimo`, `Con DIIO` + modal `Ficha del Insumo`) y **`Conteo Manual`** (`Ajuste por conteo físico` directo).
- **Diferencias**: La app actual incluye además acceso a crear/archivar/restaurar productos (CRUD Admin) y botón de escáner SKU/código.
- **Acción al implementar**: Integrar `Conteo Manual` solo para rol `ADMINISTRADOR` (el servidor solo permite `Permission.AJUSTE_STOCK` al Administrador), conservar el botón de escáner SKU y mantener acceso al CRUD de catálogo para Admin.

### 6. Informes — `node_11237971850325082552` vs. (parcial en `admin_reportes_screen.dart`)
- **En Stitch**: Nueva **Pestaña 4**. Periodo (`Dic 2026`), 3 sub-tabs (**`Kardex`**, **`Compras`**, **`Inventarios`**) y botones **`Excel` (`.xlsx`)** y **`PDF` (`.pdf`)**.
- **Brecha crítica (P0/P1)**:
  - Hoy no existe exportación `.xlsx` ni `.pdf` ni en móvil ni en backend.
  - El filtro de periodo (`Dic 2026`) es estático en el mock: debe ser un selector real de mes/rango de fechas.
  - La pestaña `Compras` requiere el nuevo módulo de compras/precios.
  - En producción, el acceso a montos `$` de Compras o movimientos globales debe respetar RBAC (`OPERARIO` solo ve sus movimientos según `GET /api/v1/movimientos`).

### 7. Configuración y Perfil — `node_7152361301517963932` vs. `perfil_screen.dart`
- **En Stitch**: Tarjeta de perfil (`Nombre`, `RUT`, `Rol`), lista de 5 filas: `Sincronización` (con botón `Sincronizar`), `Bodega principal`, `PIN de acceso`, `Cola Offline y Alertas`, `Administración y Usuarios`, y `Cerrar sesión`.
- **Inconsistencias detectadas en el mock**:
  1. Muestra `"0 pendientes"` en `Sincronización` y `"2 pendientes"` en `Cola Offline y Alertas` (deben leer el mismo contador `AgroDataBus.pendingSyncCount`).
  2. `Bodega principal` y `PIN de acceso` no tienen modal en el mock: en Flutter se deben conectar a `AgroDataBus.selectedBodega` (persistido en preferencias) y a un endpoint/flujo real de cambio de PIN (si se habilita).
  3. `Administración y Usuarios` debe mostrarse **solo si `rol == 'ADMINISTRADOR'`**.

### 8. Ficha Animal (DIIO y Resguardo) — `node_14869525208181108309` vs. `ficha_animal_screen.dart`
- **En Stitch**: Buscador DIIO + 3 chips rápidos + Banner dinámico (`EN RESGUARDO DE LECHE (N días)` con fecha de liberación o `APTA PARA ORDEÑA`) + Ficha (`CL-XXXXXXXXX`, raza, estado, lote/sector) + `Tratamientos aplicados` + botón `Registrar tratamiento a este DIIO`.
- **Brecha detectada**:
  - En el mock, el buscador no filtra al escribir y el botón `Registrar tratamiento` no pasa el `diio` por parámetro (`?diio=`). En la app actual `FichaAnimalScreen` ya tiene búsqueda real y pasa `preselectedDiio`.
  - El backend actualmente tiene `Animal(id_animal, diio, estado)` — **no guarda `raza` ni `lote/sector`**, los cuales hoy solo existen en el seed local de SQLite. Además, el móvil no tiene endpoint `GET /api/v1/animales` para descargar el padrón completo de animales desde el servidor.

### 9. Control Offline y Alertas — `node_5495197240131464181` vs. `control_alertas_screen.dart`
- **En Stitch**: Se accede desde la píldora `Online` del Header o desde Perfil. 2 tabs: **`Envíos (N)`** (cola local SQLite + botón `Sincronizar`) y **`Alertas (N)`** (bajo mínimo con `Reponer`, `Por vencer`, `Vencido · Retirar de uso`).
- **Qué debemos preservar del código actual**: Los botones **`Reintentar`** y **`Descartar`** para transacciones con `sync_status == 'ERROR'` (no están en el mock Stitch pero son vitales ante *poison pills* en terreno), además de corregir que `descartarTransaccionError` revierta el impacto local o fuerce re-sincronización de catálogo.

### 10. Traspaso entre Bodegas — `node_15133836552339976128` vs. `transferencia_bodega_sheet.dart`
- **En Stitch**: Formulario con correlativo `TRASP-XXX`, `Insumo a trasladar`, `Bodega origen`, `Bodega destino`, `Cantidad a traspasar` con stepper `-5 / +5` y confirmación local.
- **Brecha crítica (P0)**: El diseño asume **traspaso de cantidad parcial** entre bodegas (p. ej. mover `20 kg` de `120 kg` desde Central a Fertilizantes). Sin embargo, hoy tanto `Producto` en PostgreSQL como `insumos` en SQLite tienen **un único `id_bodega` / `bodega` por SKU**; el traspaso actual cambia de bodega el producto entero.
- **Solución arquitectónica requerida**: O bien modelar existencias en una tabla **`stock_bodega (id_producto, id_bodega, cantidad)`**, o bien permitir productos multi-bodega por par `(codigo_sku, id_bodega)` y hacer que `TRASPASO` descuente en origen y sume/cree en destino atómicamente.

### 11. Administración y Usuarios — `node_16928320390721957834` vs. `admin_reportes_screen.dart`
- **En Stitch**: Badge `RBAC Activo`, 2 tabs: **`Usuarios`** (tarjetas de solicitud pendiente con `Aprobar`/`Rechazar` + lista de usuarios activos) y **`Bodegas (7)`** (nombre, sector, conteo de ítems).
- **Inconsistencias / faltantes**:
  1. En el mock, Rosa Vera figura como *Asistente de Bodega* en Pantalla 7 y como *Bodeguero* en Pantalla 11 (unificar etiqueta visual a *Bodeguero / Asist. Bodega* manteniendo rol interno `ASISTENTE_BODEGA`).
  2. Tab `Bodegas (7)` debe listar todas las bodegas reales desde BD.
  3. Faltan en el mock (pero ya existen en el código actual y deben conservarse): **crear usuario, restablecer PIN, activar/desactivar usuario, crear/editar bodega, Gestor CRUD de productos y vista de Auditoría global**, además de conectar la lectura/edición de usuarios y auditoría a los endpoints reales `/api/v1/admin/*` (hoy parte de `AdminReportesScreen` solo lee SQLite local).

---

## 4. Matriz de Brechas Técnicas (Gaps Backend, SQLite y UI)

| Prioridad | Brecha identificada | Impacto en el rediseño | Qué hay que implementar |
| :-: | :--- | :--- | :--- |
| **P0** | **Stock por bodega / Traspaso parcial** | Pantalla 10 (*Traspaso*) muestra cantidad parcial (`20 kg` de `120 kg`), pero `Producto` solo tiene un `id_bodega`. | Crear tabla `stock_bodega` (o soporte SKU por bodega) + lógica atómica origen → destino en `movimiento_service.py` y `DatabaseHelper`. |
| **P0** | **Módulo de Compras multipunto y Precios (`$`)** | Pantallas 4 (*Ingreso Compras*) y 6 (*Informes → Compras*) muestran `precio_unitario`, `subtotal`, `monto_total`, `tipo_documento` y múltiples ítems por factura/guía. | Agregar `precio_referencia` a `Producto`, tablas `compra` y `compra_detalle` (SQLite + PostgreSQL), y `POST /api/v1/compras` + `GET /api/v1/compras` (soportando encolado offline). |
| **P0** | **Sincronización bidireccional de Animales y Metadatos FEFO** | Pantallas 5, 8 y 9 dependen de `lote`, `fecha_vencimiento`, `dias_resguardo_leche` en productos y `raza`/`lote` en animales; hoy no están en PostgreSQL. | Añadir `lote`, `fecha_vencimiento`, `dias_resguardo_leche` a `Producto` (`InsumoOut`) y `raza`, `lote_sector` a `Animal` + endpoint `GET /api/v1/animales` para pull offline. |
| **P1** | **Exportación real a Excel (`.xlsx`) y PDF (`.pdf`)** | Pantalla 6 (*Informes*) tiene botones `Excel` y `PDF`. | Integrar generación local offline en Flutter (p. ej. paquetes `excel` + `pdf` + `share_plus` / guardado en Descargas) sobre los datos filtrados de SQLite. |
| **P1** | **Conexión real del Panel Admin a la API** | `AdminReportesScreen` hoy consulta/edita usuarios y auditoría solo en SQLite local en varias acciones. | Conectar `GET /api/v1/admin/usuarios`, `PATCH /api/v1/admin/usuarios/{id}`, `GET /api/v1/admin/auditoria` y crear CRUD REST de `bodegas` en backend. |
| **P1** | **Eliminar defaults peligrosos y fugas de RBAC en UI** | Auto-relleno de primer DIIO activo y guía fija `GD-2026-0842` inducen errores humanos; botones de Admin/Ingreso visibles a Operarios. | Dejar DIIO y N° Guía vacíos por defecto (validación explícita), propagar `diio` desde Ficha Animal y ocultar/deshabilitar acciones fuera del rol. |
| **P1** | **Consistencia de cola offline al descartar / ajustar** | `descartarTransaccionError` no revierte stock local; `getPendingStockDeltasByInsumo` ignora `AJUSTE` pendiente. | Al descartar un `ERROR`, revertir delta en `insumos` o re-sincronizar catálogo; incluir `AJUSTE` y `ERROR` reintentables en el cálculo de stock efectivo. |
| **P2** | **Cambio de PIN y Bodega principal del usuario** | Pantalla 7 (*Perfil*) muestra filas interactivas `Bodega principal` y `PIN de acceso`. | Persistir bodega preferida del usuario en local y añadir `PATCH /api/v1/auth/change-pin` (validando PIN actual). |
| **P2** | **Catálogo de Proveedores desde BD** | Hoy los proveedores están hardcoded en Flutter aunque `Proveedor` existe en PostgreSQL. | Exponer `GET /api/v1/proveedores` y cachear en SQLite (`proveedores`). |

---

## 5. Estado de Salud Base (Línea Base Verificada)

Todas las pruebas actuales se ejecutaron antes de iniciar el rediseño y **pasan al 100 %**:

| Suite | Comando | Resultado | Detalle |
| :--- | :--- | :---: | :--- |
| **Backend (`pytest`)** | `.venv\Scripts\pytest.exe -v` | **25 passed (2.41s)** | `test_agrostock.py` (11), `test_e2e_audit_regression.py` (4), `test_security_and_fixes.py` (10). *(1 deprecation warning menor de `pytest-asyncio` sobre `asyncio_default_fixture_loop_scope`).* |
| **Flutter Análisis Estático** | `flutter analyze` | **0 issues (1.9s)** | Sin errores ni advertencias. |
| **Flutter Tests** | `flutter test` | **14 passed** | `responsive_audit_test.dart`, `sync_transaction_test.dart`, `security_auth_test.dart`. |

### Pruebas nuevas recomendadas para blindar el rediseño
1. **Widgets del nuevo Shell y 4 Tabs**: probar `Inicio`, `Kardex`, `Stock` e `Informes` en 3 viewports (`320×568`, `390×844`, `800×1280` tablet con Sidebar) y `textScaleFactor = 1.2` sin overflows.
2. **RBAC visual por rol**: verificar que `OPERARIO` no ve acciones administrativas ni ingresos/traspasos, y que `OPERARIO_SANITARIO` sí accede a DIIO pero no a compras/admin.
3. **Traspaso parcial + Compras multipunto + Exportación**: tests unitarios en backend (`pytest`) y en `DatabaseHelper` (SQLite v10) para asegurar atomicidad, idempotencia y cero stock negativo.
4. **Resguardo de leche y FEFO**: probar bloqueo/confirmación ante fármacos vencidos y cálculo exacto de días restantes de resguardo.

---

## 6. Recomendaciones Estratégicas para Hacer de AgroStock el Mejor Control de Bodega Agrícola

1. **FEFO automático en salidas**: al seleccionar un insumo con múltiples lotes/vencimientos, sugerir por defecto el lote próximo a vencer primero y **bloquear** (o exigir doble confirmación + motivo auditado) si el lote está vencido (como Ivermectina en las alertas).
2. **Alerta activa de resguardo de leche en ordeña**: mantener el cálculo offline de vacas en resguardo, añadiendo aviso visual al intentar tratar nuevamente un animal ya en resguardo (advirtiendo si extiende los días de retiro de leche).
3. **Escáner real con cámara (QR / Code128 / EAN) + soporte bastón RFID Bluetooth**: reemplazar el visor simulado actual por lectura real con `mobile_scanner` (manteniendo entrada rápida manual/HID para lectores de manga).
4. **Compras con valorización + Costo por Centro de Costo**: al unir el módulo de `Ingreso Compras ($)` con `centro_costo` en las salidas (`Sala de Ordeña`, `Praderas`, `Ternerera`, `Clínica`), AgroStock no solo controla stock sino que entrega **costo real por potrero/área**, el dato que más valoran los administradores agrícolas.
5. **Exportación PDF/Excel lista para fiscalización SAG**: generar un reporte limpio con folios, fechas, responsable, SKU, lote y DIIO `CL-XXXXXXXXX` exportable sin conexión desde el celular.
6. **Plan de ejecución sugerido (en 3 oleadas con agentes)**:
   - **Oleada A (Datos y API)**: PostgreSQL/ORM + `migrations.py` + endpoints (`compras`, `animales`, `proveedores`, `bodegas` CRUD, `stock_bodega`/traspaso parcial, campos FEFO en `Producto`) + `pytest`.
   - **Oleada B (SQLite v10 + Servicios Flutter)**: migración SQLite v10, modelos actualizados, `SyncService` y `DatabaseHelper` + tests unitarios.
   - **Oleada C (UI Stitch `AgroStock Field`)**: implementar tema, shell responsivo (4 tabs móvil / sidebar tablet) y las 11 pantallas exactas conectadas a datos reales + pruebas de widgets/responsividad + APK release.
