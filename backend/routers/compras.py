from datetime import datetime, timezone
import uuid

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from backend.database import get_db
from backend.models import (
    Compra,
    CompraDetalle,
    Movimiento,
    Producto,
    Proveedor,
    RegistroAuditoria,
    SyncOutbox,
    Usuario,
)
from backend.mongo_outbox import build_event_document
from backend.schemas import CompraCreate
from backend.security import Permission, require_permission

router = APIRouter(tags=["Compras y Recepción"])


def _item_tx_id(base_tx: str | None, idx: int) -> str:
    """Genera un UUID válido y único por ítem de compra para Movimiento y SyncOutbox."""
    if not base_tx:
        return str(uuid.uuid4())
    if idx == 0:
        try:
            return str(uuid.UUID(base_tx))
        except ValueError:
            pass
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"agrostock-compra:{base_tx}:{idx}"))


@router.post("/api/v1/compras", status_code=status.HTTP_201_CREATED)
async def registrar_compra(
    req: CompraCreate,
    user: Usuario = Depends(require_permission(Permission.INGRESO_DOCUMENTO)),
    db: AsyncSession = Depends(get_db),
):
    folio = req.numero_folio.strip()
    if not folio:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El número de folio o documento no puede estar vacío.",
        )

    proveedor_nombre = req.proveedor_nombre.strip()
    if not proveedor_nombre:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El nombre del proveedor no puede estar vacío.",
        )

    tipo_doc = req.tipo_documento.strip().upper() or "GUIA_DESPACHO"

    if req.id_proveedor is not None:
        prov = (
            await db.execute(
                select(Proveedor).where(
                    Proveedor.id_proveedor == req.id_proveedor,
                    Proveedor.activo.is_(True),
                )
            )
        ).scalar_one_or_none()
        if not prov:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Proveedor no encontrado o inactivo.",
            )

    if req.id_transaccion_local:
        first_tx = _item_tx_id(req.id_transaccion_local, 0)
        dup_mov = (
            await db.execute(
                select(Movimiento).where(Movimiento.id_transaccion_local == first_tx)
            )
        ).scalar_one_or_none()
        if dup_mov:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="La compra con ese id_transaccion_local ya fue procesada.",
            )

    # Validar y cargar todos los productos activos involucrados
    product_ids = {item.id_producto for item in req.items}
    prods_rows = (
        await db.execute(
            select(Producto).where(
                Producto.id_producto.in_(product_ids),
                Producto.activo.is_(True),
            )
        )
    ).scalars().all()
    prod_map = {p.id_producto: p for p in prods_rows}
    missing = [pid for pid in product_ids if pid not in prod_map]
    if missing:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Producto(s) no encontrado(s) o inactivo(s): {missing}",
        )

    now = datetime.now(timezone.utc)
    subtotals = [
        round(float(item.cantidad) * float(item.costo_unitario), 2)
        for item in req.items
    ]
    monto_total = round(sum(subtotals), 2)

    compra = Compra(
        id_usuario=user.id_usuario,
        id_proveedor=req.id_proveedor,
        proveedor_nombre=proveedor_nombre,
        tipo_documento=tipo_doc,
        numero_folio=folio,
        monto_total=monto_total,
        creado_en=now,
    )
    db.add(compra)
    await db.flush()

    for idx, (item, subtotal) in enumerate(zip(req.items, subtotals)):
        prod = prod_map[item.id_producto]
        detalle = CompraDetalle(
            id_compra=compra.id_compra,
            id_producto=prod.id_producto,
            cantidad=item.cantidad,
            unidad_medida=prod.unidad_medida,
            costo_unitario=item.costo_unitario,
            subtotal=subtotal,
        )
        db.add(detalle)

        upd_values: dict = {"stock_actual": Producto.stock_actual + item.cantidad}
        if item.costo_unitario > 0:
            upd_values["precio_referencia"] = item.costo_unitario
        if item.lote and item.lote.strip():
            upd_values["lote"] = item.lote.strip()
        if item.fecha_vencimiento and item.fecha_vencimiento.strip():
            upd_values["fecha_vencimiento"] = item.fecha_vencimiento.strip()
        await db.execute(
            update(Producto)
            .where(Producto.id_producto == prod.id_producto)
            .values(**upd_values)
        )

        mov_tx_id = _item_tx_id(req.id_transaccion_local, idx)
        mov = Movimiento(
            id_transaccion_local=mov_tx_id,
            id_usuario=user.id_usuario,
            id_producto=prod.id_producto,
            id_proveedor=req.id_proveedor,
            tipo_operacion="INGRESO",
            cantidad=item.cantidad,
            requiere_diio=False,
            documento_referencia=folio,
            observacion=f"{tipo_doc} {folio} · {proveedor_nombre}",
            recibido_en=now,
            estado_sincronizacion="PROCESADO",
        )
        db.add(mov)
        await db.flush()

        event_doc = build_event_document(
            id_transaccion_local=mov_tx_id,
            event_type="MOVEMENT_ACCEPTED",
            id_producto=prod.id_producto,
            tipo_operacion="INGRESO",
            cantidad=item.cantidad,
            diio=None,
        )
        outbox = SyncOutbox(
            id_movimiento=mov.id_movimiento,
            id_transaccion_local=mov_tx_id,
            documento_json=event_doc,
            estado="PENDIENTE",
            intentos=0,
        )
        db.add(outbox)

    audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion="COMPRA_INGRESO",
        entidad="compra",
        id_entidad=compra.id_compra,
        detalle={
            "proveedor_nombre": proveedor_nombre,
            "tipo_documento": tipo_doc,
            "numero_folio": folio,
            "monto_total": monto_total,
            "items_count": len(req.items),
        },
    )
    db.add(audit)
    await db.commit()

    return {
        "id_compra": compra.id_compra,
        "proveedor_nombre": compra.proveedor_nombre,
        "tipo_documento": compra.tipo_documento,
        "numero_folio": compra.numero_folio,
        "monto_total": float(compra.monto_total),
        "items_count": len(req.items),
        "creado_en": compra.creado_en.isoformat(),
        "estado": "PROCESADO",
    }


@router.get("/api/v1/compras")
async def listar_compras(
    limit: int = 50,
    mes: str | None = None,
    user: Usuario = Depends(require_permission(Permission.INGRESO_DOCUMENTO)),
    db: AsyncSession = Depends(get_db),
):
    stmt = (
        select(Compra)
        .options(selectinload(Compra.detalles))
        .order_by(Compra.creado_en.desc())
        .limit(min(max(limit, 1), 200))
    )

    if mes:
        try:
            year_s, month_s = mes.strip().split("-")
            year, month = int(year_s), int(month_s)
            if not (1900 <= year <= 2100) or not (1 <= month <= 12):
                raise ValueError
            start_dt = datetime(year, month, 1, tzinfo=timezone.utc)
            end_dt = (
                datetime(year + 1, 1, 1, tzinfo=timezone.utc)
                if month == 12
                else datetime(year, month + 1, 1, tzinfo=timezone.utc)
            )
        except ValueError:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Parámetro 'mes' inválido. Formato esperado: YYYY-MM.",
            )
        stmt = stmt.where(Compra.creado_en >= start_dt, Compra.creado_en < end_dt)

    rows = (await db.execute(stmt)).scalars().all()
    return [
        {
            "id_compra": c.id_compra,
            "id_usuario": c.id_usuario,
            "id_proveedor": c.id_proveedor,
            "proveedor_nombre": c.proveedor_nombre,
            "tipo_documento": c.tipo_documento,
            "numero_folio": c.numero_folio,
            "monto_total": float(c.monto_total),
            "items_count": len(c.detalles),
            "creado_en": c.creado_en.isoformat() if c.creado_en else None,
        }
        for c in rows
    ]
