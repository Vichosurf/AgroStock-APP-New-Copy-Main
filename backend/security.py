import hashlib
import re
import secrets
from datetime import datetime, timedelta, timezone
from enum import Enum
from typing import Callable

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import VerifyMismatchError
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from backend.config import get_settings
from backend.database import get_db
from backend.models import Usuario

ph = PasswordHasher()
bearer_scheme = HTTPBearer(auto_error=False)


class RoleName(str, Enum):
    ADMINISTRADOR = "ADMINISTRADOR"
    ASISTENTE_BODEGA = "ASISTENTE_BODEGA"
    OPERARIO = "OPERARIO"
    OPERARIO_SANITARIO = "OPERARIO_SANITARIO"


class Permission(str, Enum):
    EGRESO_GENERAL = "egreso_general"
    EGRESO_DIIO = "egreso_diio"
    INGRESO_DOCUMENTO = "ingreso_documento"
    AJUSTE_STOCK = "ajuste_stock"
    GESTION_PRODUCTOS = "gestion_productos"
    GESTION_USUARIOS = "gestion_usuarios"
    CONFIGURAR_STOCK_MINIMO = "configurar_stock_minimo"
    CONSULTAR_BITACORA_GLOBAL = "consultar_bitacora_global"
    CONSULTAR_MOVIMIENTOS_PROPIOS = "consultar_movimientos_propios"
    TRASPASO_BODEGA = "traspaso_bodega"
    RESET_SISTEMA = "reset_sistema"


# Matriz RBAC oficial (Sección 8.3 del informe)
ROLE_PERMISSIONS: dict[str, set[Permission]] = {
    RoleName.ADMINISTRADOR.value: {
        Permission.EGRESO_GENERAL,
        Permission.EGRESO_DIIO,
        Permission.INGRESO_DOCUMENTO,
        Permission.AJUSTE_STOCK,
        Permission.TRASPASO_BODEGA,
        Permission.RESET_SISTEMA,
        Permission.GESTION_PRODUCTOS,
        Permission.GESTION_USUARIOS,
        Permission.CONFIGURAR_STOCK_MINIMO,
        Permission.CONSULTAR_BITACORA_GLOBAL,
        Permission.CONSULTAR_MOVIMIENTOS_PROPIOS,
    },
    RoleName.ASISTENTE_BODEGA.value: {
        Permission.EGRESO_GENERAL,
        Permission.INGRESO_DOCUMENTO,
        Permission.TRASPASO_BODEGA,
        Permission.CONSULTAR_MOVIMIENTOS_PROPIOS,
    },
    RoleName.OPERARIO.value: {
        Permission.EGRESO_GENERAL,
        Permission.CONSULTAR_MOVIMIENTOS_PROPIOS,
    },
    RoleName.OPERARIO_SANITARIO.value: {
        Permission.EGRESO_GENERAL,
        Permission.EGRESO_DIIO,
        Permission.CONSULTAR_MOVIMIENTOS_PROPIOS,
    },
}


def normalize_rut(rut: str) -> str:
    return rut.replace(".", "").replace("-", "").strip().upper()


def normalize_diio(raw: str) -> str:
    """Normaliza cualquier formato de arete DIIO ('152 034 871', '123456789', 'CL-123456789') a 'CL-XXXXXXXXX'."""
    digits = re.sub(r"[^0-9]", "", raw or "")
    if len(digits) == 9:
        return f"CL-{digits}"
    return (raw or "").strip().upper()


def hash_pin(pin: str) -> str:
    return ph.hash(pin)


def verify_pin(pin: str, pin_hash: str) -> bool:
    try:
        return ph.verify(pin_hash, pin)
    except VerifyMismatchError:
        return False
    except Exception:
        return False


def hash_token(raw_token: str) -> str:
    return hashlib.sha256(raw_token.encode("utf-8")).hexdigest()


def create_access_token(user: Usuario) -> str:
    settings = get_settings()
    now = datetime.now(timezone.utc)
    exp = now + timedelta(minutes=settings.ACCESS_TOKEN_EXPIRE_MINUTES)
    payload = {
        "sub": user.id_usuario,
        "rol": user.rol.nombre_rol,
        "type": "access",
        "iat": int(now.timestamp()),
        "exp": int(exp.timestamp()),
    }
    return jwt.encode(payload, settings.JWT_SECRET_KEY, algorithm=settings.JWT_ALGORITHM)


def create_raw_refresh_token() -> str:
    return secrets.token_urlsafe(48)


def has_permission(role_name: str, permission: Permission) -> bool:
    return permission in ROLE_PERMISSIONS.get(role_name, set())


async def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer_scheme),
    db: AsyncSession = Depends(get_db),
) -> Usuario:
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Credenciales de autenticación requeridas.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    settings = get_settings()
    token = credentials.credentials
    try:
        payload = jwt.decode(
            token,
            settings.JWT_SECRET_KEY,
            algorithms=[settings.JWT_ALGORITHM],
        )
        if payload.get("type") != "access":
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Tipo de token inválido.",
            )
        user_id = payload.get("sub")
        if not user_id:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Token sin identificador de usuario.",
            )
    except jwt.ExpiredSignatureError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token expirado.",
        )
    except jwt.InvalidTokenError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token inválido.",
        )

    # El rol se resuelve desde la base de datos del servidor, nunca confiando solo en el claim
    stmt = (
        select(Usuario)
        .options(selectinload(Usuario.rol))
        .where(Usuario.id_usuario == user_id)
    )
    res = await db.execute(stmt)
    user = res.scalar_one_or_none()

    if not user or not user.activo:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Usuario no encontrado o inactivo.",
        )
    return user


def require_permission(permission: Permission) -> Callable:
    async def _checker(user: Usuario = Depends(get_current_user)) -> Usuario:
        if not has_permission(user.rol.nombre_rol, permission):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"El perfil '{user.rol.nombre_rol}' no tiene permiso para esta operación.",
            )
        return user

    return _checker
