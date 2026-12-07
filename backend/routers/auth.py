from datetime import datetime, timedelta, timezone
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from backend.config import get_settings
from backend.database import get_db
from backend.models import RefreshToken, RegistroAuditoria, Rol, Usuario
from backend.rate_limit import rate_limit_dependency
from backend.schemas import (
    LoginRequest,
    RefreshTokenRequest,
    RegisterRequest,
    TokenResponse,
    VerifyPinRequest,
)
from backend.security import (
    create_access_token,
    create_raw_refresh_token,
    get_current_user,
    hash_pin,
    hash_token,
    normalize_rut,
    verify_pin,
)
from backend.supabase_mirror import (
    fire_and_forget_supabase,
    is_supabase_enabled,
    mirror_user_and_audit,
    serialize_auditoria,
    serialize_usuario,
)

router = APIRouter(prefix="/api/v1/auth", tags=["Autenticación"])

MAX_FAILED_ATTEMPTS = 5
LOCKOUT_MINUTES = 5


def _ensure_not_locked(user: Usuario, now: datetime) -> None:
    """Lanza HTTP 429 si la cuenta del usuario se encuentra bloqueada temporalmente."""
    if user.locked_until:
        locked_until = user.locked_until
        if locked_until.tzinfo is None:
            locked_until = locked_until.replace(tzinfo=timezone.utc)
        if locked_until > now:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="Cuenta bloqueada temporalmente por múltiples intentos fallidos.",
            )


async def _handle_failed_pin_attempt(
    db: AsyncSession, user: Usuario, now: datetime, *, accion: str
) -> None:
    """Incrementa intentos fallidos, aplica lockout, audita y lanza HTTP 401."""
    user.failed_attempts += 1
    if user.failed_attempts >= MAX_FAILED_ATTEMPTS:
        user.locked_until = now + timedelta(minutes=LOCKOUT_MINUTES)
        user.failed_attempts = 0
    fail_audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion=accion,
        entidad="usuario",
        id_entidad=user.id_usuario,
        detalle={"failed_attempts": user.failed_attempts},
    )
    db.add(fail_audit)
    await db.commit()
    if is_supabase_enabled():
        fire_and_forget_supabase(
            mirror_user_and_audit(
                usuario_payload=serialize_usuario(user),
                auditoria_payload=serialize_auditoria(fail_audit),
                rol_nombre=user.rol.nombre_rol if user.rol else None,
            )
        )
    raise HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="PIN incorrecto.",
    )


@router.post(
    "/login",
    response_model=TokenResponse,
    dependencies=[Depends(rate_limit_dependency(20, 60, "auth_login"))],
)
async def login(req: LoginRequest, db: AsyncSession = Depends(get_db)):
    try:
        ident = normalize_rut(req.get_identificador())
    except ValueError as e:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail=str(e))

    stmt = (
        select(Usuario)
        .options(selectinload(Usuario.rol))
        .where(Usuario.identificador == ident)
    )
    res = await db.execute(stmt)
    user = res.scalar_one_or_none()

    if user and user.estado_aprobacion != "APROBADO":
        detalle = (
            "Su solicitud de registro está pendiente de aprobación por un administrador."
            if user.estado_aprobacion == "PENDIENTE"
            else "Su solicitud de registro fue rechazada. Contacte al administrador."
        )
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=detalle)

    if not user or not user.activo:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Usuario no encontrado o inactivo.",
        )

    now = datetime.now(timezone.utc)
    _ensure_not_locked(user, now)

    if not verify_pin(req.pin, user.pin_hash):
        await _handle_failed_pin_attempt(db, user, now, accion="LOGIN_FALLIDO")

    user.failed_attempts = 0
    user.locked_until = None

    settings = get_settings()
    access_token = create_access_token(user)
    raw_refresh = create_raw_refresh_token()
    db.add(
        RefreshToken(
            id_usuario=user.id_usuario,
            token_hash=hash_token(raw_refresh),
            expires_at=now + timedelta(days=settings.REFRESH_TOKEN_EXPIRE_DAYS),
        )
    )
    ok_audit = RegistroAuditoria(
        id_usuario=user.id_usuario,
        accion="LOGIN_EXITOSO",
        entidad="usuario",
        id_entidad=user.id_usuario,
        detalle={"rol": user.rol.nombre_rol},
    )
    db.add(ok_audit)
    await db.commit()

    if is_supabase_enabled():
        fire_and_forget_supabase(
            mirror_user_and_audit(
                usuario_payload=serialize_usuario(user),
                auditoria_payload=serialize_auditoria(ok_audit),
                rol_nombre=user.rol.nombre_rol,
            )
        )

    return TokenResponse(
        access_token=access_token,
        refresh_token=raw_refresh,
        expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
        id_usuario=user.id_usuario,
        rut=user.identificador,
        nombre=user.nombre_completo,
        rol=user.rol.nombre_rol,
    )


@router.post(
    "/register-request",
    status_code=status.HTTP_201_CREATED,
    dependencies=[Depends(rate_limit_dependency(10, 300, "auth_register"))],
)
async def register_request(req: RegisterRequest, db: AsyncSession = Depends(get_db)):
    """Solicitud pública de registro: queda PENDIENTE e inactiva hasta aprobación."""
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
        activo=False,
        estado_aprobacion="PENDIENTE",
    )
    db.add(nuevo)
    await db.flush()
    audit = RegistroAuditoria(
        id_usuario=nuevo.id_usuario,
        accion="SOLICITUD_REGISTRO",
        entidad="usuario",
        id_entidad=nuevo.id_usuario,
        detalle={"rol_solicitado": req.nombre_rol},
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
        "estado_aprobacion": nuevo.estado_aprobacion,
        "mensaje": "Solicitud registrada. Un administrador debe aprobarla.",
    }


@router.post(
    "/verify-pin",
    dependencies=[Depends(rate_limit_dependency(10, 60, "verify_pin"))],
)
async def verify_user_pin(
    req: VerifyPinRequest,
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    now = datetime.now(timezone.utc)
    _ensure_not_locked(user, now)

    if not verify_pin(req.pin, user.pin_hash):
        await _handle_failed_pin_attempt(db, user, now, accion="VERIFY_PIN_FALLIDO")

    user.failed_attempts = 0
    user.locked_until = None
    await db.commit()
    return {"valid": True, "id_usuario": user.id_usuario}


@router.post(
    "/refresh",
    response_model=TokenResponse,
    dependencies=[Depends(rate_limit_dependency(30, 60, "auth_refresh"))],
)
async def refresh_access_token(
    req: RefreshTokenRequest,
    db: AsyncSession = Depends(get_db),
):
    token_h = hash_token(req.refresh_token)
    res = await db.execute(select(RefreshToken).where(RefreshToken.token_hash == token_h))
    stored = res.scalar_one_or_none()

    now = datetime.now(timezone.utc)
    if not stored or stored.revoked:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Refresh token inválido o revocado.",
        )

    exp = stored.expires_at
    if exp.tzinfo is None:
        exp = exp.replace(tzinfo=timezone.utc)
    if exp <= now:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Refresh token expirado.",
        )

    user_res = await db.execute(
        select(Usuario)
        .options(selectinload(Usuario.rol))
        .where(Usuario.id_usuario == stored.id_usuario)
    )
    user = user_res.scalar_one_or_none()
    if not user or not user.activo:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Usuario inactivo o no encontrado.",
        )

    # Rotación de refresh token (SC-05)
    stored.revoked = True
    settings = get_settings()
    new_access = create_access_token(user)
    new_raw_refresh = create_raw_refresh_token()
    db.add(
        RefreshToken(
            id_usuario=user.id_usuario,
            token_hash=hash_token(new_raw_refresh),
            expires_at=now + timedelta(days=settings.REFRESH_TOKEN_EXPIRE_DAYS),
        )
    )
    await db.commit()

    return TokenResponse(
        access_token=new_access,
        refresh_token=new_raw_refresh,
        expires_in=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
        id_usuario=user.id_usuario,
        rut=user.identificador,
        nombre=user.nombre_completo,
        rol=user.rol.nombre_rol,
    )


@router.post("/logout")
async def logout(
    req: RefreshTokenRequest,
    user: Usuario = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    token_h = hash_token(req.refresh_token)
    res = await db.execute(
        select(RefreshToken).where(
            RefreshToken.token_hash == token_h,
            RefreshToken.id_usuario == user.id_usuario,
        )
    )
    stored = res.scalar_one_or_none()
    if stored:
        stored.revoked = True
        await db.commit()
    return {"status": "ok", "mensaje": "Sesión cerrada correctamente."}
