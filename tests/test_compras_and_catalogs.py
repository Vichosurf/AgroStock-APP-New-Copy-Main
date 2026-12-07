from datetime import datetime, timezone
import uuid

import pytest
from sqlalchemy import select

from backend.database import get_session_maker
from backend.models import Movimiento, RegistroAuditoria, SyncOutbox
from tests.test_agrostock import auth_headers, login_as


async def _create_test_product(client, admin_headers, *, stock_actual: float = 10.0) -> dict:
    sku = f"CMP-{uuid.uuid4().hex[:8].upper()}"
    resp = await client.post(
        "/api/v1/insumos",
        headers=admin_headers,
        json={
            "id_bodega": 1,
            "id_categoria": 1,
            "codigo_sku": sku,
            "descripcion": f"Insumo Compra {sku}",
            "stock_actual": stock_actual,
            "stock_minimo": 5.0,
            "unidad_medida": "kg",
            "precio_referencia": 1000.0,
            "lote": "INIT-001",
            "fecha_vencimiento": "2027-06-30",
            "dias_resguardo_leche": 0,
        },
    )
    assert resp.status_code == 201, resp.text
    return resp.json()


@pytest.mark.asyncio
async def test_post_compra_incrementa_stock_calcula_monto_y_rbac_operario(client):
    tok_admin = await login_as(client, "151112223")
    admin_hdrs = auth_headers(tok_admin["access_token"])

    p1 = await _create_test_product(client, admin_hdrs, stock_actual=20.0)
    p2 = await _create_test_product(client, admin_hdrs, stock_actual=5.0)

    # OPERARIO no tiene permiso INGRESO_DOCUMENTO -> 403
    tok_oper = await login_as(client, "14821903K")
    oper_hdrs = auth_headers(tok_oper["access_token"])
    r_forbidden = await client.post(
        "/api/v1/compras",
        headers=oper_hdrs,
        json={
            "proveedor_nombre": "VetSur Osorno",
            "tipo_documento": "FACTURA",
            "numero_folio": "FAC-9901",
            "items": [
                {"id_producto": p1["id_producto"], "cantidad": 5.0, "costo_unitario": 540.0}
            ],
        },
    )
    assert r_forbidden.status_code == 403

    # Folio vacío -> 400
    r_empty_folio = await client.post(
        "/api/v1/compras",
        headers=admin_hdrs,
        json={
            "proveedor_nombre": "VetSur Osorno",
            "tipo_documento": "GUIA_DESPACHO",
            "numero_folio": "   ",
            "items": [
                {"id_producto": p1["id_producto"], "cantidad": 5.0, "costo_unitario": 540.0}
            ],
        },
    )
    assert r_empty_folio.status_code == 400

    # ASISTENTE_BODEGA sí tiene INGRESO_DOCUMENTO -> 201
    tok_asist = await login_as(client, "162223334")
    asist_hdrs = auth_headers(tok_asist["access_token"])
    tx_local = str(uuid.uuid4())
    r_ok = await client.post(
        "/api/v1/compras",
        headers=asist_hdrs,
        json={
            "id_transaccion_local": tx_local,
            "proveedor_nombre": "VetSur Osorno",
            "id_proveedor": 2,
            "tipo_documento": "FACTURA",
            "numero_folio": "FAC-2026-0042",
            "items": [
                {
                    "id_producto": p1["id_producto"],
                    "cantidad": 10.0,
                    "costo_unitario": 540.0,
                    "lote": "LOT-NEW-01",
                    "fecha_vencimiento": "2028-01-15",
                },
                {
                    "id_producto": p2["id_producto"],
                    "cantidad": 4.0,
                    "costo_unitario": 3200.0,
                },
            ],
        },
    )
    assert r_ok.status_code == 201, r_ok.text
    body = r_ok.json()
    assert "id_compra" in body
    assert body["items_count"] == 2
    # 10 * 540 + 4 * 3200 = 5400 + 12800 = 18200
    assert body["monto_total"] == pytest.approx(18200.0)

    # Verificar incremento de stock y actualización de lote/fecha_vencimiento
    p1_after = (await client.get(f"/api/v1/insumos/{p1['id_producto']}", headers=admin_hdrs)).json()
    p2_after = (await client.get(f"/api/v1/insumos/{p2['id_producto']}", headers=admin_hdrs)).json()
    assert p1_after["stock_actual"] == pytest.approx(30.0)
    assert p1_after["lote"] == "LOT-NEW-01"
    assert p1_after["fecha_vencimiento"] == "2028-01-15"
    assert p2_after["stock_actual"] == pytest.approx(9.0)

    # Verificar Movimiento, RegistroAuditoria y SyncOutbox generados
    session_maker = get_session_maker()
    async with session_maker() as db:
        movs = (
            await db.execute(
                select(Movimiento).where(Movimiento.documento_referencia == "FAC-2026-0042")
            )
        ).scalars().all()
        assert len(movs) == 2
        assert all(m.tipo_operacion == "INGRESO" for m in movs)

        audit = (
            await db.execute(
                select(RegistroAuditoria).where(
                    RegistroAuditoria.accion == "COMPRA_INGRESO",
                    RegistroAuditoria.id_entidad == body["id_compra"],
                )
            )
        ).scalar_one_or_none()
        assert audit is not None

        outbox_rows = (
            await db.execute(
                select(SyncOutbox).where(
                    SyncOutbox.id_movimiento.in_([m.id_movimiento for m in movs])
                )
            )
        ).scalars().all()
        assert len(outbox_rows) == 2


@pytest.mark.asyncio
async def test_get_compras_y_filtro_mes(client):
    tok_admin = await login_as(client, "151112223")
    hdrs = auth_headers(tok_admin["access_token"])

    p = await _create_test_product(client, hdrs, stock_actual=15.0)
    r_create = await client.post(
        "/api/v1/compras",
        headers=hdrs,
        json={
            "proveedor_nombre": "Insumos Agrícolas del Sur Ltda.",
            "id_proveedor": 1,
            "tipo_documento": "GUIA_DESPACHO",
            "numero_folio": "GD-7788",
            "items": [
                {"id_producto": p["id_producto"], "cantidad": 2.5, "costo_unitario": 2400.0}
            ],
        },
    )
    assert r_create.status_code == 201, r_create.text
    id_compra = r_create.json()["id_compra"]

    r_list = await client.get("/api/v1/compras?limit=20", headers=hdrs)
    assert r_list.status_code == 200, r_list.text
    compras = r_list.json()
    found = next((c for c in compras if c["id_compra"] == id_compra), None)
    assert found is not None
    assert found["items_count"] == 1
    assert found["monto_total"] == pytest.approx(6000.0)
    assert found["proveedor_nombre"] == "Insumos Agrícolas del Sur Ltda."
    assert found["tipo_documento"] == "GUIA_DESPACHO"
    assert found["numero_folio"] == "GD-7788"
    assert found["creado_en"] is not None

    # Filtro por mes actual debe incluir la compra recién creada
    mes_actual = datetime.now(timezone.utc).strftime("%Y-%m")
    r_mes = await client.get(f"/api/v1/compras?mes={mes_actual}", headers=hdrs)
    assert r_mes.status_code == 200
    assert any(c["id_compra"] == id_compra for c in r_mes.json())

    # Filtro por mes sin compras -> lista vacía
    r_vacio = await client.get("/api/v1/compras?mes=2020-01", headers=hdrs)
    assert r_vacio.status_code == 200
    assert r_vacio.json() == []


@pytest.mark.asyncio
async def test_catalogos_animales_proveedores_e_insumos_fefo_precio(client):
    tok = await login_as(client, "151112223")
    hdrs = auth_headers(tok["access_token"])

    # GET /api/v1/animales
    r_anim = await client.get("/api/v1/animales", headers=hdrs)
    assert r_anim.status_code == 200, r_anim.text
    animales = r_anim.json()
    assert len(animales) >= 4
    by_diio = {a["diio"]: a for a in animales}
    assert "CL-152034871" in by_diio
    assert by_diio["CL-152034871"]["raza"] == "Holstein Friesian"
    assert "Potrero Norte" in by_diio["CL-152034871"]["lote_sector"]
    assert by_diio["CL-123456789"]["raza"] == "Jersey × Holstein"

    # GET /api/v1/proveedores
    r_prov = await client.get("/api/v1/proveedores", headers=hdrs)
    assert r_prov.status_code == 200, r_prov.text
    provs = r_prov.json()
    assert len(provs) >= 2
    razones = {p["razon_social"] for p in provs}
    assert "Insumos Agrícolas del Sur Ltda." in razones
    assert "VetSur Osorno" in razones

    # GET /api/v1/insumos incluye precio_referencia, lote, fecha_vencimiento, dias_resguardo_leche
    r_ins = await client.get("/api/v1/insumos", headers=hdrs)
    assert r_ins.status_code == 200, r_ins.text
    by_sku = {i["codigo"]: i for i in r_ins.json()}
    assert by_sku["INS-001"]["precio_referencia"] == pytest.approx(540.0)
    assert by_sku["INS-001"]["lote"] == "URE-2608F"
    assert by_sku["INS-001"]["dias_resguardo_leche"] == 0

    assert by_sku["INS-009"]["precio_referencia"] == pytest.approx(3200.0)
    assert by_sku["INS-009"]["lote"] == "CEF-2611A"
    assert by_sku["INS-009"]["fecha_vencimiento"] is not None
    assert by_sku["INS-009"]["dias_resguardo_leche"] == 4

    assert by_sku["FAR-0013"]["dias_resguardo_leche"] == 28
