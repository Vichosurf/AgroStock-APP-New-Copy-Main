import uuid

import pytest
from sqlalchemy import select

from backend import mongo_outbox, rate_limit
from backend.config import Settings, get_settings
from backend.database import get_session_maker
from backend.models import Bodega, CompraDetalle, Producto, RegistroAuditoria
from tests.test_agrostock import auth_headers, login_as


async def _create_audit_product(
    client,
    admin_headers: dict[str, str],
    *,
    stock_actual: float = 50.0,
    sku_prefix: str = "AUD",
) -> dict:
    sku = f"{sku_prefix}-{uuid.uuid4().hex[:8].upper()}"
    resp = await client.post(
        "/api/v1/insumos",
        headers=admin_headers,
        json={
            "id_bodega": 1,
            "id_categoria": 1,
            "codigo_sku": sku,
            "descripcion": f"Insumo Audit {sku}",
            "stock_actual": stock_actual,
            "stock_minimo": 5.0,
            "unidad_medida": "kg",
            "precio_referencia": 1000.0,
        },
    )
    assert resp.status_code == 201, resp.text
    return resp.json()


@pytest.mark.asyncio
async def test_inputs_malformados_y_extremos_movimientos_compras_y_productos(client):
    tok_admin = await login_as(client, "151112223")
    hdrs = auth_headers(tok_admin["access_token"])
    prod = await _create_audit_product(client, hdrs, stock_actual=100.0)
    prod_id = prod["id_producto"]

    # 1. Movimientos: cantidad negativa, 0 (en EGRESO/INGRESO/TRASPASO) y > 1_000_000 -> 422
    for tipo in ("EGRESO", "INGRESO", "TRASPASO"):
        for bad_qty in (-10.0, -0.001, 0, 1_000_000.01, 1_000_001):
            payload = {
                "id_transaccion_local": str(uuid.uuid4()),
                "id_producto": prod_id,
                "tipo_operacion": tipo,
                "cantidad": bad_qty,
            }
            if tipo == "INGRESO":
                payload["documento_referencia"] = "GD-EXT-001"
            if tipo == "TRASPASO":
                payload["bodega_destino"] = "Bodega de Fertilizantes"
            r = await client.post("/api/v1/movimientos", headers=hdrs, json=payload)
            assert r.status_code == 422, (
                f"Se esperaba 422 para {tipo} cantidad={bad_qty}, obtuvo {r.status_code}: {r.text}"
            )

    # AJUSTE: negativo y > 1_000_000 -> 422 (0 sí se permite en AJUSTE)
    for bad_adj in (-1.0, 1_000_000.01):
        r = await client.post(
            "/api/v1/movimientos",
            headers=hdrs,
            json={
                "id_transaccion_local": str(uuid.uuid4()),
                "id_producto": prod_id,
                "tipo_operacion": "AJUSTE",
                "cantidad": bad_adj,
            },
        )
        assert r.status_code == 422

    # 2. Compras: cantidad <= 0, cantidad > 1_000_000, costo_unitario negativo -> 422
    for bad_qty in (-5.0, 0, 1_000_000.5):
        r = await client.post(
            "/api/v1/compras",
            headers=hdrs,
            json={
                "proveedor_nombre": "Proveedor Test",
                "tipo_documento": "FACTURA",
                "numero_folio": f"FAC-BAD-{uuid.uuid4().hex[:6]}",
                "items": [
                    {
                        "id_producto": prod_id,
                        "cantidad": bad_qty,
                        "costo_unitario": 500.0,
                    }
                ],
            },
        )
        assert r.status_code == 422

    for bad_cost in (-0.01, -1000.0, 100_000_001.0):
        r = await client.post(
            "/api/v1/compras",
            headers=hdrs,
            json={
                "proveedor_nombre": "Proveedor Test",
                "tipo_documento": "FACTURA",
                "numero_folio": f"FAC-COST-{uuid.uuid4().hex[:6]}",
                "items": [
                    {
                        "id_producto": prod_id,
                        "cantidad": 2.0,
                        "costo_unitario": bad_cost,
                    }
                ],
            },
        )
        assert r.status_code == 422

    # 3. Productos: stock_actual, stock_minimo y precio_referencia negativos -> 422
    for field_name in ("stock_actual", "stock_minimo", "precio_referencia"):
        bad_product = {
            "id_bodega": 1,
            "id_categoria": 1,
            "codigo_sku": f"NEG-{uuid.uuid4().hex[:6].upper()}",
            "descripcion": "Producto Negativo",
            "stock_actual": 10.0,
            "stock_minimo": 2.0,
            "unidad_medida": "kg",
            "precio_referencia": 100.0,
        }
        bad_product[field_name] = -0.5
        r_prod = await client.post("/api/v1/insumos", headers=hdrs, json=bad_product)
        assert r_prod.status_code == 422, (
            f"Se esperaba 422 para {field_name}=-0.5, obtuvo {r_prod.status_code}"
        )


@pytest.mark.asyncio
async def test_nan_e_infinity_en_json_devuelve_422(client):
    """
    NaN / Infinity / -Infinity en payloads JSON deben ser rechazados con HTTP 422
    controlado (sin propagar ValueError ni devolver 500).
    """
    tok_admin = await login_as(client, "151112223")
    hdrs = {
        **auth_headers(tok_admin["access_token"]),
        "Content-Type": "application/json",
    }
    prod = await _create_audit_product(
        client, auth_headers(tok_admin["access_token"]), stock_actual=20.0
    )
    prod_id = prod["id_producto"]

    for literal in ("NaN", "Infinity", "-Infinity"):
        raw_mov = (
            '{"id_transaccion_local": "'
            + str(uuid.uuid4())
            + f'", "id_producto": {prod_id}, "tipo_operacion": "EGRESO", "cantidad": {literal}}}'
        ).encode("utf-8")
        r_mov = await client.post("/api/v1/movimientos", headers=hdrs, content=raw_mov)
        assert r_mov.status_code == 422, r_mov.text
        assert "traceback" not in r_mov.text.lower()

        raw_compra = (
            '{"proveedor_nombre": "Prov NaN", "tipo_documento": "FACTURA", '
            f'"numero_folio": "NAN-{uuid.uuid4().hex[:6]}", '
            f'"items": [{{"id_producto": {prod_id}, "cantidad": 1, "costo_unitario": {literal}}}]}}'
        ).encode("utf-8")
        r_cmp = await client.post("/api/v1/compras", headers=hdrs, content=raw_compra)
        assert r_cmp.status_code == 422, r_cmp.text
        assert "traceback" not in r_cmp.text.lower()

        raw_prod = (
            '{"id_bodega": 1, "id_categoria": 1, '
            f'"codigo_sku": "NAN-{uuid.uuid4().hex[:6]}", "descripcion": "Prod NaN", '
            f'"stock_actual": {literal}, "stock_minimo": 1.0, "unidad_medida": "kg"}}'
        ).encode("utf-8")
        r_prd = await client.post("/api/v1/insumos", headers=hdrs, content=raw_prod)
        assert r_prd.status_code == 422, r_prd.text
        assert "traceback" not in r_prd.text.lower()


@pytest.mark.asyncio
async def test_rbac_estricto_compras_y_register_request(client):
    tok_admin = await login_as(client, "151112223")
    admin_hdrs = auth_headers(tok_admin["access_token"])
    prod = await _create_audit_product(client, admin_hdrs, stock_actual=10.0)
    prod_id = prod["id_producto"]

    tok_oper = await login_as(client, "14821903K")
    oper_hdrs = auth_headers(tok_oper["access_token"])

    tok_san = await login_as(client, "173334445")
    san_hdrs = auth_headers(tok_san["access_token"])

    compra_payload = {
        "proveedor_nombre": "VetSur Osorno",
        "tipo_documento": "FACTURA",
        "numero_folio": f"FAC-RBAC-{uuid.uuid4().hex[:6]}",
        "items": [{"id_producto": prod_id, "cantidad": 2.0, "costo_unitario": 1000.0}],
    }

    # POST /api/v1/compras: OPERARIO y OPERARIO_SANITARIO deben recibir 403
    r_post_oper = await client.post("/api/v1/compras", headers=oper_hdrs, json=compra_payload)
    assert r_post_oper.status_code == 403

    r_post_san = await client.post("/api/v1/compras", headers=san_hdrs, json=compra_payload)
    assert r_post_san.status_code == 403

    # GET /api/v1/compras: OPERARIO y OPERARIO_SANITARIO deben recibir 403; ASISTENTE_BODEGA 200
    r_get_oper = await client.get("/api/v1/compras", headers=oper_hdrs)
    assert r_get_oper.status_code == 403

    r_get_san = await client.get("/api/v1/compras", headers=san_hdrs)
    assert r_get_san.status_code == 403

    tok_asist = await login_as(client, "162223334")
    r_get_asist = await client.get(
        "/api/v1/compras", headers=auth_headers(tok_asist["access_token"])
    )
    assert r_get_asist.status_code == 200

    # Sin token debe ser 401
    r_get_anon = await client.get("/api/v1/compras")
    assert r_get_anon.status_code == 401

    # POST /api/v1/auth/register-request rechaza ADMINISTRADOR (422)
    r_reg_admin = await client.post(
        "/api/v1/auth/register-request",
        json={
            "identificador": f"19{uuid.uuid4().int % 10000000:07d}",
            "nombre_completo": "Intento Escalacion Admin",
            "pin": "654321",
            "nombre_rol": "ADMINISTRADOR",
        },
    )
    assert r_reg_admin.status_code == 422


@pytest.mark.asyncio
async def test_patrones_sqli_en_sku_folio_diio_e_identificador_sin_500(client):
    tok_admin = await login_as(client, "151112223")
    admin_hdrs = auth_headers(tok_admin["access_token"])
    prod = await _create_audit_product(client, admin_hdrs, stock_actual=30.0)
    prod_id = prod["id_producto"]

    sqli_payloads = [
        "' OR '1'='1",
        '"; DROP TABLE producto;--',
        "1' UNION SELECT * FROM usuario--",
    ]

    for sqli in sqli_payloads:
        # 1. codigo_sku al crear producto (SQLAlchemy parametrizado: crea literal o valida longitud sin 500)
        sku_val = f"SQLI-{uuid.uuid4().hex[:4]}-{sqli}"[:60]
        r_sku = await client.post(
            "/api/v1/insumos",
            headers=admin_hdrs,
            json={
                "id_bodega": 1,
                "id_categoria": 1,
                "codigo_sku": sku_val,
                "descripcion": "Test SQLi SKU",
                "stock_actual": 5.0,
                "stock_minimo": 1.0,
                "unidad_medida": "kg",
            },
        )
        assert r_sku.status_code in (201, 400, 409, 422), r_sku.text
        assert "traceback" not in r_sku.text.lower()

        # 2. numero_folio en compra
        r_folio = await client.post(
            "/api/v1/compras",
            headers=admin_hdrs,
            json={
                "proveedor_nombre": "Proveedor SQLi",
                "tipo_documento": "FACTURA",
                "numero_folio": sqli,
                "items": [{"id_producto": prod_id, "cantidad": 1.0, "costo_unitario": 100.0}],
            },
        )
        assert r_folio.status_code in (201, 400, 422), r_folio.text
        assert "traceback" not in r_folio.text.lower()

        # 3. diio en endpoint de verificación y en movimiento sanitario (producto 9)
        r_diio_get = await client.get(f"/api/v1/animales/{sqli}", headers=admin_hdrs)
        assert r_diio_get.status_code in (400, 404, 422)
        assert "traceback" not in r_diio_get.text.lower()

        r_diio_mov = await client.post(
            "/api/v1/movimientos",
            headers=admin_hdrs,
            json={
                "id_transaccion_local": str(uuid.uuid4()),
                "id_producto": 9,
                "tipo_operacion": "EGRESO",
                "cantidad": 1.0,
                "diio": sqli[:40],
            },
        )
        assert r_diio_mov.status_code in (400, 404, 422)
        assert "traceback" not in r_diio_mov.text.lower()

        # 4. identificador en login y register-request
        r_login = await client.post(
            "/api/v1/auth/login",
            json={"identificador": sqli[:30], "pin": "123456"},
        )
        assert r_login.status_code in (401, 422)
        assert "traceback" not in r_login.text.lower()

        r_reg = await client.post(
            "/api/v1/auth/register-request",
            json={
                "identificador": sqli[:30],
                "nombre_completo": "Usuario SQLi",
                "pin": "123456",
                "nombre_rol": "OPERARIO",
            },
        )
        assert r_reg.status_code in (201, 400, 409, 422)
        assert "traceback" not in r_reg.text.lower()

    # Verificar integridad: tabla producto sigue existiendo y accesible
    r_list = await client.get("/api/v1/insumos", headers=admin_hdrs)
    assert r_list.status_code == 200
    assert len(r_list.json()) >= 13


@pytest.mark.asyncio
async def test_precision_numerica_compra_multiitem_decimales_y_stock(client):
    tok_admin = await login_as(client, "151112223")
    hdrs = auth_headers(tok_admin["access_token"])

    p1 = await _create_audit_product(client, hdrs, stock_actual=10.125)
    p2 = await _create_audit_product(client, hdrs, stock_actual=0.5)
    p3 = await _create_audit_product(client, hdrs, stock_actual=7.333)

    items = [
        {"id_producto": p1["id_producto"], "cantidad": 2.345, "costo_unitario": 1234.56},
        {"id_producto": p2["id_producto"], "cantidad": 0.125, "costo_unitario": 999.99},
        {"id_producto": p3["id_producto"], "cantidad": 3.5, "costo_unitario": 450.75},
    ]
    expected_subtotals = [round(it["cantidad"] * it["costo_unitario"], 2) for it in items]
    expected_total = round(sum(expected_subtotals), 2)

    r_compra = await client.post(
        "/api/v1/compras",
        headers=hdrs,
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "proveedor_nombre": "Insumos Precisión Austral",
            "tipo_documento": "FACTURA",
            "numero_folio": f"FAC-PREC-{uuid.uuid4().hex[:6]}",
            "items": items,
        },
    )
    assert r_compra.status_code == 201, r_compra.text
    body = r_compra.json()
    assert body["monto_total"] == pytest.approx(expected_total, abs=1e-6)

    # Verificar subtotales persistidos en compra_detalle y stock exacto en producto
    session_maker = get_session_maker()
    async with session_maker() as db:
        detalles = (
            await db.execute(
                select(CompraDetalle).where(CompraDetalle.id_compra == body["id_compra"])
            )
        ).scalars().all()
        assert len(detalles) == 3
        det_by_prod = {d.id_producto: d for d in detalles}
        for it, exp_sub in zip(items, expected_subtotals):
            det = det_by_prod[it["id_producto"]]
            assert float(det.subtotal) == pytest.approx(exp_sub, abs=1e-6)
        assert round(sum(float(d.subtotal) for d in detalles), 2) == pytest.approx(
            expected_total, abs=1e-6
        )

        for prod_init, it in zip((p1, p2, p3), items):
            db_prod = (
                await db.execute(
                    select(Producto).where(Producto.id_producto == prod_init["id_producto"])
                )
            ).scalar_one()
            expected_stock = round(prod_init["stock_actual"] + it["cantidad"], 3)
            assert float(db_prod.stock_actual) == pytest.approx(expected_stock, abs=1e-6)


@pytest.mark.asyncio
async def test_bloqueo_tras_5_intentos_fallidos_pin_y_errores_sin_stack_trace(client):
    # Crear usuario aislado para no bloquear usuarios demo usados por otros tests
    tok_admin = await login_as(client, "151112223")
    admin_hdrs = auth_headers(tok_admin["access_token"])

    rut_lock = f"18{uuid.uuid4().int % 10000000:07d}"
    r_create = await client.post(
        "/api/v1/admin/usuarios",
        headers=admin_hdrs,
        json={
            "identificador": rut_lock,
            "nombre_completo": "Usuario Lockout Audit",
            "pin": "246810",
            "nombre_rol": "OPERARIO",
        },
    )
    assert r_create.status_code == 201, r_create.text

    # 5 intentos fallidos -> todos 401 sin filtrar detalles internos
    for attempt in range(5):
        r_fail = await client.post(
            "/api/v1/auth/login",
            json={"identificador": rut_lock, "pin": "000000"},
        )
        assert r_fail.status_code == 401, f"Intento {attempt + 1} devolvió {r_fail.status_code}"
        assert "traceback" not in r_fail.text.lower()
        assert "argon2" not in r_fail.text.lower()
        assert "pin_hash" not in r_fail.text.lower()

    # 6to intento (incluso con PIN correcto) -> 429 cuenta bloqueada temporalmente
    r_locked = await client.post(
        "/api/v1/auth/login",
        json={"identificador": rut_lock, "pin": "246810"},
    )
    assert r_locked.status_code == 429
    detail = r_locked.json()["detail"].lower()
    assert "bloqueada" in detail
    assert "traceback" not in r_locked.text.lower()

    # Verificar manejo controlado ante JSON inválido y endpoints inexistentes
    r_bad_json = await client.post(
        "/api/v1/auth/login",
        headers={"Content-Type": "application/json"},
        content=b"{json_invalido",
    )
    assert r_bad_json.status_code == 422
    assert "traceback" not in r_bad_json.text.lower()


@pytest.mark.asyncio
async def test_verify_pin_lockout_auditoria_y_rate_limit(client, monkeypatch):
    tok_admin = await login_as(client, "151112223")
    admin_hdrs = auth_headers(tok_admin["access_token"])

    rut_user = f"18{uuid.uuid4().int % 10000000:07d}"
    r_create = await client.post(
        "/api/v1/admin/usuarios",
        headers=admin_hdrs,
        json={
            "identificador": rut_user,
            "nombre_completo": "Usuario VerifyPin Lockout",
            "pin": "246810",
            "nombre_rol": "OPERARIO",
        },
    )
    assert r_create.status_code == 201, r_create.text
    user_id = r_create.json()["id_usuario"]

    tok_user = await login_as(client, rut_user, pin="246810")
    user_hdrs = auth_headers(tok_user["access_token"])

    # 1 intento fallido y luego PIN válido resetea failed_attempts
    r_one_fail = await client.post(
        "/api/v1/auth/verify-pin", headers=user_hdrs, json={"pin": "000000"}
    )
    assert r_one_fail.status_code == 401
    r_ok = await client.post(
        "/api/v1/auth/verify-pin", headers=user_hdrs, json={"pin": "246810"}
    )
    assert r_ok.status_code == 200
    assert r_ok.json() == {"valid": True, "id_usuario": user_id}

    # 5 intentos fallidos consecutivos -> 401 y luego lockout 429
    for _ in range(5):
        r_fail = await client.post(
            "/api/v1/auth/verify-pin", headers=user_hdrs, json={"pin": "000000"}
        )
        assert r_fail.status_code == 401

    r_locked = await client.post(
        "/api/v1/auth/verify-pin", headers=user_hdrs, json={"pin": "246810"}
    )
    assert r_locked.status_code == 429

    # Verificar registro de auditoría VERIFY_PIN_FALLIDO
    async with get_session_maker()() as db:
        audits = (
            await db.execute(
                select(RegistroAuditoria).where(
                    RegistroAuditoria.id_usuario == user_id,
                    RegistroAuditoria.accion == "VERIFY_PIN_FALLIDO",
                )
            )
        ).scalars().all()
        assert len(audits) >= 6

    # Verificar rate limiting por IP (10 req / 60s)
    rate_limit.reset()
    try:
        monkeypatch.setenv("RATE_LIMIT_ENABLED", "true")
        get_settings.cache_clear()
        for _ in range(10):
            r_rl = await client.post(
                "/api/v1/auth/verify-pin", headers=admin_hdrs, json={"pin": "123456"}
            )
            assert r_rl.status_code == 200
        r_blocked = await client.post(
            "/api/v1/auth/verify-pin", headers=admin_hdrs, json={"pin": "123456"}
        )
        assert r_blocked.status_code == 429
        assert "Retry-After" in r_blocked.headers
    finally:
        monkeypatch.undo()
        get_settings.cache_clear()
        rate_limit.reset()


@pytest.mark.asyncio
async def test_compras_mes_fuera_de_rango_precio_referencia_y_overflow_numeric(client):
    tok_admin = await login_as(client, "151112223")
    hdrs = auth_headers(tok_admin["access_token"])
    prod = await _create_audit_product(client, hdrs, stock_actual=10.0)
    prod_id = prod["id_producto"]

    # mes fuera de rango 1900..2100 -> 400
    for bad_mes in ("9999-12", "1899-01", "2101-05", "2026-13", "invalido"):
        r_mes = await client.get(f"/api/v1/compras?mes={bad_mes}", headers=hdrs)
        assert r_mes.status_code == 400, f"mes={bad_mes}: {r_mes.status_code}"

    # POST /compras con costo_unitario > 0 actualiza precio_referencia
    r_cmp = await client.post(
        "/api/v1/compras",
        headers=hdrs,
        json={
            "proveedor_nombre": "Proveedor Precio Ref",
            "tipo_documento": "FACTURA",
            "numero_folio": f"FAC-PREF-{uuid.uuid4().hex[:6]}",
            "items": [{"id_producto": prod_id, "cantidad": 2.0, "costo_unitario": 4750.0}],
        },
    )
    assert r_cmp.status_code == 201, r_cmp.text
    prod_after = (await client.get(f"/api/v1/insumos/{prod_id}", headers=hdrs)).json()
    assert prod_after["precio_referencia"] == pytest.approx(4750.0)

    # Overflow Numeric(14,2): subtotal >= 1e12 o suma >= 1e12 -> 422
    r_sub_over = await client.post(
        "/api/v1/compras",
        headers=hdrs,
        json={
            "proveedor_nombre": "Proveedor Overflow",
            "tipo_documento": "FACTURA",
            "numero_folio": "FAC-OVER-1",
            "items": [{"id_producto": prod_id, "cantidad": 20_000.0, "costo_unitario": 60_000_000.0}],
        },
    )
    assert r_sub_over.status_code == 422

    r_tot_over = await client.post(
        "/api/v1/compras",
        headers=hdrs,
        json={
            "proveedor_nombre": "Proveedor Overflow Sum",
            "tipo_documento": "FACTURA",
            "numero_folio": "FAC-OVER-2",
            "items": [
                {"id_producto": prod_id, "cantidad": 10_000.0, "costo_unitario": 60_000_000.0},
                {"id_producto": prod_id, "cantidad": 10_000.0, "costo_unitario": 60_000_000.0},
            ],
        },
    )
    assert r_tot_over.status_code == 422


@pytest.mark.asyncio
async def test_validacion_limites_producto_tx_id_e_insumo_id_422(client):
    tok_admin = await login_as(client, "151112223")
    hdrs = auth_headers(tok_admin["access_token"])
    prod = await _create_audit_product(client, hdrs, stock_actual=20.0)
    prod_id = prod["id_producto"]

    # ProductoCreate límites superiores -> 422
    for field, bad_val in (
        ("stock_actual", 1_000_000.01),
        ("stock_minimo", 1_000_000.01),
        ("precio_referencia", 100_000_000.01),
    ):
        payload = {
            "id_bodega": 1,
            "id_categoria": 1,
            "codigo_sku": f"LIM-{uuid.uuid4().hex[:6].upper()}",
            "descripcion": "Producto Limite",
            "stock_actual": 1.0,
            "stock_minimo": 1.0,
            "unidad_medida": "kg",
            "precio_referencia": 10.0,
        }
        payload[field] = bad_val
        r = await client.post("/api/v1/insumos", headers=hdrs, json=payload)
        assert r.status_code == 422, f"{field}={bad_val}: {r.status_code}"

    # ProductoUpdate límites superiores -> 422
    for field, bad_val in (
        ("stock_minimo", 1_000_000.01),
        ("precio_referencia", 100_000_000.01),
    ):
        r = await client.patch(
            f"/api/v1/insumos/{prod_id}", headers=hdrs, json={field: bad_val}
        )
        assert r.status_code == 422

    # MovimientoItemIn: id_transaccion_local / client_transaction_id > 36 -> 422
    for tx_field in ("id_transaccion_local", "client_transaction_id"):
        r = await client.post(
            "/api/v1/movimientos",
            headers=hdrs,
            json={
                tx_field: "a" * 37,
                "id_producto": prod_id,
                "tipo_operacion": "EGRESO",
                "cantidad": 1.0,
            },
        )
        assert r.status_code == 422

    # MovimientoItemIn: insumo_id no numérico o < 1 -> 422 (no 500)
    for bad_insumo_id in ("abc", "0", "-5"):
        r = await client.post(
            "/api/v1/movimientos",
            headers=hdrs,
            json={
                "id_transaccion_local": str(uuid.uuid4()),
                "insumo_id": bad_insumo_id,
                "tipo_operacion": "EGRESO",
                "cantidad": 1.0,
            },
        )
        assert r.status_code == 422, f"insumo_id={bad_insumo_id}: {r.status_code}"


@pytest.mark.asyncio
async def test_movimiento_rbac_antes_idempotencia_y_traspaso_misma_bodega(client):
    tok_asist = await login_as(client, "162223334")
    asist_hdrs = auth_headers(tok_asist["access_token"])
    tok_oper = await login_as(client, "14821903K")
    oper_hdrs = auth_headers(tok_oper["access_token"])
    tok_san = await login_as(client, "173334445")
    san_hdrs = auth_headers(tok_san["access_token"])

    # 1. Asistente registra un INGRESO válido
    tx_ing = str(uuid.uuid4())
    r_ing = await client.post(
        "/api/v1/movimientos",
        headers=asist_hdrs,
        json={
            "id_transaccion_local": tx_ing,
            "id_producto": 1,
            "tipo_operacion": "INGRESO",
            "cantidad": 2.0,
            "documento_referencia": "GD-RBAC-IDEMP",
        },
    )
    assert r_ing.status_code == 201

    # OPERARIO reenvía el mismo tx_id como INGRESO -> debe ser 403 (RBAC antes de idempotencia)
    r_replay_ing = await client.post(
        "/api/v1/movimientos",
        headers=oper_hdrs,
        json={
            "id_transaccion_local": tx_ing,
            "id_producto": 1,
            "tipo_operacion": "INGRESO",
            "cantidad": 2.0,
            "documento_referencia": "GD-RBAC-IDEMP",
        },
    )
    assert r_replay_ing.status_code == 403

    # 2. OPERARIO_SANITARIO registra EGRESO con DIIO en producto 9
    tx_diio = str(uuid.uuid4())
    r_diio = await client.post(
        "/api/v1/movimientos",
        headers=san_hdrs,
        json={
            "id_transaccion_local": tx_diio,
            "id_producto": 9,
            "tipo_operacion": "EGRESO",
            "cantidad": 1.0,
            "diio": "CL-123456789",
        },
    )
    assert r_diio.status_code == 201

    # OPERARIO sin permiso EGRESO_DIIO reenvía el mismo tx_id -> 403
    r_replay_diio = await client.post(
        "/api/v1/movimientos",
        headers=oper_hdrs,
        json={
            "id_transaccion_local": tx_diio,
            "id_producto": 9,
            "tipo_operacion": "EGRESO",
            "cantidad": 1.0,
            "diio": "CL-123456789",
        },
    )
    assert r_replay_diio.status_code == 403

    # 3. TRASPASO a la misma bodega origen -> 400
    tok_admin = await login_as(client, "151112223")
    prod = await _create_audit_product(
        client, auth_headers(tok_admin["access_token"]), stock_actual=10.0
    )
    r_same_bod = await client.post(
        "/api/v1/movimientos",
        headers=asist_hdrs,
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": prod["id_producto"],
            "tipo_operacion": "TRASPASO",
            "cantidad": 1.0,
            "id_bodega_destino": 1,
        },
    )
    assert r_same_bod.status_code == 400
    assert r_same_bod.json()["detail"] == "La bodega destino debe ser distinta a la bodega origen."


@pytest.mark.asyncio
async def test_admin_self_protection_revoca_tokens_insumos_fk_y_limits(client):
    tok_admin = await login_as(client, "151112223")
    admin_hdrs = auth_headers(tok_admin["access_token"])
    admin_id = tok_admin["id_usuario"]

    # 1. Query limits en /movimientos y /admin/auditoria
    for bad_lim in (0, -1, 201):
        r_m = await client.get(f"/api/v1/movimientos?limit={bad_lim}", headers=admin_hdrs)
        assert r_m.status_code == 422
    for bad_lim in (0, -1, 501):
        r_a = await client.get(f"/api/v1/admin/auditoria?limit={bad_lim}", headers=admin_hdrs)
        assert r_a.status_code == 422

    # 2. Admin no puede desactivarse ni degradar su propio rol -> 400
    r_self_deact = await client.patch(
        f"/api/v1/admin/usuarios/{admin_id}",
        headers=admin_hdrs,
        json={"activo": False},
    )
    assert r_self_deact.status_code == 400
    assert r_self_deact.json()["detail"] == "No puedes desactivar o degradar tu propia cuenta."

    r_self_demote = await client.patch(
        f"/api/v1/admin/usuarios/{admin_id}",
        headers=admin_hdrs,
        json={"nombre_rol": "OPERARIO"},
    )
    assert r_self_demote.status_code == 400
    assert r_self_demote.json()["detail"] == "No puedes desactivar o degradar tu propia cuenta."

    # 3. Al cambiar PIN o rol de otro usuario, sus refresh tokens activos quedan revocados
    rut_target = f"18{uuid.uuid4().int % 10000000:07d}"
    r_usr = await client.post(
        "/api/v1/admin/usuarios",
        headers=admin_hdrs,
        json={
            "identificador": rut_target,
            "nombre_completo": "Target Revoke",
            "pin": "111222",
            "nombre_rol": "OPERARIO",
        },
    )
    assert r_usr.status_code == 201
    target_id = r_usr.json()["id_usuario"]

    tok_target = await login_as(client, rut_target, pin="111222")
    r_patch_pin = await client.patch(
        f"/api/v1/admin/usuarios/{target_id}",
        headers=admin_hdrs,
        json={"pin": "333444"},
    )
    assert r_patch_pin.status_code == 200
    r_ref_revoked = await client.post(
        "/api/v1/auth/refresh", json={"refresh_token": tok_target["refresh_token"]}
    )
    assert r_ref_revoked.status_code == 401

    tok_target2 = await login_as(client, rut_target, pin="333444")
    r_patch_role = await client.patch(
        f"/api/v1/admin/usuarios/{target_id}",
        headers=admin_hdrs,
        json={"nombre_rol": "ASISTENTE_BODEGA"},
    )
    assert r_patch_role.status_code == 200
    r_ref_revoked2 = await client.post(
        "/api/v1/auth/refresh", json={"refresh_token": tok_target2["refresh_token"]}
    )
    assert r_ref_revoked2.status_code == 401

    # 4. PATCH /api/v1/insumos/{id}: valida Bodega activa y Categoria existente -> 400
    prod = await _create_audit_product(client, admin_hdrs)
    prod_id = prod["id_producto"]

    r_bad_bod = await client.patch(
        f"/api/v1/insumos/{prod_id}", headers=admin_hdrs, json={"id_bodega": 999999}
    )
    assert r_bad_bod.status_code == 400

    r_bad_cat = await client.patch(
        f"/api/v1/insumos/{prod_id}", headers=admin_hdrs, json={"id_categoria": 999999}
    )
    assert r_bad_cat.status_code == 400

    # Bodega inactiva también debe retornar 400
    async with get_session_maker()() as db:
        inact_bod = Bodega(nombre_ubicacion="Bodega Inactiva Test", activo=False)
        db.add(inact_bod)
        await db.commit()
        await db.refresh(inact_bod)
        inact_bod_id = inact_bod.id_bodega

    r_inact_bod = await client.patch(
        f"/api/v1/insumos/{prod_id}", headers=admin_hdrs, json={"id_bodega": inact_bod_id}
    )
    assert r_inact_bod.status_code == 400


def test_config_fail_closed_rate_limit_cleanup_y_mongo_client_cache(monkeypatch):
    # 1. config.py fail-closed para entornos distintos a development/test
    monkeypatch.setenv("ENV", "staging")
    monkeypatch.delenv("JWT_SECRET_KEY", raising=False)
    monkeypatch.delenv("SEED_DEMO_USERS", raising=False)
    monkeypatch.delenv("ALLOW_ADMIN_RESET", raising=False)
    with pytest.raises(RuntimeError):
        Settings()

    monkeypatch.setenv("JWT_SECRET_KEY", "super-strong-production-secret-key-2026-xyz!")
    st = Settings()
    assert st.SEED_DEMO_USERS is False
    assert st.ALLOW_ADMIN_RESET is False

    # 2. SlidingWindowRateLimiter purga entradas expiradas cuando len(_hits) > 1000
    now_t = [1000.0]
    monkeypatch.setattr(rate_limit.time, "monotonic", lambda: now_t[0])
    rl = rate_limit.SlidingWindowRateLimiter()
    for idx in range(1005):
        rl.check(f"10.0.{idx // 256}.{idx % 256}", "test_purge", 5, 60.0)
    assert len(rl._hits) == 1005
    # Avanzar tiempo más allá de la ventana y verificar purga en siguiente check()
    now_t[0] = 1070.0
    rl.check("10.0.99.99", "test_purge", 5, 60.0)
    assert len(rl._hits) == 1

    # 3. mongo_outbox reutiliza _mongo_client y lo cierra al cambiar MONGODB_URI
    created_clients = []

    class DummyCol:
        def create_index(self, *args, **kwargs):
            return "idx"

    class DummyDB:
        def __getitem__(self, name):
            return DummyCol()

    class DummyMongoClient:
        def __init__(self, uri, **kwargs):
            self.uri = uri
            self.closed = False
            created_clients.append(self)

        def __getitem__(self, name):
            return DummyDB()

        def close(self):
            self.closed = True

    monkeypatch.setattr(mongo_outbox, "MongoClient", DummyMongoClient)
    mongo_outbox._mongo_client = None
    mongo_outbox._mongo_client_uri = None
    try:
        monkeypatch.setenv("MONGODB_URI", "mongodb://host1:27017")
        get_settings.cache_clear()
        assert mongo_outbox.get_mongo_collection() is not None
        assert mongo_outbox.get_mongo_collection() is not None
        assert len(created_clients) == 1
        assert created_clients[0].closed is False

        monkeypatch.setenv("MONGODB_URI", "mongodb://host2:27017")
        get_settings.cache_clear()
        assert mongo_outbox.get_mongo_collection() is not None
        assert len(created_clients) == 2
        assert created_clients[0].closed is True
        assert created_clients[1].closed is False

        monkeypatch.delenv("MONGODB_URI", raising=False)
        get_settings.cache_clear()
        assert mongo_outbox.get_mongo_collection() is None
        assert created_clients[1].closed is True
    finally:
        mongo_outbox._mongo_client = None
        mongo_outbox._mongo_client_uri = None
        monkeypatch.undo()
        get_settings.cache_clear()
