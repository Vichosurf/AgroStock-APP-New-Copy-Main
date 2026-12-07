import uuid

import pytest
from fastapi.middleware.cors import CORSMiddleware

from backend import rate_limit, supabase_mirror
from backend.app import create_app
from backend.config import Settings, get_settings
from backend.database import get_engine
from backend.migrations import run_schema_migrations
from backend.models import Usuario
from tests.test_agrostock import auth_headers, login_as


async def _create_isolated_product(client, admin_headers, *, stock_actual: float = 50.0) -> dict:
    """Crea un producto dedicado para no alterar el catálogo sembrado de otros tests."""
    sku = f"TST-{uuid.uuid4().hex[:8].upper()}"
    resp = await client.post(
        "/api/v1/insumos",
        headers=admin_headers,
        json={
            "id_bodega": 1,
            "id_categoria": 1,
            "codigo_sku": sku,
            "descripcion": f"Insumo Prueba {sku}",
            "stock_actual": stock_actual,
            "stock_minimo": 5.0,
            "unidad_medida": "kg",
        },
    )
    assert resp.status_code == 201, resp.text
    return resp.json()


@pytest.mark.asyncio
async def test_traspaso_bodega_asistente_y_rbac_operario(client):
    tok_admin = await login_as(client, "151112223")
    prod = await _create_isolated_product(
        client, auth_headers(tok_admin["access_token"]), stock_actual=60.0
    )
    prod_id = prod["id_producto"]
    stock_inicial = prod["stock_actual"]

    # OPERARIO no tiene permiso para traspasar bodega -> 403
    tok_oper = await login_as(client, "14821903K")
    r_forbidden = await client.post(
        "/api/v1/movimientos",
        headers=auth_headers(tok_oper["access_token"]),
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": prod_id,
            "tipo_operacion": "TRASPASO",
            "cantidad": 1.0,
            "bodega_destino": "Bodega de Fertilizantes",
        },
    )
    assert r_forbidden.status_code == 403

    # ASISTENTE_BODEGA sí puede traspasar -> cambia bodega, stock_actual intacto
    tok_asist = await login_as(client, "162223334")
    r_ok = await client.post(
        "/api/v1/movimientos",
        headers=auth_headers(tok_asist["access_token"]),
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": prod_id,
            "tipo_operacion": "TRASPASO",
            "cantidad": 1.0,
            "bodega_destino": "Bodega de Fertilizantes",
        },
    )
    assert r_ok.status_code == 201, r_ok.text
    assert r_ok.json()["estado"] == "PROCESADO"

    ins_after = (
        await client.get(
            f"/api/v1/insumos/{prod_id}",
            headers=auth_headers(tok_asist["access_token"]),
        )
    ).json()
    assert ins_after["bodega"] == "Bodega de Fertilizantes"
    assert ins_after["stock_actual"] == pytest.approx(stock_inicial)


@pytest.mark.asyncio
async def test_ajuste_cantidad_cero_permitido_y_egreso_cero_rechazado(client):
    tok_admin = await login_as(client, "151112223")
    hdrs = auth_headers(tok_admin["access_token"])
    prod = await _create_isolated_product(client, hdrs, stock_actual=35.0)
    prod_id = prod["id_producto"]

    # EGRESO con cantidad=0 sigue rechazado con 422
    r_egreso_zero = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": prod_id,
            "tipo_operacion": "EGRESO",
            "cantidad": 0,
        },
    )
    assert r_egreso_zero.status_code == 422

    # AJUSTE con cantidad=0 permitido (201) y deja stock_actual en 0.0
    r_ajuste_zero = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": prod_id,
            "tipo_operacion": "AJUSTE",
            "cantidad": 0,
            "observacion": "Conteo físico en cero",
        },
    )
    assert r_ajuste_zero.status_code == 201, r_ajuste_zero.text

    ins_after = (await client.get(f"/api/v1/insumos/{prod_id}", headers=hdrs)).json()
    assert ins_after["stock_actual"] == pytest.approx(0.0)


@pytest.mark.asyncio
async def test_flujo_registro_pendiente_y_aprobacion_admin(client):
    rut_nuevo = f"19{uuid.uuid4().int % 10000000:07d}"
    pin_nuevo = "654321"

    # 1. Solicitud de registro queda PENDIENTE
    r_reg = await client.post(
        "/api/v1/auth/register-request",
        json={
            "identificador": rut_nuevo,
            "nombre_completo": "Operario Pendiente Prueba",
            "pin": pin_nuevo,
            "nombre_rol": "OPERARIO",
        },
    )
    assert r_reg.status_code == 201, r_reg.text
    reg_data = r_reg.json()
    assert reg_data["estado_aprobacion"] == "PENDIENTE"
    user_id = reg_data["id_usuario"]

    # 2. Login mientras PENDIENTE -> 403
    r_login_pending = await client.post(
        "/api/v1/auth/login",
        json={"rut": rut_nuevo, "pin": pin_nuevo},
    )
    assert r_login_pending.status_code == 403

    # 3. Admin lo ve en GET /api/v1/admin/usuarios/pendientes
    tok_admin = await login_as(client, "151112223")
    admin_hdrs = auth_headers(tok_admin["access_token"])

    r_pend = await client.get("/api/v1/admin/usuarios/pendientes", headers=admin_hdrs)
    assert r_pend.status_code == 200, r_pend.text
    pend_ids = [u["id_usuario"] for u in r_pend.json()]
    assert user_id in pend_ids

    # 4. Admin aprueba con {"aprobar": true}
    r_approve = await client.post(
        f"/api/v1/admin/usuarios/{user_id}/aprobar",
        headers=admin_hdrs,
        json={"aprobar": True},
    )
    assert r_approve.status_code == 200, r_approve.text
    assert r_approve.json()["estado_aprobacion"] == "APROBADO"
    assert r_approve.json()["activo"] is True

    # 5. Login posterior -> 200
    r_login_ok = await client.post(
        "/api/v1/auth/login",
        json={"rut": rut_nuevo, "pin": pin_nuevo},
    )
    assert r_login_ok.status_code == 200, r_login_ok.text
    assert "access_token" in r_login_ok.json()


@pytest.mark.asyncio
async def test_admin_reset_transacciones_confirm_y_flag_deshabilitado(client, monkeypatch):
    tok_admin = await login_as(client, "151112223")
    hdrs = auth_headers(tok_admin["access_token"])

    # Sin ?confirm=true -> 400
    r_no_confirm = await client.post("/api/v1/admin/reset-transacciones", headers=hdrs)
    assert r_no_confirm.status_code == 400

    # Con ALLOW_ADMIN_RESET=false -> 403
    try:
        monkeypatch.setenv("ALLOW_ADMIN_RESET", "false")
        get_settings.cache_clear()
        r_disabled = await client.post(
            "/api/v1/admin/reset-transacciones?confirm=true", headers=hdrs
        )
        assert r_disabled.status_code == 403
    finally:
        monkeypatch.undo()
        get_settings.cache_clear()


@pytest.mark.asyncio
async def test_rate_limit_login_por_ip_devuelve_429_con_retry_after(client, monkeypatch):
    rate_limit.reset()
    try:
        monkeypatch.setenv("RATE_LIMIT_ENABLED", "true")
        get_settings.cache_clear()

        # Límite en /api/v1/auth/login es 20 req / 60s; usar RUT inexistente evita lockout de usuarios reales
        for _ in range(20):
            r = await client.post(
                "/api/v1/auth/login",
                json={"rut": "998887776", "pin": "123456"},
            )
            assert r.status_code == 401

        r_limited = await client.post(
            "/api/v1/auth/login",
            json={"rut": "998887776", "pin": "123456"},
        )
        assert r_limited.status_code == 429
        assert "Retry-After" in r_limited.headers
        assert int(r_limited.headers["Retry-After"]) >= 1
    finally:
        monkeypatch.undo()
        get_settings.cache_clear()
        rate_limit.reset()


def test_jwt_secret_debil_en_produccion_lanza_runtime_error(monkeypatch):
    monkeypatch.setenv("ENV", "production")

    # Caso 1: prefijo dev-
    monkeypatch.setenv("JWT_SECRET_KEY", "dev-" + "x" * 40)
    with pytest.raises(RuntimeError):
        Settings()

    # Caso 2: longitud < 32
    monkeypatch.setenv("JWT_SECRET_KEY", "short-secret")
    with pytest.raises(RuntimeError):
        Settings()

    # Caso 3: ausente
    monkeypatch.delenv("JWT_SECRET_KEY", raising=False)
    with pytest.raises(RuntimeError):
        Settings()


def test_cors_wildcard_desactiva_allow_credentials(monkeypatch):
    try:
        monkeypatch.setenv("CORS_ORIGINS", "*")
        get_settings.cache_clear()
        app = create_app()
        cors_mw = [m for m in app.user_middleware if m.cls is CORSMiddleware]
        assert len(cors_mw) == 1
        assert cors_mw[0].kwargs["allow_origins"] == ["*"]
        assert cors_mw[0].kwargs["allow_credentials"] is False
    finally:
        monkeypatch.undo()
        get_settings.cache_clear()


def test_supabase_mirror_redacta_pin_hash():
    u = Usuario(
        id_usuario="user-1",
        id_rol=1,
        identificador="151112223",
        nombre_completo="Admin Test",
        pin_hash="$argon2id$v=19$m=65536,t=3,p=4$secrethash",
        activo=True,
        estado_aprobacion="APROBADO",
        failed_attempts=0,
    )
    serialized = supabase_mirror.serialize_usuario(u)
    assert serialized["pin_hash"] == "[REDACTED_IN_MIRROR]"
    assert "$argon2id$" not in str(serialized)


@pytest.mark.asyncio
async def test_ins_009_sembrado_en_bodega_sanitaria_y_medicamentos(client):
    tok = await login_as(client, "151112223")
    resp = await client.get("/api/v1/insumos", headers=auth_headers(tok["access_token"]))
    assert resp.status_code == 200
    items = resp.json()
    ins_009 = next((i for i in items if i["codigo"] == "INS-009"), None)
    assert ins_009 is not None
    assert ins_009["bodega"] == "Bodega Sanitaria y Medicamentos"


@pytest.mark.asyncio
async def test_run_schema_migrations_es_idempotente():
    engine = get_engine()
    first = await run_schema_migrations(engine)
    second = await run_schema_migrations(engine)
    assert first == []
    assert second == []
