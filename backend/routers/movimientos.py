from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from backend.database import get_db
from backend.models import Movimiento, SyncOutbox, Usuario
from backend.supabase_mirror import get_supabase_mirror_stats
from backend.mongo_outbox import process_outbox_pending
from backend.schemas import BatchSyncRequest, MovimientoItemIn
from backend.security import Permission, get_current_user, has_permission, require_permission
from backend.services.movimiento_service import procesar_movimiento_transaccional

router = APIRouter(tags=["Movimientos y Sincronización"])


@router.post("/api/v1/movimientos", status_code=status.HTTP_201_CREATED)
async def crear_movimiento(
    item: MovimientoItemIn,
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await procesar_movimiento_transaccional(db, user, item)


@router.post("/api/v1/sync/batch", status_code=status.HTTP_200_OK)
async def sincronizar_lote(
    batch: BatchSyncRequest,
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    # Extraer valores escalares ANTES de cualquier rollback (evita MissingGreenlet en SQLAlchemy Async)
    actor_id = user.id_usuario
    actor_role = user.rol.nombre_rol

    procesados = []
    rechazados = []

    for tx in batch.transacciones:
        try:
            res = await procesar_movimiento_transaccional(
                db,
                user,
                tx,
                actor_id=actor_id,
                actor_role=actor_role,
            )
            procesados.append(res)
        except HTTPException as he:
            await db.rollback()
            rechazados.append(
                {
                    "client_transaction_id": tx.id_transaccion_local or tx.client_transaction_id,
                    "status_code": he.status_code,
                    "detail": he.detail,
                }
            )
        except ValueError as ve:
            await db.rollback()
            rechazados.append(
                {
                    "client_transaction_id": tx.id_transaccion_local or tx.client_transaction_id,
                    "status_code": status.HTTP_422_UNPROCESSABLE_ENTITY,
                    "detail": str(ve),
                }
            )
        except Exception as exc:
            await db.rollback()
            rechazados.append(
                {
                    "client_transaction_id": tx.id_transaccion_local or tx.client_transaction_id,
                    "status_code": status.HTTP_500_INTERNAL_SERVER_ERROR,
                    "detail": f"Error interno al procesar transacción ({type(exc).__name__}).",
                }
            )

    return {
        "procesados": procesados,
        "rechazados": rechazados,
        "total_recibidos": len(batch.transacciones),
    }


@router.get("/api/v1/sync/status")
async def estado_sincronizacion(
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    pendientes = (
        await db.execute(
            select(func.count()).select_from(SyncOutbox).where(SyncOutbox.estado == "PENDIENTE")
        )
    ).scalar() or 0
    enviados = (
        await db.execute(
            select(func.count()).select_from(SyncOutbox).where(SyncOutbox.estado == "ENVIADO")
        )
    ).scalar() or 0
    return {
        "outbox_pendientes": pendientes,
        "outbox_enviados": enviados,
        "supabase_mirror": get_supabase_mirror_stats(),
    }


@router.post("/api/v1/sync/outbox/process")
async def procesar_outbox(
    user: Usuario = Depends(require_permission(Permission.CONSULTAR_BITACORA_GLOBAL)),
    db: AsyncSession = Depends(get_db),
):
    return await process_outbox_pending(db)


@router.get("/api/v1/movimientos")
async def listar_movimientos(
    limit: int = Query(50, ge=1, le=200),
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    stmt = select(Movimiento).order_by(Movimiento.recibido_en.desc()).limit(limit)
    if not has_permission(user.rol.nombre_rol, Permission.CONSULTAR_BITACORA_GLOBAL):
        stmt = stmt.where(Movimiento.id_usuario == user.id_usuario)

    res = await db.execute(stmt)
    rows = res.scalars().all()
    return [
        {
            "id_movimiento": m.id_movimiento,
            "id_transaccion_local": m.id_transaccion_local,
            "id_usuario": m.id_usuario,
            "id_producto": m.id_producto,
            "id_animal": m.id_animal,
            "tipo_operacion": m.tipo_operacion,
            "id_bodega_destino": m.id_bodega_destino,
            "cantidad": m.cantidad,
            "requiere_diio": m.requiere_diio,
            "documento_referencia": m.documento_referencia,
            "observacion": m.observacion,
            "recibido_en": m.recibido_en.isoformat() if m.recibido_en else None,
            "estado_sincronizacion": m.estado_sincronizacion,
        }
        for m in rows
    ]
