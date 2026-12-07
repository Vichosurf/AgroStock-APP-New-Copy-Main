from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from backend.database import get_db
from backend.models import Animal, Bodega, Categoria, Producto, Proveedor, RegistroAuditoria, Usuario
from backend.schemas import InsumoOut, ProductoCreate, ProductoUpdate
from backend.security import Permission, get_current_user, normalize_diio, require_permission
from backend.supabase_mirror import (
    fire_and_forget_supabase,
    is_supabase_enabled,
    mirror_product_and_audit,
    serialize_auditoria,
    serialize_producto,
)

router = APIRouter(tags=["Catálogo y Trazabilidad"])


def _to_insumo_out(p: Producto) -> InsumoOut:
    return InsumoOut(
        id=str(p.id_producto),
        id_producto=p.id_producto,
        codigo=p.codigo_sku,
        nombre=p.descripcion,
        categoria=p.categoria.nombre_categoria,
        descripcion=p.detalle_tecnico or p.descripcion,
        stock_actual=float(p.stock_actual),
        stock_minimo=float(p.stock_minimo),
        unidad_medida=p.unidad_medida,
        requires_diio=bool(p.categoria.exige_trazabilidad),
        bodega=p.bodega.nombre_ubicacion,
        bajo_stock=float(p.stock_actual) <= float(p.stock_minimo),
        precio_referencia=float(p.precio_referencia or 0.0),
        lote=p.lote,
        fecha_vencimiento=p.fecha_vencimiento,
        dias_resguardo_leche=int(p.dias_resguardo_leche or 0),
    )


@router.get("/api/v1/insumos", response_model=list[InsumoOut])
async def listar_insumos(
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    stmt = (
        select(Producto)
        .options(selectinload(Producto.categoria), selectinload(Producto.bodega))
        .where(Producto.activo.is_(True))
        .order_by(Producto.descripcion.asc())
    )
    res = await db.execute(stmt)
    productos = res.scalars().all()
    return [_to_insumo_out(p) for p in productos]


@router.get("/api/v1/insumos/{id_producto}", response_model=InsumoOut)
async def obtener_insumo(
    id_producto: int,
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    stmt = (
        select(Producto)
        .options(selectinload(Producto.categoria), selectinload(Producto.bodega))
        .where(Producto.id_producto == id_producto, Producto.activo.is_(True))
    )
    res = await db.execute(stmt)
    prod = res.scalar_one_or_none()
    if not prod:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Insumo no encontrado."
        )
    return _to_insumo_out(prod)


@router.post(
    "/api/v1/insumos",
    response_model=InsumoOut,
    status_code=status.HTTP_201_CREATED,
)
async def crear_producto(
    req: ProductoCreate,
    user: Usuario = Depends(require_permission(Permission.GESTION_PRODUCTOS)),
    db: AsyncSession = Depends(get_db),
):
    sku_clean = req.codigo_sku.strip().upper()
    if sku_clean in ("", "AUTO"):
        count_rows = (await db.execute(select(Producto.id_producto))).scalars().all()
        next_num = (max(count_rows) if count_rows else 0) + 1
        sku_clean = f"INS-{next_num:03d}"

    dup = await db.execute(
        select(Producto).where(Producto.codigo_sku == sku_clean)
    )
    if dup.scalar_one_or_none():
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Ya existe un producto con ese código SKU.",
        )

    bod = (await db.execute(select(Bodega).where(Bodega.id_bodega == req.id_bodega))).scalar_one_or_none()
    cat = (await db.execute(select(Categoria).where(Categoria.id_categoria == req.id_categoria))).scalar_one_or_none()
    if not bod or not cat:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Bodega o categoría inexistente.",
        )

    prod = Producto(
        id_bodega=req.id_bodega,
        id_categoria=req.id_categoria,
        codigo_sku=sku_clean,
        descripcion=req.descripcion.strip(),
        detalle_tecnico=req.detalle_tecnico,
        stock_actual=req.stock_actual,
        stock_minimo=req.stock_minimo,
        unidad_medida=req.unidad_medida.strip(),
        precio_referencia=req.precio_referencia,
        lote=req.lote.strip() if req.lote else None,
        fecha_vencimiento=req.fecha_vencimiento.strip() if req.fecha_vencimiento else None,
        dias_resguardo_leche=req.dias_resguardo_leche,
        activo=True,
    )
    db.add(prod)
    await db.flush()

    audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion="CREAR_PRODUCTO",
        entidad="producto",
        id_entidad=str(prod.id_producto),
        detalle={"sku": prod.codigo_sku},
    )
    db.add(audit)
    await db.commit()

    if is_supabase_enabled():
        fire_and_forget_supabase(
            mirror_product_and_audit(
                producto_payload=serialize_producto(prod),
                auditoria_payload=serialize_auditoria(audit),
                bodega_nombre=bod.nombre_ubicacion,
                categoria_nombre=cat.nombre_categoria,
            )
        )

    stmt = (
        select(Producto)
        .options(selectinload(Producto.categoria), selectinload(Producto.bodega))
        .where(Producto.id_producto == prod.id_producto)
    )
    prod = (await db.execute(stmt)).scalar_one()
    return _to_insumo_out(prod)


@router.patch("/api/v1/insumos/{id_producto}", response_model=InsumoOut)
async def actualizar_producto(
    id_producto: int,
    req: ProductoUpdate,
    user: Usuario = Depends(require_permission(Permission.GESTION_PRODUCTOS)),
    db: AsyncSession = Depends(get_db),
):
    stmt = (
        select(Producto)
        .options(selectinload(Producto.categoria), selectinload(Producto.bodega))
        .where(Producto.id_producto == id_producto)
    )
    prod = (await db.execute(stmt)).scalar_one_or_none()
    if not prod:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Producto no encontrado.")

    if req.descripcion is not None:
        prod.descripcion = req.descripcion.strip()
    if req.detalle_tecnico is not None:
        prod.detalle_tecnico = req.detalle_tecnico
    if req.stock_minimo is not None:
        prod.stock_minimo = req.stock_minimo
    if req.unidad_medida is not None:
        prod.unidad_medida = req.unidad_medida.strip()
    if req.id_bodega is not None:
        bod = (
            await db.execute(
                select(Bodega).where(
                    Bodega.id_bodega == req.id_bodega,
                    Bodega.activo.is_(True),
                )
            )
        ).scalar_one_or_none()
        if not bod:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Bodega inexistente o inactiva.",
            )
        prod.id_bodega = req.id_bodega
    if req.id_categoria is not None:
        cat = (
            await db.execute(
                select(Categoria).where(Categoria.id_categoria == req.id_categoria)
            )
        ).scalar_one_or_none()
        if not cat:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Categoría inexistente.",
            )
        prod.id_categoria = req.id_categoria
    if req.precio_referencia is not None:
        prod.precio_referencia = req.precio_referencia
    if req.lote is not None:
        prod.lote = req.lote.strip() or None
    if req.fecha_vencimiento is not None:
        prod.fecha_vencimiento = req.fecha_vencimiento.strip() or None
    if req.dias_resguardo_leche is not None:
        prod.dias_resguardo_leche = req.dias_resguardo_leche
    if req.activo is not None:
        prod.activo = req.activo

    audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion="ACTUALIZAR_PRODUCTO",
        entidad="producto",
        id_entidad=str(prod.id_producto),
        detalle={"stock_minimo": prod.stock_minimo, "activo": prod.activo},
    )
    db.add(audit)
    await db.commit()

    stmt_ref = (
        select(Producto)
        .options(selectinload(Producto.categoria), selectinload(Producto.bodega))
        .execution_options(populate_existing=True)
        .where(Producto.id_producto == prod.id_producto)
    )
    prod = (await db.execute(stmt_ref)).scalar_one()

    if is_supabase_enabled():
        fire_and_forget_supabase(
            mirror_product_and_audit(
                producto_payload=serialize_producto(prod),
                auditoria_payload=serialize_auditoria(audit),
                bodega_nombre=prod.bodega.nombre_ubicacion,
                categoria_nombre=prod.categoria.nombre_categoria,
            )
        )
    return _to_insumo_out(prod)


@router.get("/api/v1/bodegas")
async def listar_bodegas(
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    rows = (
        await db.execute(select(Bodega).where(Bodega.activo.is_(True)).order_by(Bodega.id_bodega.asc()))
    ).scalars().all()
    return [
        {
            "id_bodega": b.id_bodega,
            "nombre": b.nombre_ubicacion,
            "sector": b.sector_predio or "Sector Principal",
        }
        for b in rows
    ]


@router.get("/api/v1/categorias")
async def listar_categorias(
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    rows = (
        await db.execute(select(Categoria).order_by(Categoria.id_categoria.asc()))
    ).scalars().all()
    return [
        {
            "id_categoria": c.id_categoria,
            "nombre": c.nombre_categoria,
            "exige_trazabilidad": bool(c.exige_trazabilidad),
        }
        for c in rows
    ]


@router.get("/api/v1/proveedores")
async def listar_proveedores(
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    rows = (
        await db.execute(
            select(Proveedor)
            .where(Proveedor.activo.is_(True))
            .order_by(Proveedor.id_proveedor.asc())
        )
    ).scalars().all()
    return [
        {
            "id_proveedor": pr.id_proveedor,
            "identificador": pr.identificador,
            "razon_social": pr.razon_social,
            "activo": pr.activo,
        }
        for pr in rows
    ]


@router.get("/api/v1/animales")
async def listar_animales(
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    rows = (await db.execute(select(Animal).order_by(Animal.diio.asc()))).scalars().all()
    return [
        {
            "id_animal": a.id_animal,
            "diio": a.diio,
            "estado": a.estado,
            "raza": a.raza,
            "lote_sector": a.lote_sector,
        }
        for a in rows
    ]


@router.get("/api/v1/animales/{diio}")
async def verificar_diio(
    diio: str,
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    norm_diio = normalize_diio(diio)
    res = await db.execute(select(Animal).where(Animal.diio == norm_diio))
    animal = res.scalar_one_or_none()
    if not animal:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"No se encontró ningún animal con DIIO {diio}.",
        )
    if animal.estado != "ACTIVO":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"El animal {animal.diio} se encuentra INACTIVO.",
        )
    return {
        "id_animal": animal.id_animal,
        "diio": animal.diio,
        "estado": animal.estado,
        "raza": animal.raza,
        "lote_sector": animal.lote_sector,
    }
