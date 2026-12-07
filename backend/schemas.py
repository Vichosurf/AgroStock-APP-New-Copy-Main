from datetime import datetime
from typing import Literal, Optional
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class LoginRequest(BaseModel):
    identificador: Optional[str] = Field(None, min_length=3, max_length=30)
    rut: Optional[str] = Field(None, min_length=3, max_length=30)
    pin: str = Field(..., pattern=r"^\d{6}$", description="PIN numérico de 6 dígitos")

    @field_validator("pin")
    @classmethod
    def check_pin(cls, v: str) -> str:
        if not v.isdigit() or len(v) != 6:
            raise ValueError("El PIN debe tener exactamente 6 dígitos numéricos.")
        return v

    def get_identificador(self) -> str:
        val = self.identificador or self.rut
        if not val:
            raise ValueError("Debe proporcionar identificador o rut.")
        return val


class VerifyPinRequest(BaseModel):
    pin: str = Field(..., pattern=r"^\d{6}$")


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(..., min_length=16, max_length=256)


class TokenResponse(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    expires_in: int
    id_usuario: str
    rut: str
    nombre: str
    rol: str


class InsumoOut(BaseModel):
    id: str
    id_producto: int
    codigo: str
    nombre: str
    categoria: str
    descripcion: str
    stock_actual: float
    stock_minimo: float
    unidad_medida: str
    requires_diio: bool
    bodega: str
    bajo_stock: bool
    precio_referencia: float = 0.0
    lote: Optional[str] = None
    fecha_vencimiento: Optional[str] = None
    dias_resguardo_leche: int = 0


class ProductoCreate(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False)

    id_bodega: int = Field(..., ge=1)
    id_categoria: int = Field(..., ge=1)
    codigo_sku: str = Field(..., min_length=2, max_length=60)
    descripcion: str = Field(..., min_length=2, max_length=180)
    detalle_tecnico: Optional[str] = Field(None, max_length=500)
    stock_actual: float = Field(0.0, ge=0, le=1_000_000)
    stock_minimo: float = Field(0.0, ge=0, le=1_000_000)
    unidad_medida: str = Field(..., min_length=1, max_length=20)
    precio_referencia: float = Field(0.0, ge=0, le=100_000_000)
    lote: Optional[str] = Field(None, max_length=60)
    fecha_vencimiento: Optional[str] = Field(None, max_length=20)
    dias_resguardo_leche: int = Field(0, ge=0, le=365)


class ProductoUpdate(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False)

    descripcion: Optional[str] = Field(None, min_length=2, max_length=180)
    detalle_tecnico: Optional[str] = Field(None, max_length=500)
    stock_minimo: Optional[float] = Field(None, ge=0, le=1_000_000)
    unidad_medida: Optional[str] = Field(None, min_length=1, max_length=20)
    id_bodega: Optional[int] = Field(None, ge=1)
    id_categoria: Optional[int] = Field(None, ge=1)
    precio_referencia: Optional[float] = Field(None, ge=0, le=100_000_000)
    lote: Optional[str] = Field(None, max_length=60)
    fecha_vencimiento: Optional[str] = Field(None, max_length=20)
    dias_resguardo_leche: Optional[int] = Field(None, ge=0, le=365)
    activo: Optional[bool] = None


class CompraItemIn(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False)

    id_producto: int = Field(..., ge=1)
    cantidad: float = Field(..., gt=0, le=1_000_000)
    costo_unitario: float = Field(..., ge=0, le=100_000_000)
    lote: Optional[str] = Field(None, max_length=60)
    fecha_vencimiento: Optional[str] = Field(None, max_length=20)


class CompraCreate(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False)

    id_transaccion_local: Optional[str] = Field(None, min_length=1, max_length=64)
    proveedor_nombre: str = Field(..., min_length=2, max_length=160)
    id_proveedor: Optional[int] = Field(None, ge=1)
    tipo_documento: str = Field("GUIA_DESPACHO", min_length=2, max_length=30)
    numero_folio: str = Field(..., min_length=1, max_length=100)
    items: list[CompraItemIn] = Field(..., min_length=1, max_length=100)

    @model_validator(mode="after")
    def _validar_limites_monetarios(self):
        total = 0.0
        for item in self.items:
            subtotal = item.cantidad * item.costo_unitario
            if subtotal >= 1_000_000_000_000 or round(subtotal, 2) >= 1_000_000_000_000:
                raise ValueError("El subtotal de un ítem excede el límite máximo permitido.")
            total += subtotal
        if total >= 1_000_000_000_000 or round(total, 2) >= 1_000_000_000_000:
            raise ValueError("El monto total de la compra excede el límite máximo permitido.")
        return self


class MovimientoItemIn(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False)

    id_transaccion_local: Optional[str] = Field(None, min_length=8, max_length=36)
    client_transaction_id: Optional[str] = Field(None, min_length=8, max_length=36)
    id_producto: Optional[int] = Field(None, ge=1)
    insumo_id: Optional[str] = Field(None, min_length=1, max_length=32)
    insumo_codigo: Optional[str] = Field(None, max_length=60)
    tipo_operacion: Optional[Literal["INGRESO", "EGRESO", "AJUSTE", "TRASPASO", "RETIRO"]] = None
    tipo_movimiento: Optional[Literal["INGRESO", "EGRESO", "AJUSTE", "TRASPASO", "RETIRO"]] = None
    cantidad: float = Field(..., ge=0, le=1_000_000)
    diio: Optional[str] = Field(None, max_length=40)
    id_animal: Optional[str] = Field(None, max_length=36)
    id_proveedor: Optional[int] = Field(None, ge=1)
    id_bodega_destino: Optional[int] = Field(None, ge=1)
    bodega_destino: Optional[str] = Field(None, max_length=100)
    documento_referencia: Optional[str] = Field(None, max_length=100)
    observacion: Optional[str] = Field(None, max_length=500)
    fecha_hora_cliente: Optional[datetime] = None
    fecha_movimiento: Optional[datetime] = None

    @model_validator(mode="after")
    def _validar_cantidad_segun_tipo(self):
        if self.insumo_id is not None:
            try:
                parsed_id = int(self.insumo_id)
            except ValueError:
                raise ValueError("insumo_id debe ser un identificador numérico válido.")
            if parsed_id < 1:
                raise ValueError("insumo_id debe ser mayor o igual a 1.")
        raw = self.tipo_operacion or self.tipo_movimiento
        if raw is not None:
            tipo = "EGRESO" if raw == "RETIRO" else raw
            if tipo != "AJUSTE" and self.cantidad <= 0:
                raise ValueError("La cantidad debe ser mayor que 0.")
        return self

    def resolve_tx_id(self) -> str:
        tx = self.id_transaccion_local or self.client_transaction_id
        if not tx:
            raise ValueError("Se requiere id_transaccion_local o client_transaction_id.")
        return tx

    def resolve_producto_id(self) -> int:
        if self.id_producto is not None:
            return self.id_producto
        if self.insumo_id is not None:
            return int(self.insumo_id)
        raise ValueError("Se requiere id_producto o insumo_id.")

    def resolve_tipo(self) -> str:
        raw = self.tipo_operacion or self.tipo_movimiento
        if not raw:
            raise ValueError("Se requiere tipo_operacion o tipo_movimiento.")
        return "EGRESO" if raw == "RETIRO" else raw

    def resolve_fecha_cliente(self) -> Optional[datetime]:
        return self.fecha_hora_cliente or self.fecha_movimiento


class BatchSyncRequest(BaseModel):
    timestamp: Optional[str] = None
    transacciones: list[MovimientoItemIn] = Field(..., min_length=1, max_length=100)


class UsuarioCreate(BaseModel):
    identificador: str = Field(..., min_length=3, max_length=30)
    nombre_completo: str = Field(..., min_length=2, max_length=120)
    pin: str = Field(..., pattern=r"^\d{6}$")
    nombre_rol: Literal[
        "ADMINISTRADOR", "ASISTENTE_BODEGA", "OPERARIO", "OPERARIO_SANITARIO"
    ]


class UsuarioUpdate(BaseModel):
    nombre_completo: Optional[str] = Field(None, min_length=2, max_length=120)
    nombre_rol: Optional[
        Literal["ADMINISTRADOR", "ASISTENTE_BODEGA", "OPERARIO", "OPERARIO_SANITARIO"]
    ] = None
    activo: Optional[bool] = None
    pin: Optional[str] = Field(None, pattern=r"^\d{6}$")


class RegisterRequest(BaseModel):
    identificador: str = Field(..., min_length=3, max_length=30)
    nombre_completo: str = Field(..., min_length=2, max_length=120)
    pin: str = Field(..., pattern=r"^\d{6}$")
    nombre_rol: Literal["OPERARIO", "OPERARIO_SANITARIO", "ASISTENTE_BODEGA"]


class ApprovalRequest(BaseModel):
    aprobar: bool
