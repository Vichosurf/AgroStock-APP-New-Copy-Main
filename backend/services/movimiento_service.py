from datetime import datetime, timezone
from fastapi import HTTPException, status
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from backend.models import (
    Animal,
    Bodega,
    Movimiento,
    Producto,
    Proveedor,
    RegistroAuditoria,
    SyncOutbox,
    Usuario,
)
from backend.mongo_outbox import build_event_document
from backend.schemas import MovimientoItemIn
from backend.security import Permission, has_permission, normalize_diio
from backend.supabase_mirror import (
    fire_and_forget_supabase,
    is_supabase_enabled,
    mirror_movimiento_bundle,
    serialize_auditoria,
    serialize_movimiento,
    serialize_outbox,
    serialize_producto,
    serialize_usuario,
)


async def procesar_movimiento_transaccional(
    db: AsyncSession,
    user: Usuario,
    item: MovimientoItemIn,
    *,
    actor_id: str | None = None,
    actor_role: str | None = None,
) -> dict:
    """
    Ejecuta un movimiento de inventario de forma atómica e idempotente:
    1. Verificación de permisos RBAC en servidor según tipo de operación.
    2. Idempotencia por id_transaccion_local.
    3. Validación de producto (por id_producto con fallback a codigo_sku), categoría y DIIO normalizado.
    4. Actualización atómica de stock con protección contra stock negativo.
    5. Registro de auditoría y evento en sync_outbox.
    """
    tx_id = item.resolve_tx_id()
    prod_id: int | None = None
    try:
        prod_id = item.resolve_producto_id()
    except ValueError:
        if not item.insumo_codigo:
            raise
    tipo_op = item.resolve_tipo()
    fecha_cliente = item.resolve_fecha_cliente()
    user_id = actor_id or user.id_usuario
    role_name = actor_role or user.rol.nombre_rol

    # 1. Verificar permisos por tipo de operación antes de consultar idempotencia
    if tipo_op == "EGRESO" and not has_permission(role_name, Permission.EGRESO_GENERAL):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="No tiene permiso para registrar egresos.",
        )
    if tipo_op == "INGRESO" and not has_permission(role_name, Permission.INGRESO_DOCUMENTO):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"El perfil '{role_name}' no tiene permiso para registrar ingresos.",
        )
    if tipo_op == "AJUSTE" and not has_permission(role_name, Permission.AJUSTE_STOCK):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"El perfil '{role_name}' no tiene permiso para realizar ajustes de stock.",
        )
    if tipo_op == "TRASPASO" and not has_permission(role_name, Permission.TRASPASO_BODEGA):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"El perfil '{role_name}' no tiene permiso para realizar traspasos entre bodegas.",
        )

    # 2. Idempotencia: si ya fue procesado antes, devolver resultado previo sin tocar stock
    existing_res = await db.execute(
        select(Movimiento).where(Movimiento.id_transaccion_local == tx_id)
    )
    existing = existing_res.scalar_one_or_none()
    if existing:
        if tipo_op == "EGRESO" and not has_permission(role_name, Permission.EGRESO_DIIO):
            requiere_diio_prev = bool(existing.requiere_diio)
            if not requiere_diio_prev:
                target_prod_id = prod_id if prod_id is not None else existing.id_producto
                target_prod = (
                    await db.execute(
                        select(Producto)
                        .options(selectinload(Producto.categoria))
                        .where(Producto.id_producto == target_prod_id)
                    )
                ).scalar_one_or_none()
                if target_prod and target_prod.categoria:
                    requiere_diio_prev = bool(target_prod.categoria.exige_trazabilidad)
            if requiere_diio_prev:
                raise HTTPException(
                    status_code=status.HTTP_403_FORBIDDEN,
                    detail=f"El perfil '{role_name}' no tiene permiso para retirar insumos con trazabilidad DIIO.",
                )
        return {
            "estado": "YA_PROCESADO",
            "mensaje": "La transacción ya se encontraba registrada.",
            "client_transaction_id": tx_id,
            "id_transaccion_local": tx_id,
            "server_transaction_id": existing.id_movimiento,
        }

    if tipo_op == "INGRESO" and not (item.documento_referencia and item.documento_referencia.strip()):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="El ingreso requiere un número de guía o documento de referencia.",
        )

    # 3. Cargar producto y categoría (por id_producto y fallback por codigo_sku si difiere el ID local)
    producto = None
    if prod_id is not None:
        prod_stmt = (
            select(Producto)
            .options(selectinload(Producto.categoria))
            .where(Producto.id_producto == prod_id, Producto.activo.is_(True))
        )
        producto = (await db.execute(prod_stmt)).scalar_one_or_none()
    if not producto and item.insumo_codigo:
        sku_stmt = (
            select(Producto)
            .options(selectinload(Producto.categoria))
            .where(
                Producto.codigo_sku == item.insumo_codigo.strip().upper(),
                Producto.activo.is_(True),
            )
        )
        producto = (await db.execute(sku_stmt)).scalar_one_or_none()
    if not producto:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="El producto especificado no existe o está inactivo.",
        )
    prod_id = producto.id_producto

    requiere_diio = bool(producto.categoria.exige_trazabilidad)
    stock_disponible = float(producto.stock_actual)
    bodega_origen_id = producto.id_bodega

    # 4. Verificar permiso sanitario y DIIO si la categoría exige trazabilidad
    animal_id: str | None = None
    diio_resuelto: str | None = None
    if requiere_diio and tipo_op == "EGRESO":
        if not has_permission(role_name, Permission.EGRESO_DIIO):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"El perfil '{role_name}' no tiene permiso para retirar insumos con trazabilidad DIIO.",
            )
        if not item.diio and not item.id_animal:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="El producto exige trazabilidad sanitaria y requiere un DIIO válido.",
            )

        if item.id_animal:
            anim_stmt = select(Animal).where(Animal.id_animal == item.id_animal)
        else:
            norm_diio = normalize_diio(item.diio or "")
            anim_stmt = select(Animal).where(Animal.diio == norm_diio)

        anim_res = await db.execute(anim_stmt)
        animal = anim_res.scalar_one_or_none()
        if not animal:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"No se encontró ningún animal registrado con DIIO {item.diio or item.id_animal}.",
            )
        if animal.estado != "ACTIVO":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"El animal {animal.diio} se encuentra INACTIVO.",
            )
        animal_id = animal.id_animal
        diio_resuelto = animal.diio

    # Validar proveedor si viene informado
    if item.id_proveedor is not None:
        prov_res = await db.execute(
            select(Proveedor).where(
                Proveedor.id_proveedor == item.id_proveedor,
                Proveedor.activo.is_(True),
            )
        )
        if not prov_res.scalar_one_or_none():
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Proveedor no encontrado o inactivo.",
            )

    # Traspaso: resolver bodega destino (por id o nombre)
    bodega_destino_id: int | None = None
    if tipo_op == "TRASPASO":
        if item.id_bodega_destino is None and not (item.bodega_destino and item.bodega_destino.strip()):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="El traspaso requiere id_bodega_destino o bodega_destino.",
            )
        if item.id_bodega_destino is not None:
            bod_stmt = select(Bodega).where(Bodega.id_bodega == item.id_bodega_destino)
        else:
            bod_stmt = select(Bodega).where(
                Bodega.nombre_ubicacion == item.bodega_destino.strip()
            )
        bod_dest = (await db.execute(bod_stmt)).scalars().first()
        if not bod_dest:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="La bodega destino no existe.",
            )
        if not bod_dest.activo:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="La bodega destino está inactiva.",
            )
        if bod_dest.id_bodega == producto.id_bodega:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="La bodega destino debe ser distinta a la bodega origen.",
            )
        bodega_destino_id = bod_dest.id_bodega

    # 5. Actualización condicional atómica de stock (evita condiciones de carrera y stock negativo)
    if tipo_op == "EGRESO":
        upd = (
            update(Producto)
            .where(
                Producto.id_producto == prod_id,
                Producto.stock_actual >= item.cantidad,
            )
            .values(stock_actual=Producto.stock_actual - item.cantidad)
        )
        upd_res = await db.execute(upd)
        if upd_res.rowcount == 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Stock insuficiente. Stock actual: {stock_disponible}, solicitado: {item.cantidad}",
            )
    elif tipo_op == "INGRESO":
        upd = (
            update(Producto)
            .where(Producto.id_producto == prod_id)
            .values(stock_actual=Producto.stock_actual + item.cantidad)
        )
        await db.execute(upd)
    elif tipo_op == "TRASPASO":
        await db.execute(
            update(Producto)
            .where(Producto.id_producto == prod_id)
            .values(id_bodega=bodega_destino_id)
        )
    elif tipo_op == "AJUSTE":
        upd = (
            update(Producto)
            .where(Producto.id_producto == prod_id)
            .values(stock_actual=item.cantidad)
        )
        await db.execute(upd)

    # 6. Insertar movimiento
    mov = Movimiento(
        id_transaccion_local=tx_id,
        id_usuario=user_id,
        id_producto=prod_id,
        id_animal=animal_id,
        id_proveedor=item.id_proveedor,
        id_bodega_destino=bodega_destino_id,
        tipo_operacion=tipo_op,
        cantidad=item.cantidad,
        requiere_diio=requiere_diio and tipo_op == "EGRESO",
        documento_referencia=item.documento_referencia,
        observacion=item.observacion,
        fecha_hora_cliente=fecha_cliente,
        recibido_en=datetime.now(timezone.utc),
        estado_sincronizacion="PROCESADO",
    )
    db.add(mov)
    await db.flush()

    # 7. Auditoría y Outbox documental en la misma transacción
    audit_detalle = {
        "id_producto": prod_id,
        "cantidad": item.cantidad,
        "requiere_diio": mov.requiere_diio,
        "diio": diio_resuelto,
    }
    if tipo_op == "AJUSTE":
        audit_detalle["stock_anterior"] = stock_disponible
        audit_detalle["stock_nuevo"] = float(item.cantidad)
    if tipo_op == "TRASPASO":
        audit_detalle["id_bodega_origen"] = bodega_origen_id
        audit_detalle["id_bodega_destino"] = bodega_destino_id
    audit = RegistroAuditoria(
        id_usuario=user_id,
        accion=f"MOVIMIENTO_{tipo_op}",
        entidad="movimiento",
        id_entidad=mov.id_movimiento,
        detalle=audit_detalle,
    )
    db.add(audit)

    event_doc = build_event_document(
        id_transaccion_local=tx_id,
        event_type="MOVEMENT_ACCEPTED",
        id_producto=prod_id,
        tipo_operacion=tipo_op,
        cantidad=item.cantidad,
        diio=diio_resuelto,
    )
    outbox = SyncOutbox(
        id_movimiento=mov.id_movimiento,
        id_transaccion_local=tx_id,
        documento_json=event_doc,
        estado="PENDIENTE",
        intentos=0,
    )
    db.add(outbox)

    await db.commit()

    if is_supabase_enabled():
        await db.refresh(producto)
        # Re-cargar usuario solo si fue expirado por un rollback previo en el mismo batch
        u_obj = (await db.execute(select(Usuario).where(Usuario.id_usuario == user_id))).scalar_one_or_none()
        fire_and_forget_supabase(
            mirror_movimiento_bundle(
                producto_payload=serialize_producto(producto),
                movimiento_payload=serialize_movimiento(mov),
                auditoria_payload=serialize_auditoria(audit),
                outbox_payload=serialize_outbox(outbox),
                usuario_payload=serialize_usuario(u_obj) if u_obj else None,
                rol_nombre=role_name,
            )
        )

    return {
        "estado": "PROCESADO",
        "mensaje": "Movimiento sincronizado con éxito y stock actualizado.",
        "client_transaction_id": tx_id,
        "id_transaccion_local": tx_id,
        "server_transaction_id": mov.id_movimiento,
    }
