import uuid
from datetime import datetime, timedelta, timezone
import jwt
import pytest
from sqlalchemy import select

from backend.config import get_settings
from backend.database import get_session_maker
from backend.models import SyncOutbox
from backend.mongo_outbox import process_outbox_pending


async def login_as(client, rut: str, pin: str = "123456") -> dict:
    resp = await client.post("/api/v1/auth/login", json={"rut": rut, "pin": pin})
    assert resp.status_code == 200, resp.text
    return resp.json()


def auth_headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


@pytest.mark.asyncio
async def test_health_check(client):
    resp = await client.get("/health")
    assert resp.status_code == 200
    data = resp.json()
    assert data["status"] == "ok"
    assert data["database"] == "connected"


@pytest.mark.asyncio
async def test_ut01_ingreso_valido_aumenta_stock(client):
    # Asistente de bodega registra un ingreso válido con documento de referencia
    tok = await login_as(client, "162223334")
    hdrs = auth_headers(tok["access_token"])

    ins_before = (await client.get("/api/v1/insumos/1", headers=hdrs)).json()
    stock_inicial = ins_before["stock_actual"]

    tx_id = str(uuid.uuid4())
    resp = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "id_transaccion_local": tx_id,
            "id_producto": 1,
            "tipo_operacion": "INGRESO",
            "cantidad": 25.0,
            "documento_referencia": "GD-2026-001",
        },
    )
    assert resp.status_code == 201, resp.text
    assert resp.json()["estado"] == "PROCESADO"

    ins_after = (await client.get("/api/v1/insumos/1", headers=hdrs)).json()
    assert ins_after["stock_actual"] == pytest.approx(stock_inicial + 25.0)


@pytest.mark.asyncio
async def test_ut02_egreso_cantidad_no_positiva_rechazado(client):
    tok = await login_as(client, "14821903K")
    hdrs = auth_headers(tok["access_token"])

    ins_before = (await client.get("/api/v1/insumos/1", headers=hdrs)).json()
    for bad_qty in [0, -5]:
        resp = await client.post(
            "/api/v1/movimientos",
            headers=hdrs,
            json={
                "id_transaccion_local": str(uuid.uuid4()),
                "id_producto": 1,
                "tipo_operacion": "EGRESO",
                "cantidad": bad_qty,
            },
        )
        assert resp.status_code == 422

    ins_after = (await client.get("/api/v1/insumos/1", headers=hdrs)).json()
    assert ins_after["stock_actual"] == pytest.approx(ins_before["stock_actual"])


@pytest.mark.asyncio
async def test_ut03_egreso_mayor_al_stock_rechazado(client):
    tok = await login_as(client, "14821903K")
    hdrs = auth_headers(tok["access_token"])

    ins_before = (await client.get("/api/v1/insumos/2", headers=hdrs)).json()
    resp = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": 2,
            "tipo_operacion": "EGRESO",
            "cantidad": ins_before["stock_actual"] + 100.0,
        },
    )
    assert resp.status_code == 400
    assert "Stock insuficiente" in resp.json()["detail"]

    ins_after = (await client.get("/api/v1/insumos/2", headers=hdrs)).json()
    assert ins_after["stock_actual"] == pytest.approx(ins_before["stock_actual"])


@pytest.mark.asyncio
async def test_ut04_producto_exige_diio_rechaza_sin_diio_y_acepta_con_diio(client):
    # Producto 9 = Cefalexina Lactancia (Sanitario Animal, exige_trazabilidad=True)
    tok_san = await login_as(client, "173334445")
    hdrs = auth_headers(tok_san["access_token"])

    ins_before = (await client.get("/api/v1/insumos/9", headers=hdrs)).json()
    assert ins_before["requires_diio"] is True

    # Sin DIIO -> 400
    resp_bad = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": 9,
            "tipo_operacion": "EGRESO",
            "cantidad": 2.0,
        },
    )
    assert resp_bad.status_code == 400

    # Con DIIO válido -> 201
    resp_ok = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": 9,
            "tipo_operacion": "EGRESO",
            "cantidad": 2.0,
            "diio": "CL-123456789",
        },
    )
    assert resp_ok.status_code == 201, resp_ok.text

    ins_after = (await client.get("/api/v1/insumos/9", headers=hdrs)).json()
    assert ins_after["stock_actual"] == pytest.approx(ins_before["stock_actual"] - 2.0)


@pytest.mark.asyncio
async def test_ut05_idempotencia_doble_envio_mismo_uuid(client):
    tok = await login_as(client, "14821903K")
    hdrs = auth_headers(tok["access_token"])

    ins_before = (await client.get("/api/v1/insumos/3", headers=hdrs)).json()
    tx_id = str(uuid.uuid4())
    payload = {
        "id_transaccion_local": tx_id,
        "id_producto": 3,
        "tipo_operacion": "EGRESO",
        "cantidad": 10.0,
    }

    r1 = await client.post("/api/v1/movimientos", headers=hdrs, json=payload)
    assert r1.status_code == 201
    assert r1.json()["estado"] == "PROCESADO"

    r2 = await client.post("/api/v1/movimientos", headers=hdrs, json=payload)
    assert r2.status_code == 201
    assert r2.json()["estado"] == "YA_PROCESADO"

    ins_after = (await client.get("/api/v1/insumos/3", headers=hdrs)).json()
    assert ins_after["stock_actual"] == pytest.approx(ins_before["stock_actual"] - 10.0)


@pytest.mark.asyncio
async def test_it01_batch_sync_flutter_contract(client):
    tok = await login_as(client, "14821903K")
    hdrs = auth_headers(tok["access_token"])

    tx_ok = str(uuid.uuid4())
    tx_fail = str(uuid.uuid4())
    resp = await client.post(
        "/api/v1/sync/batch",
        headers=hdrs,
        json={
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "transacciones": [
                {
                    "client_transaction_id": tx_ok,
                    "insumo_id": "5",
                    "tipo_movimiento": "RETIRO",
                    "cantidad": 5.0,
                },
                {
                    "client_transaction_id": tx_fail,
                    "insumo_id": "5",
                    "tipo_movimiento": "RETIRO",
                    "cantidad": 999999.0,
                },
            ],
        },
    )
    assert resp.status_code == 200
    data = resp.json()
    assert len(data["procesados"]) == 1
    assert data["procesados"][0]["client_transaction_id"] == tx_ok
    assert len(data["rechazados"]) == 1
    assert data["rechazados"][0]["client_transaction_id"] == tx_fail


@pytest.mark.asyncio
async def test_it03_rbac_cuatro_perfiles(client):
    tok_admin = await login_as(client, "151112223")
    tok_asist = await login_as(client, "162223334")
    tok_oper = await login_as(client, "14821903K")
    tok_san = await login_as(client, "173334445")

    # Operario NO puede registrar ingreso -> 403
    r_op_ing = await client.post(
        "/api/v1/movimientos",
        headers=auth_headers(tok_oper["access_token"]),
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": 1,
            "tipo_operacion": "INGRESO",
            "cantidad": 5.0,
            "documento_referencia": "GD-999",
        },
    )
    assert r_op_ing.status_code == 403

    # Operario NO puede retirar insumo con DIIO -> 403
    r_op_diio = await client.post(
        "/api/v1/movimientos",
        headers=auth_headers(tok_oper["access_token"]),
        json={
            "id_transaccion_local": str(uuid.uuid4()),
            "id_producto": 9,
            "tipo_operacion": "EGRESO",
            "cantidad": 1.0,
            "diio": "CL-123456789",
        },
    )
    assert r_op_diio.status_code == 403

    # Asistente NO puede consultar bitácora global -> 403
    r_as_aud = await client.get(
        "/api/v1/admin/auditoria",
        headers=auth_headers(tok_asist["access_token"]),
    )
    assert r_as_aud.status_code == 403

    # Operario Sanitario NO puede crear usuarios -> 403
    r_san_usr = await client.get(
        "/api/v1/admin/usuarios",
        headers=auth_headers(tok_san["access_token"]),
    )
    assert r_san_usr.status_code == 403

    # Admin SÍ puede consultar auditoría y reporte de stock -> 200
    r_adm_aud = await client.get(
        "/api/v1/admin/auditoria",
        headers=auth_headers(tok_admin["access_token"]),
    )
    assert r_adm_aud.status_code == 200
    r_adm_rep = await client.get(
        "/api/v1/admin/reportes/stock",
        headers=auth_headers(tok_admin["access_token"]),
    )
    assert r_adm_rep.status_code == 200


@pytest.mark.asyncio
async def test_sec01_tokens_ausentes_expirados_manipulados_y_rotacion(client):
    # Sin token -> 401
    r_no_tok = await client.get("/api/v1/insumos")
    assert r_no_tok.status_code == 401

    # Token manipulado -> 401
    r_bad_tok = await client.get("/api/v1/insumos", headers=auth_headers("invalid.jwt.token"))
    assert r_bad_tok.status_code == 401

    # Token expirado -> 401
    settings = get_settings()
    expired = jwt.encode(
        {
            "sub": "fake-id",
            "rol": "ADMINISTRADOR",
            "type": "access",
            "exp": int((datetime.now(timezone.utc) - timedelta(minutes=5)).timestamp()),
        },
        settings.JWT_SECRET_KEY,
        algorithm=settings.JWT_ALGORITHM,
    )
    r_exp = await client.get("/api/v1/insumos", headers=auth_headers(expired))
    assert r_exp.status_code == 401

    # Refresh token rotación y revocación
    tok = await login_as(client, "14821903K")
    r_ref1 = await client.post(
        "/api/v1/auth/refresh", json={"refresh_token": tok["refresh_token"]}
    )
    assert r_ref1.status_code == 200
    new_refresh = r_ref1.json()["refresh_token"]
    assert new_refresh != tok["refresh_token"]

    # Reusar el refresh token antiguo debe fallar (401)
    r_reuse = await client.post(
        "/api/v1/auth/refresh", json={"refresh_token": tok["refresh_token"]}
    )
    assert r_reuse.status_code == 401


class FakeMongoCollection:
    """Colección en memoria para verificar DOC-01..DOC-06 y DB-01/DB-02."""

    def __init__(self, fail_mode: bool = False) -> None:
        self.docs: dict[str, dict] = {}
        self.fail_mode = fail_mode

    def create_index(self, keys, unique: bool = False):
        return "idx_id_transaccion_local"

    def update_one(self, filter_doc: dict, update_doc: dict, upsert: bool = False):
        if self.fail_mode:
            raise RuntimeError("Simulated MongoDB outage")
        key = filter_doc["id_transaccion_local"]
        if key not in self.docs and upsert and "$setOnInsert" in update_doc:
            self.docs[key] = update_doc["$setOnInsert"]

    def find_one(self, filter_doc: dict):
        return self.docs.get(filter_doc["id_transaccion_local"])


@pytest.mark.asyncio
async def test_db01_db02_mongo_outbox_idempotente_y_recuperacion(client):
    tok = await login_as(client, "14821903K")
    hdrs = auth_headers(tok["access_token"])

    tx_id = str(uuid.uuid4())
    resp = await client.post(
        "/api/v1/movimientos",
        headers=hdrs,
        json={
            "id_transaccion_local": tx_id,
            "id_producto": 1,
            "tipo_operacion": "EGRESO",
            "cantidad": 1.0,
        },
    )
    assert resp.status_code == 201

    session_maker = get_session_maker()
    async with session_maker() as db:
        # DB-02: Simular caída de MongoDB -> outbox sigue PENDIENTE
        failing_col = FakeMongoCollection(fail_mode=True)
        res_fail = await process_outbox_pending(db, collection=failing_col)
        assert res_fail["fallidos"] >= 1

        row = (
            await db.execute(
                select(SyncOutbox).where(SyncOutbox.id_transaccion_local == tx_id)
            )
        ).scalar_one()
        assert row.estado == "PENDIENTE"

        # Recuperación de MongoDB -> outbox pasa a ENVIADO y documento queda en Mongo sin secretos
        ok_col = FakeMongoCollection(fail_mode=False)
        res_ok = await process_outbox_pending(db, collection=ok_col)
        assert res_ok["procesados"] >= 1

        doc = ok_col.find_one({"id_transaccion_local": tx_id})
        assert doc is not None
        assert doc["schema_version"] == 1
        assert "pin" not in str(doc).lower()
        assert "token" not in str(doc).lower()

        # DOC-02: Re-insertar el mismo evento no duplica
        ok_col.update_one(
            {"id_transaccion_local": tx_id}, {"$setOnInsert": doc}, upsert=True
        )
        assert len([k for k in ok_col.docs if k == tx_id]) == 1


@pytest.mark.asyncio
async def test_supabase_mirror_sync_all(client, monkeypatch):
    from backend import supabase_mirror

    upserted_tables: dict[str, list[dict]] = {}

    async def fake_upsert(table: str, records, on_conflict: str) -> bool:
        items = records if isinstance(records, list) else [records]
        upserted_tables.setdefault(table, []).extend(items)
        return True

    monkeypatch.setattr(supabase_mirror, "is_supabase_enabled", lambda: True)
    monkeypatch.setattr(supabase_mirror, "supabase_upsert", fake_upsert)

    tok_admin = await login_as(client, "151112223")
    resp = await client.post(
        "/api/v1/admin/sync-supabase",
        headers=auth_headers(tok_admin["access_token"]),
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["status"] == "ok"
    assert data["tablas_sincronizadas"]["rol"] >= 4
    assert data["tablas_sincronizadas"]["producto"] >= 9
    assert data["tablas_sincronizadas"]["registro_auditoria"] >= 1
    assert "registro_auditoria" in upserted_tables
