"""Migraciones de esquema ligeras e idempotentes (PostgreSQL y SQLite)."""

import logging

from sqlalchemy import inspect, text
from sqlalchemy.ext.asyncio import AsyncEngine

logger = logging.getLogger("agrostock.migrations")

# (version, tabla, columna, DDL SQLite, DDL PostgreSQL)
_COLUMN_MIGRATIONS = [
    (
        "2026_01_usuario_estado_aprobacion",
        "usuario",
        "estado_aprobacion",
        "ALTER TABLE usuario ADD COLUMN estado_aprobacion VARCHAR(20) NOT NULL DEFAULT 'APROBADO'",
        "ALTER TABLE usuario ADD COLUMN IF NOT EXISTS estado_aprobacion VARCHAR(20) NOT NULL DEFAULT 'APROBADO'",
    ),
    (
        "2026_02_movimiento_id_bodega_destino",
        "movimiento",
        "id_bodega_destino",
        "ALTER TABLE movimiento ADD COLUMN id_bodega_destino INTEGER REFERENCES bodega(id_bodega)",
        "ALTER TABLE movimiento ADD COLUMN IF NOT EXISTS id_bodega_destino BIGINT REFERENCES bodega(id_bodega)",
    ),
    # v003: Campos FEFO, precio referencia y resguardo lechero en producto
    (
        "2026_03_v003_producto_precio_referencia",
        "producto",
        "precio_referencia",
        "ALTER TABLE producto ADD COLUMN precio_referencia NUMERIC(14,2) NOT NULL DEFAULT 0",
        "ALTER TABLE producto ADD COLUMN IF NOT EXISTS precio_referencia NUMERIC(14,2) NOT NULL DEFAULT 0",
    ),
    (
        "2026_03_v003_producto_lote",
        "producto",
        "lote",
        "ALTER TABLE producto ADD COLUMN lote VARCHAR(60)",
        "ALTER TABLE producto ADD COLUMN IF NOT EXISTS lote VARCHAR(60)",
    ),
    (
        "2026_03_v003_producto_fecha_vencimiento",
        "producto",
        "fecha_vencimiento",
        "ALTER TABLE producto ADD COLUMN fecha_vencimiento VARCHAR(20)",
        "ALTER TABLE producto ADD COLUMN IF NOT EXISTS fecha_vencimiento VARCHAR(20)",
    ),
    (
        "2026_03_v003_producto_dias_resguardo_leche",
        "producto",
        "dias_resguardo_leche",
        "ALTER TABLE producto ADD COLUMN dias_resguardo_leche INTEGER NOT NULL DEFAULT 0",
        "ALTER TABLE producto ADD COLUMN IF NOT EXISTS dias_resguardo_leche INTEGER NOT NULL DEFAULT 0",
    ),
    # v004: Campos de trazabilidad animal (raza y lote_sector)
    (
        "2026_04_v004_animal_raza",
        "animal",
        "raza",
        "ALTER TABLE animal ADD COLUMN raza VARCHAR(80)",
        "ALTER TABLE animal ADD COLUMN IF NOT EXISTS raza VARCHAR(80)",
    ),
    (
        "2026_04_v004_animal_lote_sector",
        "animal",
        "lote_sector",
        "ALTER TABLE animal ADD COLUMN lote_sector VARCHAR(120)",
        "ALTER TABLE animal ADD COLUMN IF NOT EXISTS lote_sector VARCHAR(120)",
    ),
]


def _apply_sync(conn) -> list[str]:
    dialect = conn.dialect.name
    conn.execute(
        text(
            "CREATE TABLE IF NOT EXISTS schema_migrations ("
            "version VARCHAR(60) PRIMARY KEY, "
            "applied_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP)"
        )
    )
    applied = {r[0] for r in conn.execute(text("SELECT version FROM schema_migrations"))}
    inspector = inspect(conn)
    done: list[str] = []
    for version, table, column, ddl_sqlite, ddl_pg in _COLUMN_MIGRATIONS:
        cols = {c["name"] for c in inspector.get_columns(table)}
        if column not in cols:
            conn.execute(text(ddl_sqlite if dialect == "sqlite" else ddl_pg))
            done.append(version)
            logger.info("Migración aplicada: %s", version)
        if version not in applied:
            conn.execute(
                text("INSERT INTO schema_migrations (version) VALUES (:v)"), {"v": version}
            )
    return done


async def run_schema_migrations(engine: AsyncEngine) -> list[str]:
    """Crea schema_migrations y agrega columnas faltantes. Idempotente."""
    async with engine.begin() as conn:
        return await conn.run_sync(_apply_sync)
