import uuid
from datetime import datetime, timezone
import pytest

from tests.test_agrostock import auth_headers, login_as


@pytest.mark.asyncio
async def test_p0_01_batch_sync_no_lanza_500_tras_rollback_en_primer_item(client):
    """
    Regresión P0-01 (Error HTTP 500 MissingGreenlet):
    Si la primera transacción del lote falla (404/400) y dispara db.rollback(),
    las transacciones siguientes en el mismo lote deben procesarse normalmente
    sin expirar user.rol ni provocar HTTP 500.
    """
    tok = await login_as(client, "151112223")
    hdrs = auth_headers(tok["access_token"])

    tx_not_found = str(uuid.uuid4())
    tx_valid = str(uuid.uuid4())

    resp = await client.post(
        "/api/v1/sync/batch",
        headers=hdrs,
        json={
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "transacciones": [
                {
                    "client_transaction_id": tx_not_found,
                    "insumo_id": "9999",
                    "tipo_movimiento": "EGRESO",
                    "cantidad": 10.0,
                },
                {
                    "client_transaction_id": tx_valid,
                    "insumo_id": "1",
                    "tipo_movimiento": "EGRESO",
                    "cantidad": 2.0,
                },
            ],
        },
    )
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert len(data["rechazados"]) == 1
    assert data["rechazados"][0]["client_transaction_id"] == tx_not_found
    assert data["rechazados"][0]["status_code"] == 404
    assert len(data["procesados"]) == 1
    assert data["procesados"][0]["client_transaction_id"] == tx_valid


@pytest.mark.asyncio
async def test_p0_02_crear_producto_sku_auto_y_sincronizar_con_fallback_sku(client):
    """
    Regresión P0-02 (caso Fardos + SKU 'AUTO'):
    - Crear producto con SKU 'AUTO' genera un SKU válido INS-XXX (no literal 'AUTO').
    - Un movimiento enviado con insumo_id local desfasado pero insumo_codigo válido
      se resuelve correctamente por SKU en el servidor.
    """
    tok = await login_as(client, "151112223")
    hdrs = auth_headers(tok["access_token"])

    created = await client.post(
        "/api/v1/insumos",
        headers=hdrs,
        json={
            "id_bodega": 1,
            "id_categoria": 1,
            "codigo_sku": "AUTO",
            "descripcion": "Fardos Alfalfa 25 kg",
            "stock_actual": 400.0,
            "stock_minimo": 30.0,
            "unidad_medida": "unidades",
        },
    )
    assert created.status_code == 201, created.text
    prod = created.json()
    assert prod["codigo"] != "AUTO"
    assert prod["codigo"].startswith("INS-")

    # Enviar lote con insumo_id desfasado ("999") pero con insumo_codigo canónico -> resuelve por SKU
    tx_out = str(uuid.uuid4())
    tx_in = str(uuid.uuid4())
    batch = await client.post(
        "/api/v1/sync/batch",
        headers=hdrs,
        json={
            "transacciones": [
                {
                    "client_transaction_id": tx_out,
                    "insumo_id": "999",
                    "insumo_codigo": prod["codigo"],
                    "tipo_movimiento": "EGRESO",
                    "cantidad": 10.0,
                },
                {
                    "client_transaction_id": tx_in,
                    "insumo_id": str(prod["id_producto"]),
                    "insumo_codigo": prod["codigo"],
                    "tipo_movimiento": "INGRESO",
                    "cantidad": 10.0,
                    "documento_referencia": "GD-2026-9901",
                },
            ]
        },
    )
    assert batch.status_code == 200, batch.text
    data = batch.json()
    assert len(data["procesados"]) == 2
    assert len(data["rechazados"]) == 0


@pytest.mark.asyncio
async def test_p0_03_diio_con_espacios_y_animal_152034871_validados(client):
    """
    Regresión P0-03:
    Valida que el backend normalice DIIO con espacios ('152 034 871' -> 'CL-152034871')
    tanto en GET /api/v1/animales/{diio} como en POST /api/v1/movimientos.
    """
    tok = await login_as(client, "173334445")
    hdrs = auth_headers(tok["access_token"])

    check = await client.get("/api/v1/animales/152%20034%20871", headers=hdrs)
    assert check.status_code == 200, check.text
    assert check.json()["diio"] == "CL-152034871"

    resp = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "client_transaction_id": str(uuid.uuid4()),
            "insumo_id": "9",
            "tipo_movimiento": "EGRESO",
            "cantidad": 1.0,
            "diio": "152 034 871",
        },
    )
    assert resp.status_code == 201, resp.text


@pytest.mark.asyncio
async def test_catalogos_bodegas_y_categorias_disponibles(client):
    tok = await login_as(client, "151112223")
    hdrs = auth_headers(tok["access_token"])

    bods = await client.get("/api/v1/bodegas", headers=hdrs)
    assert bods.status_code == 200
    assert len(bods.json()) >= 7

    cats = await client.get("/api/v1/categorias", headers=hdrs)
    assert cats.status_code == 200
    assert len(cats.json()) >= 7
