import uuid
from datetime import datetime, timezone
from sqlalchemy import (
    Boolean,
    CheckConstraint,
    DateTime,
    Float,
    ForeignKey,
    Index,
    Integer,
    JSON,
    Numeric,
    String,
    Text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship
from backend.database import Base


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def new_uuid() -> str:
    return str(uuid.uuid4())


class Rol(Base):
    __tablename__ = "rol"

    id_rol: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    nombre_rol: Mapped[str] = mapped_column(String(40), unique=True, nullable=False)
    descripcion: Mapped[str | None] = mapped_column(Text, nullable=True)

    usuarios: Mapped[list["Usuario"]] = relationship(back_populates="rol")


class Usuario(Base):
    __tablename__ = "usuario"
    __table_args__ = (
        CheckConstraint(
            "estado_aprobacion IN ('PENDIENTE', 'APROBADO', 'RECHAZADO')",
            name="ck_usuario_estado_aprobacion",
        ),
    )

    id_usuario: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    id_rol: Mapped[int] = mapped_column(ForeignKey("rol.id_rol"), nullable=False)
    identificador: Mapped[str] = mapped_column(String(30), unique=True, nullable=False)
    nombre_completo: Mapped[str] = mapped_column(String(120), nullable=False)
    pin_hash: Mapped[str] = mapped_column(Text, nullable=False)
    activo: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    estado_aprobacion: Mapped[str] = mapped_column(String(20), nullable=False, default="APROBADO")
    failed_attempts: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    locked_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    creado_en: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, default=utcnow)

    rol: Mapped["Rol"] = relationship(back_populates="usuarios")


class Bodega(Base):
    __tablename__ = "bodega"

    id_bodega: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    nombre_ubicacion: Mapped[str] = mapped_column(String(100), nullable=False)
    sector_predio: Mapped[str | None] = mapped_column(String(100), nullable=True)
    activo: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)


class Categoria(Base):
    __tablename__ = "categoria"

    id_categoria: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    nombre_categoria: Mapped[str] = mapped_column(String(80), unique=True, nullable=False)
    exige_trazabilidad: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)


class Producto(Base):
    __tablename__ = "producto"
    __table_args__ = (
        CheckConstraint("stock_actual >= 0", name="ck_producto_stock_actual_nonneg"),
        CheckConstraint("stock_minimo >= 0", name="ck_producto_stock_minimo_nonneg"),
        CheckConstraint("precio_referencia >= 0", name="ck_producto_precio_ref_nonneg"),
        CheckConstraint("dias_resguardo_leche >= 0", name="ck_producto_resguardo_nonneg"),
    )

    id_producto: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    id_bodega: Mapped[int] = mapped_column(ForeignKey("bodega.id_bodega"), nullable=False)
    id_categoria: Mapped[int] = mapped_column(ForeignKey("categoria.id_categoria"), nullable=False)
    codigo_sku: Mapped[str] = mapped_column(String(60), unique=True, nullable=False)
    descripcion: Mapped[str] = mapped_column(String(180), nullable=False)
    detalle_tecnico: Mapped[str | None] = mapped_column(Text, nullable=True)
    stock_actual: Mapped[float] = mapped_column(Numeric(14, 3, asdecimal=False), nullable=False, default=0.0)
    stock_minimo: Mapped[float] = mapped_column(Numeric(14, 3, asdecimal=False), nullable=False, default=0.0)
    unidad_medida: Mapped[str] = mapped_column(String(20), nullable=False)
    precio_referencia: Mapped[float] = mapped_column(Numeric(14, 2, asdecimal=False), nullable=False, default=0.0)
    lote: Mapped[str | None] = mapped_column(String(60), nullable=True)
    fecha_vencimiento: Mapped[str | None] = mapped_column(String(20), nullable=True)
    dias_resguardo_leche: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    activo: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)

    bodega: Mapped["Bodega"] = relationship()
    categoria: Mapped["Categoria"] = relationship()


class Animal(Base):
    __tablename__ = "animal"
    __table_args__ = (
        CheckConstraint("estado IN ('ACTIVO', 'INACTIVO')", name="ck_animal_estado"),
    )

    id_animal: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    diio: Mapped[str] = mapped_column(String(40), unique=True, nullable=False)
    estado: Mapped[str] = mapped_column(String(20), nullable=False, default="ACTIVO")
    raza: Mapped[str | None] = mapped_column(String(80), nullable=True)
    lote_sector: Mapped[str | None] = mapped_column(String(120), nullable=True)


class Proveedor(Base):
    __tablename__ = "proveedor"

    id_proveedor: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    identificador: Mapped[str] = mapped_column(String(30), unique=True, nullable=False)
    razon_social: Mapped[str] = mapped_column(String(160), nullable=False)
    activo: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)


class Movimiento(Base):
    __tablename__ = "movimiento"
    __table_args__ = (
        CheckConstraint("tipo_operacion IN ('INGRESO', 'EGRESO', 'AJUSTE', 'TRASPASO')", name="ck_movimiento_tipo"),
        CheckConstraint(
            "(cantidad > 0) OR (tipo_operacion = 'AJUSTE' AND cantidad >= 0)",
            name="ck_movimiento_cantidad_pos",
        ),
        CheckConstraint(
            "estado_sincronizacion IN ('RECIBIDO', 'PROCESADO', 'RECHAZADO')",
            name="ck_movimiento_estado_sync",
        ),
        CheckConstraint("NOT requiere_diio OR id_animal IS NOT NULL", name="ck_movimiento_diio"),
        Index("idx_movimiento_fecha", "recibido_en"),
        Index("idx_movimiento_producto_fecha", "id_producto", "recibido_en"),
        Index("idx_movimiento_usuario_fecha", "id_usuario", "recibido_en"),
    )

    id_movimiento: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    id_transaccion_local: Mapped[str] = mapped_column(String(36), unique=True, nullable=False)
    id_usuario: Mapped[str] = mapped_column(ForeignKey("usuario.id_usuario"), nullable=False)
    id_producto: Mapped[int] = mapped_column(ForeignKey("producto.id_producto"), nullable=False)
    id_animal: Mapped[str | None] = mapped_column(ForeignKey("animal.id_animal"), nullable=True)
    id_proveedor: Mapped[int | None] = mapped_column(ForeignKey("proveedor.id_proveedor"), nullable=True)
    id_bodega_destino: Mapped[int | None] = mapped_column(ForeignKey("bodega.id_bodega"), nullable=True)
    tipo_operacion: Mapped[str] = mapped_column(String(12), nullable=False)
    cantidad: Mapped[float] = mapped_column(Numeric(14, 3, asdecimal=False), nullable=False)
    requiere_diio: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    documento_referencia: Mapped[str | None] = mapped_column(String(100), nullable=True)
    observacion: Mapped[str | None] = mapped_column(Text, nullable=True)
    fecha_hora_cliente: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    recibido_en: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, default=utcnow)
    estado_sincronizacion: Mapped[str] = mapped_column(String(16), nullable=False, default="PROCESADO")


class RegistroAuditoria(Base):
    __tablename__ = "registro_auditoria"

    id_auditoria: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    id_usuario: Mapped[str] = mapped_column(ForeignKey("usuario.id_usuario"), nullable=False)
    accion: Mapped[str] = mapped_column(String(60), nullable=False)
    entidad: Mapped[str] = mapped_column(String(60), nullable=False)
    id_entidad: Mapped[str | None] = mapped_column(String(80), nullable=True)
    creado_en: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, default=utcnow)
    detalle: Mapped[dict] = mapped_column(JSON, nullable=False, default=dict)


class SyncOutbox(Base):
    __tablename__ = "sync_outbox"
    __table_args__ = (
        CheckConstraint(
            "estado IN ('PENDIENTE', 'PROCESANDO', 'ENVIADO', 'ERROR')",
            name="ck_outbox_estado",
        ),
        CheckConstraint("intentos >= 0", name="ck_outbox_intentos_nonneg"),
        Index("idx_outbox_estado_fecha", "estado", "creado_en"),
    )

    id_evento: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    id_movimiento: Mapped[str | None] = mapped_column(ForeignKey("movimiento.id_movimiento"), nullable=True)
    id_transaccion_local: Mapped[str] = mapped_column(String(36), nullable=False)
    documento_json: Mapped[dict] = mapped_column(JSON, nullable=False)
    estado: Mapped[str] = mapped_column(String(16), nullable=False, default="PENDIENTE")
    intentos: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    last_error_code: Mapped[str | None] = mapped_column(String(60), nullable=True)
    creado_en: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, default=utcnow)
    procesado_en: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class RefreshToken(Base):
    __tablename__ = "refresh_token"

    id_token: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    id_usuario: Mapped[str] = mapped_column(ForeignKey("usuario.id_usuario"), nullable=False)
    token_hash: Mapped[str] = mapped_column(String(128), unique=True, nullable=False)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    revoked: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    creado_en: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, default=utcnow)


class Compra(Base):
    __tablename__ = "compra"
    __table_args__ = (
        CheckConstraint("monto_total >= 0", name="ck_compra_monto_total_nonneg"),
        Index("idx_compra_fecha", "creado_en"),
    )

    id_compra: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    id_usuario: Mapped[str] = mapped_column(ForeignKey("usuario.id_usuario"), nullable=False)
    id_proveedor: Mapped[int | None] = mapped_column(ForeignKey("proveedor.id_proveedor"), nullable=True)
    proveedor_nombre: Mapped[str] = mapped_column(String(160), nullable=False)
    tipo_documento: Mapped[str] = mapped_column(String(30), nullable=False, default="GUIA_DESPACHO")
    numero_folio: Mapped[str] = mapped_column(String(100), nullable=False)
    monto_total: Mapped[float] = mapped_column(Numeric(14, 2, asdecimal=False), nullable=False, default=0.0)
    creado_en: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, default=utcnow)

    detalles: Mapped[list["CompraDetalle"]] = relationship(
        back_populates="compra", cascade="all, delete-orphan"
    )


class CompraDetalle(Base):
    __tablename__ = "compra_detalle"
    __table_args__ = (
        CheckConstraint("cantidad > 0", name="ck_compra_detalle_cantidad_pos"),
        CheckConstraint("costo_unitario >= 0", name="ck_compra_detalle_costo_nonneg"),
        CheckConstraint("subtotal >= 0", name="ck_compra_detalle_subtotal_nonneg"),
        Index("idx_compra_detalle_compra", "id_compra"),
    )

    id_detalle: Mapped[str] = mapped_column(String(36), primary_key=True, default=new_uuid)
    id_compra: Mapped[str] = mapped_column(ForeignKey("compra.id_compra"), nullable=False)
    id_producto: Mapped[int] = mapped_column(ForeignKey("producto.id_producto"), nullable=False)
    cantidad: Mapped[float] = mapped_column(Numeric(14, 3, asdecimal=False), nullable=False)
    unidad_medida: Mapped[str] = mapped_column(String(20), nullable=False)
    costo_unitario: Mapped[float] = mapped_column(Numeric(14, 2, asdecimal=False), nullable=False, default=0.0)
    subtotal: Mapped[float] = mapped_column(Numeric(14, 2, asdecimal=False), nullable=False, default=0.0)

    compra: Mapped["Compra"] = relationship(back_populates="detalles")
    producto: Mapped["Producto"] = relationship()
