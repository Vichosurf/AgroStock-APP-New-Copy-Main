import asyncio
from datetime import datetime
import logging
import re
from typing import Any

import httpx
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from backend.config import get_settings
from backend.database import get_session_maker
from backend.models import (
    Animal,
    Bodega,
    Categoria,
    Movimiento,
    Producto,
    Proveedor,
    RegistroAuditoria,
    Rol,
    SyncOutbox,
    Usuario,
)

logger = logging.getLogger("agrostock.supabase")

_MISSING_COL_RE = re.compile(r"Could not find the '([^']+)' column")
_UNSUPPORTED_COLS: dict[str, set[str]] = {}

_SUPABASE_MAX_ATTEMPTS = 3
_SUPABASE_BACKOFF_BASE = 0.5
_mirror_stats: dict[str, int] = {"ok": 0, "fallos": 0, "reintentos": 0}


def get_supabase_mirror_stats() -> dict[str, int]:
    """Contadores en memoria de la réplica hacia Supabase."""
    return dict(_mirror_stats)


def reset_supabase_mirror_stats() -> None:
    for k in _mirror_stats:
        _mirror_stats[k] = 0


def _iso(dt: datetime | None) -> str | None:
    return dt.isoformat() if dt is not None else None


def is_supabase_enabled() -> bool:
    settings = get_settings()
    return bool(settings.SUPABASE_URL and settings.SUPABASE_KEY)


def _build_headers(settings) -> dict[str, str]:
    key = settings.SUPABASE_KEY or ""
    headers: dict[str, str] = {
        "apikey": key,
        "Content-Type": "application/json",
        "Prefer": "resolution=merge-duplicates,return=minimal",
    }
    if key.startswith("eyJ"):
        headers["Authorization"] = f"Bearer {key}"
    return headers


def _strip_unsupported_columns(table: str, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    excluded = _UNSUPPORTED_COLS.get(table)
    if not excluded:
        return [dict(r) for r in rows]
    return [{k: v for k, v in r.items() if k not in excluded} for r in rows]


async def supabase_fetch_map(
    table: str,
    key_col: str,
    val_col: str,
) -> dict[Any, Any]:
    """Obtiene un diccionario {row[key_col]: row[val_col]} desde una tabla de Supabase."""
    settings = get_settings()
    if not settings.SUPABASE_URL or not settings.SUPABASE_KEY:
        return {}

    base_url = settings.SUPABASE_URL.rstrip("/")
    url = f"{base_url}/rest/v1/{table}"
    headers = _build_headers(settings)
    headers.pop("Prefer", None)

    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.get(
                url,
                params={"select": f"{key_col},{val_col}"},
                headers=headers,
            )
            if resp.status_code == 200:
                data = resp.json()
                return {row[key_col]: row[val_col] for row in data if key_col in row and val_col in row}
    except Exception:
        pass
    return {}


async def supabase_upsert(
    table: str,
    records: dict[str, Any] | list[dict[str, Any]],
    on_conflict: str,
) -> bool:
    """Upsert con hasta 3 intentos y backoff exponencial ante errores de red o HTTP 5xx."""
    settings = get_settings()
    if not settings.SUPABASE_URL or not settings.SUPABASE_KEY:
        return False
    for attempt in range(_SUPABASE_MAX_ATTEMPTS):
        result = await _supabase_upsert_once(table, records, on_conflict)
        if result is True:
            _mirror_stats["ok"] += 1
            return True
        if result is False:
            _mirror_stats["fallos"] += 1
            return False
        # result is None -> error transitorio (red / 5xx)
        if attempt < _SUPABASE_MAX_ATTEMPTS - 1:
            _mirror_stats["reintentos"] += 1
            await asyncio.sleep(_SUPABASE_BACKOFF_BASE * (2 ** attempt))
    _mirror_stats["fallos"] += 1
    return False


async def _supabase_upsert_once(
    table: str,
    records: dict[str, Any] | list[dict[str, Any]],
    on_conflict: str,
) -> bool | None:
    """
    Envía un upsert idempotente a la API REST (PostgREST) de Supabase.
    Si la tabla en Supabase no tiene alguna columna opcional (PGRST204),
    la descarta automáticamente y reintenta.
    """
    settings = get_settings()
    if not settings.SUPABASE_URL or not settings.SUPABASE_KEY:
        return False

    raw_payload = records if isinstance(records, list) else [records]
    if not raw_payload:
        return True

    base_url = settings.SUPABASE_URL.rstrip("/")
    url = f"{base_url}/rest/v1/{table}"
    headers = _build_headers(settings)

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            for _ in range(8):
                payload = _strip_unsupported_columns(table, raw_payload)
                resp = await client.post(
                    url,
                    params={"on_conflict": on_conflict},
                    headers=headers,
                    json=payload,
                )
                if resp.status_code < 400:
                    return True

                text = resp.text
                match = _MISSING_COL_RE.search(text)
                if resp.status_code == 400 and match:
                    missing_col = match.group(1)
                    _UNSUPPORTED_COLS.setdefault(table, set()).add(missing_col)
                    logger.info(
                        "Tabla '%s' en Supabase no tiene columna '%s'; omitiendo columna y reintentando.",
                        table,
                        missing_col,
                    )
                    continue

                if resp.status_code == 409 and "23505" in text:
                    # Conflicto en otra constraint UNIQUE (ej. nombre_rol o codigo_sku):
                    # intentar fila por fila ignorando duplicados ya existentes
                    await _upsert_row_by_row(client, url, headers, table, payload, on_conflict)
                    return True

                logger.warning(
                    "Supabase upsert en tabla '%s' devolvió HTTP %s: %s",
                    table,
                    resp.status_code,
                    text[:250],
                )
                if resp.status_code >= 500:
                    return None
                return False
            return False
    except Exception as exc:
        logger.warning(
            "No se pudo replicar hacia Supabase (%s): %s",
            table,
            type(exc).__name__,
        )
        return None


async def _upsert_row_by_row(
    client: httpx.AsyncClient,
    url: str,
    headers: dict[str, str],
    table: str,
    payload: list[dict[str, Any]],
    on_conflict: str,
) -> None:
    for row in payload:
        resp = await client.post(
            url,
            params={"on_conflict": on_conflict},
            headers=headers,
            json=[row],
        )
        if resp.status_code == 409 and "23505" in resp.text:
            # Si la fila ya existe con distinto ID (por ejemplo nombre_rol o codigo_sku),
            # hacer PATCH por la columna única natural
            unique_fallbacks = {
                "rol": "nombre_rol",
                "categoria": "nombre_categoria",
                "producto": "codigo_sku",
                "usuario": "identificador",
                "animal": "diio",
                "proveedor": "identificador",
            }
            nat_col = unique_fallbacks.get(table)
            if nat_col and nat_col in row:
                patch_body = {k: v for k, v in row.items() if k != on_conflict}
                await client.patch(
                    url,
                    params={nat_col: f"eq.{row[nat_col]}"},
                    headers=headers,
                    json=patch_body,
                )


def fire_and_forget_supabase(coro) -> None:
    """Ejecuta una corrutina de sincronización con Supabase en segundo plano sin bloquear la respuesta."""
    try:
        loop = asyncio.get_running_loop()
        loop.create_task(coro)
    except RuntimeError:
        pass


def serialize_rol(r: Rol) -> dict[str, Any]:
    return {
        "id_rol": r.id_rol,
        "nombre_rol": r.nombre_rol,
        "descripcion": r.descripcion,
    }


def serialize_usuario(u: Usuario) -> dict[str, Any]:
    return {
        "id_usuario": u.id_usuario,
        "id_rol": u.id_rol,
        "identificador": u.identificador,
        "nombre_completo": u.nombre_completo,
        "pin_hash": "[REDACTED_IN_MIRROR]",
        "activo": u.activo,
        "estado_aprobacion": u.estado_aprobacion,
        "failed_attempts": u.failed_attempts,
        "locked_until": _iso(u.locked_until),
        "creado_en": _iso(u.creado_en),
    }


def serialize_bodega(b: Bodega) -> dict[str, Any]:
    return {
        "id_bodega": b.id_bodega,
        "nombre_ubicacion": b.nombre_ubicacion,
        "sector_predio": b.sector_predio,
        "activo": b.activo,
    }


def serialize_categoria(c: Categoria) -> dict[str, Any]:
    return {
        "id_categoria": c.id_categoria,
        "nombre_categoria": c.nombre_categoria,
        "exige_trazabilidad": c.exige_trazabilidad,
    }


def serialize_producto(p: Producto) -> dict[str, Any]:
    return {
        "id_producto": p.id_producto,
        "id_bodega": p.id_bodega,
        "id_categoria": p.id_categoria,
        "codigo_sku": p.codigo_sku,
        "descripcion": p.descripcion,
        "detalle_tecnico": p.detalle_tecnico,
        "stock_actual": float(p.stock_actual),
        "stock_minimo": float(p.stock_minimo),
        "unidad_medida": p.unidad_medida,
        "precio_referencia": float(p.precio_referencia or 0.0),
        "lote": p.lote,
        "fecha_vencimiento": p.fecha_vencimiento,
        "dias_resguardo_leche": int(p.dias_resguardo_leche or 0),
        "activo": p.activo,
    }


def serialize_animal(a: Animal) -> dict[str, Any]:
    return {
        "id_animal": a.id_animal,
        "diio": a.diio,
        "estado": a.estado,
        "raza": a.raza,
        "lote_sector": a.lote_sector,
    }


def serialize_proveedor(p: Proveedor) -> dict[str, Any]:
    return {
        "id_proveedor": p.id_proveedor,
        "identificador": p.identificador,
        "razon_social": p.razon_social,
        "activo": p.activo,
    }


def serialize_movimiento(m: Movimiento) -> dict[str, Any]:
    return {
        "id_movimiento": m.id_movimiento,
        "id_transaccion_local": m.id_transaccion_local,
        "id_usuario": m.id_usuario,
        "id_producto": m.id_producto,
        "id_animal": m.id_animal,
        "id_proveedor": m.id_proveedor,
        "id_bodega_destino": m.id_bodega_destino,
        "tipo_operacion": m.tipo_operacion,
        "cantidad": float(m.cantidad),
        "requiere_diio": m.requiere_diio,
        "documento_referencia": m.documento_referencia,
        "observacion": m.observacion,
        "fecha_hora_cliente": _iso(m.fecha_hora_cliente),
        "recibido_en": _iso(m.recibido_en),
        "estado_sincronizacion": m.estado_sincronizacion,
    }


def serialize_auditoria(a: RegistroAuditoria) -> dict[str, Any]:
    return {
        "id_auditoria": a.id_auditoria,
        "id_usuario": a.id_usuario,
        "accion": a.accion,
        "entidad": a.entidad,
        "id_entidad": a.id_entidad,
        "creado_en": _iso(a.creado_en),
        "detalle": a.detalle or {},
    }


def serialize_outbox(o: SyncOutbox) -> dict[str, Any]:
    return {
        "id_evento": o.id_evento,
        "id_movimiento": o.id_movimiento,
        "id_transaccion_local": o.id_transaccion_local,
        "documento_json": o.documento_json or {},
        "estado": o.estado,
        "intentos": o.intentos,
        "last_error_code": o.last_error_code,
        "creado_en": _iso(o.creado_en),
        "procesado_en": _iso(o.procesado_en),
    }


async def _remap_rol_id_if_needed(usuario_payload: dict[str, Any], rol_nombre: str | None = None) -> dict[str, Any]:
    payload = dict(usuario_payload)
    if rol_nombre:
        sb_roles = await supabase_fetch_map("rol", "nombre_rol", "id_rol")
        if rol_nombre in sb_roles:
            payload["id_rol"] = sb_roles[rol_nombre]
    return payload


async def mirror_movimiento_bundle(
    *,
    producto_payload: dict[str, Any],
    movimiento_payload: dict[str, Any],
    auditoria_payload: dict[str, Any],
    outbox_payload: dict[str, Any],
    usuario_payload: dict[str, Any] | None = None,
    rol_nombre: str | None = None,
) -> None:
    """Replica usuario (si se provee), producto actualizado, movimiento, auditoría y outbox hacia Supabase."""
    if not is_supabase_enabled():
        return
    if usuario_payload is not None:
        u_pay = await _remap_rol_id_if_needed(usuario_payload, rol_nombre)
        await supabase_upsert("usuario", u_pay, "id_usuario")
    await supabase_upsert("producto", producto_payload, "id_producto")
    await supabase_upsert("movimiento", movimiento_payload, "id_movimiento")
    await supabase_upsert("registro_auditoria", auditoria_payload, "id_auditoria")
    await supabase_upsert("sync_outbox", outbox_payload, "id_evento")


async def mirror_user_and_audit(
    *,
    usuario_payload: dict[str, Any],
    auditoria_payload: dict[str, Any],
    rol_nombre: str | None = None,
) -> None:
    """Replica usuario y registro de auditoría hacia Supabase en orden de clave foránea."""
    if not is_supabase_enabled():
        return
    u_pay = await _remap_rol_id_if_needed(usuario_payload, rol_nombre)
    await supabase_upsert("usuario", u_pay, "id_usuario")
    await supabase_upsert("registro_auditoria", auditoria_payload, "id_auditoria")


async def mirror_product_and_audit(
    *,
    producto_payload: dict[str, Any],
    auditoria_payload: dict[str, Any],
    bodega_nombre: str | None = None,
    categoria_nombre: str | None = None,
) -> None:
    """Replica producto y registro de auditoría hacia Supabase remapeando FK si difieren."""
    if not is_supabase_enabled():
        return
    p_pay = dict(producto_payload)
    if bodega_nombre:
        sb_bods = await supabase_fetch_map("bodega", "nombre_ubicacion", "id_bodega")
        if bodega_nombre in sb_bods:
            p_pay["id_bodega"] = sb_bods[bodega_nombre]
    if categoria_nombre:
        sb_cats = await supabase_fetch_map("categoria", "nombre_categoria", "id_categoria")
        if categoria_nombre in sb_cats:
            p_pay["id_categoria"] = sb_cats[categoria_nombre]
    await supabase_upsert("producto", p_pay, "id_producto")
    await supabase_upsert("registro_auditoria", auditoria_payload, "id_auditoria")


async def sync_all_to_supabase(db: AsyncSession | None = None) -> dict[str, int]:
    """
    Sincroniza todas las tablas de PostgreSQL principal (Railway) hacia Supabase
    respetando el orden de claves foráneas y mapeando IDs de catálogos si difieren.
    """
    if not is_supabase_enabled():
        return {}

    if db is None:
        session_maker = get_session_maker()
        async with session_maker() as session:
            return await _sync_all_with_session(session)
    return await _sync_all_with_session(db)


async def _sync_all_with_session(db: AsyncSession) -> dict[str, int]:
    counts: dict[str, int] = {}

    # 1. Roles
    roles = (await db.execute(select(Rol))).scalars().all()
    local_rol_id_to_name = {r.id_rol: r.nombre_rol for r in roles}
    if roles:
        await supabase_upsert("rol", [serialize_rol(r) for r in roles], "id_rol")
    sb_rol_name_to_id = await supabase_fetch_map("rol", "nombre_rol", "id_rol")
    counts["rol"] = len(roles)

    # 2. Usuarios (ajustando id_rol al que exista en Supabase si nombre_rol ya tenía otro id_rol)
    usuarios = (await db.execute(select(Usuario))).scalars().all()
    u_payloads = []
    for u in usuarios:
        up = serialize_usuario(u)
        rname = local_rol_id_to_name.get(u.id_rol)
        if rname and rname in sb_rol_name_to_id:
            up["id_rol"] = sb_rol_name_to_id[rname]
        u_payloads.append(up)
    if u_payloads:
        ok = await supabase_upsert("usuario", u_payloads, "id_usuario")
        counts["usuario"] = len(u_payloads) if ok else 0
    else:
        counts["usuario"] = 0

    # 3. Bodegas y Categorías
    bodegas = (await db.execute(select(Bodega))).scalars().all()
    local_bod_id_to_name = {b.id_bodega: b.nombre_ubicacion for b in bodegas}
    if bodegas:
        await supabase_upsert("bodega", [serialize_bodega(b) for b in bodegas], "id_bodega")
    sb_bod_name_to_id = await supabase_fetch_map("bodega", "nombre_ubicacion", "id_bodega")
    counts["bodega"] = len(bodegas)

    categorias = (await db.execute(select(Categoria))).scalars().all()
    local_cat_id_to_name = {c.id_categoria: c.nombre_categoria for c in categorias}
    if categorias:
        await supabase_upsert("categoria", [serialize_categoria(c) for c in categorias], "id_categoria")
    sb_cat_name_to_id = await supabase_fetch_map("categoria", "nombre_categoria", "id_categoria")
    counts["categoria"] = len(categorias)

    # 4. Productos
    productos = (await db.execute(select(Producto))).scalars().all()
    local_prod_id_to_sku = {p.id_producto: p.codigo_sku for p in productos}
    p_payloads = []
    for p in productos:
        pp = serialize_producto(p)
        bname = local_bod_id_to_name.get(p.id_bodega)
        cname = local_cat_id_to_name.get(p.id_categoria)
        if bname and bname in sb_bod_name_to_id:
            pp["id_bodega"] = sb_bod_name_to_id[bname]
        if cname and cname in sb_cat_name_to_id:
            pp["id_categoria"] = sb_cat_name_to_id[cname]
        p_payloads.append(pp)
    if p_payloads:
        ok = await supabase_upsert("producto", p_payloads, "id_producto")
        counts["producto"] = len(p_payloads) if ok else 0
    else:
        counts["producto"] = 0
    sb_sku_to_prod_id = await supabase_fetch_map("producto", "codigo_sku", "id_producto")

    # 5. Animales y Proveedores
    animales = (await db.execute(select(Animal))).scalars().all()
    if animales:
        await supabase_upsert("animal", [serialize_animal(a) for a in animales], "id_animal")
    counts["animal"] = len(animales)

    proveedores = (await db.execute(select(Proveedor))).scalars().all()
    if proveedores:
        await supabase_upsert("proveedor", [serialize_proveedor(pr) for pr in proveedores], "id_proveedor")
    counts["proveedor"] = len(proveedores)

    # 6. Movimientos
    movimientos = (await db.execute(select(Movimiento))).scalars().all()
    m_payloads = []
    for m in movimientos:
        mp = serialize_movimiento(m)
        sku = local_prod_id_to_sku.get(m.id_producto)
        if sku and sku in sb_sku_to_prod_id:
            mp["id_producto"] = sb_sku_to_prod_id[sku]
        m_payloads.append(mp)
    if m_payloads:
        ok = await supabase_upsert("movimiento", m_payloads, "id_movimiento")
        counts["movimiento"] = len(m_payloads) if ok else 0
    else:
        counts["movimiento"] = 0

    # 7. Registro de Auditoría
    auditorias = (await db.execute(select(RegistroAuditoria))).scalars().all()
    if auditorias:
        ok = await supabase_upsert(
            "registro_auditoria",
            [serialize_auditoria(a) for a in auditorias],
            "id_auditoria",
        )
        counts["registro_auditoria"] = len(auditorias) if ok else 0
    else:
        counts["registro_auditoria"] = 0

    # 8. Sync Outbox
    outboxes = (await db.execute(select(SyncOutbox))).scalars().all()
    if outboxes:
        ok = await supabase_upsert(
            "sync_outbox",
            [serialize_outbox(o) for o in outboxes],
            "id_evento",
        )
        counts["sync_outbox"] = len(outboxes) if ok else 0
    else:
        counts["sync_outbox"] = 0

    return counts


async def supabase_clean_transactional_data() -> bool:
    """Elimina los registros transaccionales (sync_outbox, movimiento, registro_auditoria) en Supabase."""
    settings = get_settings()
    if not settings.SUPABASE_URL or not settings.SUPABASE_KEY:
        return False

    base_url = settings.SUPABASE_URL.rstrip("/")
    headers = _build_headers(settings)
    headers.pop("Prefer", None)

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            for tbl, pk in [
                ("sync_outbox", "id_evento"),
                ("movimiento", "id_movimiento"),
                ("registro_auditoria", "id_auditoria"),
            ]:
                await client.delete(
                    f"{base_url}/rest/v1/{tbl}",
                    params={pk: "not.is.null"},
                    headers=headers,
                )
            await client.delete(
                f"{base_url}/rest/v1/usuario",
                params={"identificador": "not.in.(14821903K,151112223,162223334,173334445)"},
                headers=headers,
            )
        return True
    except Exception:
        return False
