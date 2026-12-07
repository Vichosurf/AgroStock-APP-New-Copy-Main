from datetime import datetime, timezone
import logging
from typing import Any, Protocol
from uuid import uuid4

from pymongo import ASCENDING, MongoClient
from pymongo.errors import PyMongoError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from backend.config import get_settings
from backend.models import SyncOutbox

logger = logging.getLogger("agrostock.outbox")


class SyncEventsCollection(Protocol):
    def create_index(self, keys: list[tuple[str, int]], unique: bool = False) -> Any: ...
    def update_one(self, filter_doc: dict, update_doc: dict, upsert: bool = False) -> Any: ...
    def find_one(self, filter_doc: dict) -> dict | None: ...


def build_event_document(
    *,
    id_transaccion_local: str,
    event_type: str,
    id_producto: int,
    tipo_operacion: str,
    cantidad: float,
    diio: str | None = None,
    status: str = "PROCESSED",
    attempts: int = 1,
    last_error_code: str | None = None,
) -> dict[str, Any]:
    """Construye el documento JSON según Anexo D (sin secretos, PIN ni tokens)."""
    return {
        "event_id": str(uuid4()),
        "schema_version": 1,
        "id_transaccion_local": id_transaccion_local,
        "received_at": datetime.now(timezone.utc).isoformat(),
        "event_type": event_type,
        "payload": {
            "id_producto": id_producto,
            "tipo_operacion": tipo_operacion,
            "cantidad": cantidad,
            "diio": diio,
        },
        "processing": {
            "status": status,
            "attempts": attempts,
            "last_error_code": last_error_code,
        },
    }


_mongo_client: MongoClient | None = None
_mongo_client_uri: str | None = None


def get_mongo_collection() -> SyncEventsCollection | None:
    global _mongo_client, _mongo_client_uri
    settings = get_settings()
    if not settings.MONGODB_URI:
        if _mongo_client is not None:
            try:
                _mongo_client.close()
            except Exception:
                pass
            _mongo_client = None
            _mongo_client_uri = None
        return None
    try:
        if _mongo_client is None or _mongo_client_uri != settings.MONGODB_URI:
            if _mongo_client is not None:
                try:
                    _mongo_client.close()
                except Exception:
                    pass
            _mongo_client = MongoClient(
                settings.MONGODB_URI,
                serverSelectionTimeoutMS=2500,
                connectTimeoutMS=2500,
            )
            _mongo_client_uri = settings.MONGODB_URI
        db = _mongo_client[settings.MONGODB_DB]
        col = db["sync_events"]
        col.create_index([("id_transaccion_local", ASCENDING)], unique=True)
        return col
    except PyMongoError as exc:
        # Nunca registrar MONGODB_URI ni credenciales en logs (DOC-03 / DOC-06)
        logger.warning("MongoDB no disponible (%s); eventos permanecerán en sync_outbox.", type(exc).__name__)
        return None
    except Exception as exc:
        logger.warning("Error inicializando cliente MongoDB (%s); eventos permanecerán en sync_outbox.", type(exc).__name__)
        return None


def upsert_sync_event(collection: SyncEventsCollection, event_doc: dict[str, Any]) -> None:
    """Inserta de forma idempotente un documento de evento en MongoDB."""
    collection.update_one(
        {"id_transaccion_local": event_doc["id_transaccion_local"]},
        {"$setOnInsert": event_doc},
        upsert=True,
    )


async def process_outbox_pending(
    db: AsyncSession,
    collection: SyncEventsCollection | None = None,
    limit: int = 50,
) -> dict[str, int]:
    """Procesa eventos PENDIENTE de sync_outbox hacia MongoDB sin comprometer el stock."""
    col = collection if collection is not None else get_mongo_collection()
    if col is None:
        return {"procesados": 0, "fallidos": 0, "disponible": 0}

    stmt = (
        select(SyncOutbox)
        .where(SyncOutbox.estado.in_(["PENDIENTE", "ERROR"]))
        .order_by(SyncOutbox.creado_en.asc())
        .limit(limit)
    )
    res = await db.execute(stmt)
    items = res.scalars().all()

    procesados = 0
    fallidos = 0
    for item in items:
        item.intentos += 1
        try:
            upsert_sync_event(col, item.documento_json)
            item.estado = "ENVIADO"
            item.last_error_code = None
            item.procesado_en = datetime.now(timezone.utc)
            procesados += 1
        except Exception as exc:
            item.estado = "PENDIENTE"
            item.last_error_code = type(exc).__name__
            fallidos += 1
            logger.warning("Fallo al enviar evento outbox; se reintentará luego (%s).", type(exc).__name__)

    await db.commit()
    return {"procesados": procesados, "fallidos": fallidos, "disponible": 1}
