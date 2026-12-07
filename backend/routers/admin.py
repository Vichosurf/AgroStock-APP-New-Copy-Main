from datetime import datetime, timezone
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from backend.database import get_db
from backend.models import Compra, CompraDetalle, Movimiento, Producto, RefreshToken, RegistroAuditoria, Rol, SyncOutbox, Usuario
from backend.mongo_outbox import get_mongo_collection
from backend.config import get_settings
from backend.schemas import ApprovalRequest, UsuarioCreate, UsuarioUpdate
from backend.security import Permission, hash_pin, normalize_rut, require_permission
from backend.seed import seed_initial_data
from backend.supabase_mirror import (
    fire_and_forget_supabase,
    is_supabase_enabled,
    mirror_user_and_audit,
    serialize_auditoria,
    serialize_usuario,
    supabase_clean_transactional_data,
    sync_all_to_supabase,
)

router = APIRouter(prefix="/api/v1/admin", tags=["Administración y Reportes"])


@router.get("/usuarios")
async def listar_usuarios(
    user: Usuario = Depends(require_permission(Permission.GESTION_USUARIOS)),
    db: AsyncSession = Depends(get_db),
):
    res = await db.execute(select(Usuario).options(selectinload(Usuario.rol)))
    usuarios = res.scalars().all()
    return [
        {
            "id_usuario": u.id_usuario,
            "identificador": u.identificador,
            "nombre_completo": u.nombre_completo,
            "rol": u.rol.nombre_rol,
            "activo": u.activo,
            "estado_aprobacion": u.estado_aprobacion,
        }
        for u in usuarios
    ]


@router.get("/usuarios/pendientes")
async def listar_usuarios_pendientes(
    user: Usuario = Depends(require_permission(Permission.GESTION_USUARIOS)),
    db: AsyncSession = Depends(get_db),
):
    res = await db.execute(
        select(Usuario)
        .options(selectinload(Usuario.rol))
        .where(Usuario.estado_aprobacion == "PENDIENTE")
        .order_by(Usuario.creado_en.asc())
    )
    return [
        {
            "id_usuario": u.id_usuario,
            "identificador": u.identificador,
            "nombre_completo": u.nombre_completo,
            "rol": u.rol.nombre_rol,
            "activo": u.activo,
            "estado_aprobacion": u.estado_aprobacion,
            "creado_en": u.creado_en.isoformat() if u.creado_en else None,
        }
        for u in res.scalars().all()
    ]


@router.post("/usuarios/{id_usuario}/aprobar")
async def aprobar_usuario(
    id_usuario: str,
    req: ApprovalRequest,
    user: Usuario = Depends(require_permission(Permission.GESTION_USUARIOS)),
    db: AsyncSession = Depends(get_db),
):
    res = await db.execute(
        select(Usuario).options(selectinload(Usuario.rol)).where(Usuario.id_usuario == id_usuario)
    )
    objetivo = res.scalar_one_or_none()
    if not objetivo:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Usuario no encontrado.")

    if req.aprobar:
        objetivo.activo = True
        objetivo.estado_aprobacion = "APROBADO"
    else:
        objetivo.activo = False
        objetivo.estado_aprobacion = "RECHAZADO"

    audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion="APROBAR_USUARIO" if req.aprobar else "RECHAZAR_USUARIO",
        entidad="usuario",
        id_entidad=objetivo.id_usuario,
        detalle={"estado_aprobacion": objetivo.estado_aprobacion},
    )
    db.add(audit)
    await db.commit()

    if is_supabase_enabled():
        fire_and_forget_supabase(
            mirror_user_and_audit(
                usuario_payload=serialize_usuario(objetivo),
                auditoria_payload=serialize_auditoria(audit),
                rol_nombre=objetivo.rol.nombre_rol if objetivo.rol else None,
            )
        )
    return {
        "id_usuario": objetivo.id_usuario,
        "activo": objetivo.activo,
        "estado_aprobacion": objetivo.estado_aprobacion,
    }


@router.post("/usuarios", status_code=status.HTTP_201_CREATED)
async def crear_usuario(
    req: UsuarioCreate,
    user: Usuario = Depends(require_permission(Permission.GESTION_USUARIOS)),
    db: AsyncSession = Depends(get_db),
):
    ident = normalize_rut(req.identificador)
    dup = await db.execute(select(Usuario).where(Usuario.identificador == ident))
    if dup.scalar_one_or_none():
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un usuario con ese identificador.",
        )

    rol = (
        await db.execute(select(Rol).where(Rol.nombre_rol == req.nombre_rol))
    ).scalar_one_or_none()
    if not rol:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Rol inválido.")

    nuevo = Usuario(
        id_rol=rol.id_rol,
        identificador=ident,
        nombre_completo=req.nombre_completo.strip(),
        pin_hash=hash_pin(req.pin),
        activo=True,
    )
    db.add(nuevo)
    await db.flush()

    audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion="CREAR_USUARIO",
        entidad="usuario",
        id_entidad=nuevo.id_usuario,
        detalle={"rol": req.nombre_rol},
    )
    db.add(audit)
    await db.commit()

    if is_supabase_enabled():
        fire_and_forget_supabase(
            mirror_user_and_audit(
                usuario_payload=serialize_usuario(nuevo),
                auditoria_payload=serialize_auditoria(audit),
                rol_nombre=req.nombre_rol,
            )
        )
    return {
        "id_usuario": nuevo.id_usuario,
        "identificador": nuevo.identificador,
        "nombre_completo": nuevo.nombre_completo,
        "rol": req.nombre_rol,
        "activo": nuevo.activo,
        "estado_aprobacion": nuevo.estado_aprobacion,
    }


@router.patch("/usuarios/{id_usuario}")
async def actualizar_usuario(
    id_usuario: str,
    req: UsuarioUpdate,
    user: Usuario = Depends(require_permission(Permission.GESTION_USUARIOS)),
    db: AsyncSession = Depends(get_db),
):
    res = await db.execute(
        select(Usuario).options(selectinload(Usuario.rol)).where(Usuario.id_usuario == id_usuario)
    )
    objetivo = res.scalar_one_or_none()
    if not objetivo:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Usuario no encontrado.")

    current_role = objetivo.rol.nombre_rol if objetivo.rol else None
    if objetivo.id_usuario == user.id_usuario and (
        req.activo is False
        or (req.nombre_rol is not None and req.nombre_rol != current_role)
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="No puedes desactivar o degradar tu propia cuenta.",
        )

    should_revoke_tokens = False
    if req.nombre_completo is not None:
        objetivo.nombre_completo = req.nombre_completo.strip()
    if req.activo is not None:
        objetivo.activo = req.activo
        if req.activo is False:
            should_revoke_tokens = True
    if req.pin is not None:
        objetivo.pin_hash = hash_pin(req.pin)
        should_revoke_tokens = True
    if req.nombre_rol is not None:
        rol = (
            await db.execute(select(Rol).where(Rol.nombre_rol == req.nombre_rol))
        ).scalar_one_or_none()
        if not rol:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Rol inválido.")
        if rol.id_rol != objetivo.id_rol:
            should_revoke_tokens = True
        objetivo.id_rol = rol.id_rol

    if should_revoke_tokens:
        await db.execute(
            update(RefreshToken)
            .where(
                RefreshToken.id_usuario == objetivo.id_usuario,
                RefreshToken.revoked.is_(False),
            )
            .values(revoked=True)
        )

    audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion="ACTUALIZAR_USUARIO",
        entidad="usuario",
        id_entidad=objetivo.id_usuario,
        detalle={"activo": objetivo.activo},
    )
    db.add(audit)
    await db.commit()

    updated_role_name = req.nombre_rol or (objetivo.rol.nombre_rol if objetivo.rol else None)
    if is_supabase_enabled():
        fire_and_forget_supabase(
            mirror_user_and_audit(
                usuario_payload=serialize_usuario(objetivo),
                auditoria_payload=serialize_auditoria(audit),
                rol_nombre=updated_role_name,
            )
        )
    return {"id_usuario": objetivo.id_usuario, "activo": objetivo.activo}


@router.get("/auditoria")
async def consultar_auditoria(
    limit: int = Query(100, ge=1, le=500),
    user: Usuario = Depends(require_permission(Permission.CONSULTAR_BITACORA_GLOBAL)),
    db: AsyncSession = Depends(get_db),
):
    stmt = (
        select(RegistroAuditoria)
        .order_by(RegistroAuditoria.creado_en.desc())
        .limit(limit)
    )
    rows = (await db.execute(stmt)).scalars().all()
    return [
        {
            "id_auditoria": a.id_auditoria,
            "id_usuario": a.id_usuario,
            "accion": a.accion,
            "entidad": a.entidad,
            "id_entidad": a.id_entidad,
            "creado_en": a.creado_en.isoformat() if a.creado_en else None,
            "detalle": a.detalle,
        }
        for a in rows
    ]


@router.get("/reportes/stock")
async def reporte_stock(
    user: Usuario = Depends(require_permission(Permission.CONSULTAR_BITACORA_GLOBAL)),
    db: AsyncSession = Depends(get_db),
):
    res = await db.execute(
        select(Producto)
        .options(selectinload(Producto.categoria), selectinload(Producto.bodega))
        .where(Producto.activo.is_(True))
        .order_by(Producto.descripcion.asc())
    )
    productos = res.scalars().all()
    items = [
        {
            "id_producto": p.id_producto,
            "codigo_sku": p.codigo_sku,
            "descripcion": p.descripcion,
            "categoria": p.categoria.nombre_categoria,
            "bodega": p.bodega.nombre_ubicacion,
            "stock_actual": float(p.stock_actual),
            "stock_minimo": float(p.stock_minimo),
            "unidad_medida": p.unidad_medida,
            "alerta_bajo_stock": float(p.stock_actual) <= float(p.stock_minimo),
        }
        for p in productos
    ]
    return {
        "generado_en_utc": datetime.now(timezone.utc).isoformat(),
        "total_productos": len(items),
        "alertas_bajo_stock": sum(1 for i in items if i["alerta_bajo_stock"]),
        "items": items,
    }


@router.post("/sync-supabase")
async def sincronizar_supabase_manual(
    user: Usuario = Depends(require_permission(Permission.CONSULTAR_BITACORA_GLOBAL)),
    db: AsyncSession = Depends(get_db),
):
    """Sincroniza manualmente todas las tablas de PostgreSQL (Railway) hacia Supabase."""
    counts = await sync_all_to_supabase(db)
    return {
        "status": "ok" if counts else "disabled",
        "tablas_sincronizadas": counts,
    }


@router.post("/reset-transacciones")
async def limpiar_datos_transaccionales_endpoint(
    confirm: bool = False,
    user: Usuario = Depends(require_permission(Permission.RESET_SISTEMA)),
    db: AsyncSession = Depends(get_db),
):
    """
    Limpia movimientos, sync_outbox, refresh_token y registro_auditoria en PostgreSQL,
    MongoDB Atlas y Supabase Mirror, conservando los 4 roles, los 4 usuarios base
    y restableciendo el catálogo limpio para pruebas de funcionamiento y rendimiento.
    """
    if not get_settings().ALLOW_ADMIN_RESET:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="El reset del sistema está deshabilitado en este entorno.",
        )
    if not confirm:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Debe confirmar la operación con ?confirm=true.",
        )
    await db.execute(delete(SyncOutbox))
    await db.execute(delete(Movimiento))
    await db.execute(delete(CompraDetalle))
    await db.execute(delete(Compra))
    await db.execute(delete(RegistroAuditoria))
    await db.execute(delete(RefreshToken))

    core_ruts = {"14821903K", "151112223", "162223334", "173334445"}
    await db.execute(delete(Usuario).where(Usuario.identificador.not_in(core_ruts)))
    await db.commit()

    # Re-sembrar valores base de stock y catálogo limpio
    await seed_initial_data(db)

    # Limpiar colección sync_events en MongoDB Atlas si está configurada
    mongo_deleted = 0
    col = get_mongo_collection()
    if col is not None:
        try:
            res_m = col.delete_many({})
            mongo_deleted = getattr(res_m, "deleted_count", 0)
        except Exception:
            pass

    if is_supabase_enabled():
        await supabase_clean_transactional_data()
        fire_and_forget_supabase(sync_all_to_supabase())

    return {
        "status": "ok",
        "mensaje": "Bases de datos limpiadas y listas para pruebas.",
        "mongo_eventos_eliminados": mongo_deleted,
    }
