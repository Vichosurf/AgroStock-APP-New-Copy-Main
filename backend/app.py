import asyncio
from contextlib import asynccontextmanager, suppress
import json
import logging
import math
from typing import Any

from fastapi import Depends, FastAPI, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from backend.config import get_settings
from backend.database import get_db, get_session_maker
from backend.mongo_outbox import process_outbox_pending
from backend.routers import admin, auth, compras, insumos, movimientos
from backend.seed import init_db_and_seed

logger = logging.getLogger("agrostock.api")


@asynccontextmanager
async def lifespan(app: FastAPI):
    await init_db_and_seed()
    settings = get_settings()
    worker: asyncio.Task | None = None
    if settings.MONGODB_URI and settings.ENV != "test":
        worker = asyncio.create_task(_outbox_worker(settings.OUTBOX_POLL_INTERVAL_SECONDS))
    try:
        yield
    finally:
        if worker is not None:
            worker.cancel()
            with suppress(asyncio.CancelledError):
                await worker


async def _outbox_worker(interval: int) -> None:
    """Procesa periódicamente el outbox pendiente hacia MongoDB con sesión propia."""
    interval = max(1, int(interval))
    while True:
        try:
            await asyncio.sleep(interval)
            async with get_session_maker()() as session:
                await process_outbox_pending(session)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            logger.warning("Fallo en worker de outbox (%s); se reintentará.", type(exc).__name__)


def _sanitize_validation_value(val: Any) -> Any:
    """Convierte floats no finitos y objetos no serializables en JSON a str."""
    if isinstance(val, float):
        return str(val) if (math.isnan(val) or math.isinf(val)) else val
    if isinstance(val, dict):
        return {str(k): _sanitize_validation_value(v) for k, v in val.items()}
    if isinstance(val, (list, tuple)):
        return [_sanitize_validation_value(item) for item in val]
    if isinstance(val, (str, int, bool)) or val is None:
        return val
    try:
        json.dumps(val, allow_nan=False)
        return val
    except (TypeError, ValueError):
        return str(val)


def create_app() -> FastAPI:
    settings = get_settings()
    app = FastAPI(
        title="AgroStock API",
        description="Backend oficial Offline-First para el control de bodega agrícola AgroStock",
        version="2.0.0",
        lifespan=lifespan,
    )

    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.CORS_ORIGINS,
        allow_credentials="*" not in settings.CORS_ORIGINS,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.exception_handler(RequestValidationError)
    async def validation_exception_handler(
        request: Request, exc: RequestValidationError
    ):
        safe_errors = _sanitize_validation_value(exc.errors())
        return JSONResponse(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            content={"detail": safe_errors},
        )

    @app.exception_handler(Exception)
    async def unhandled_exception_handler(request: Request, exc: Exception):
        # SC-07: Mensajes controlados sin stack trace al cliente ni secretos en logs
        logger.error("Error no controlado en %s: %s", request.url.path, type(exc).__name__)
        return JSONResponse(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            content={"detail": "Error interno del servidor."},
        )

    @app.get("/", tags=["Sistema"])
    def read_root():
        return {"message": "Bienvenido a la API de AgroStock", "version": "2.0.0"}

    @app.get("/health", tags=["Sistema"])
    async def health_check(db: AsyncSession = Depends(get_db)):
        try:
            res = await db.execute(text("SELECT 1"))
            return {"status": "ok", "database": "connected", "result": res.scalar()}
        except Exception:
            return JSONResponse(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                content={"status": "error", "database": "disconnected"},
            )

    app.include_router(auth.router)
    app.include_router(insumos.router)
    app.include_router(movimientos.router)
    app.include_router(compras.router)
    app.include_router(admin.router)

    return app


app = create_app()
