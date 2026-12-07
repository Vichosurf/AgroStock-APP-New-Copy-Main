import logging
import os
from functools import lru_cache
from dotenv import load_dotenv

load_dotenv()

logger = logging.getLogger("agrostock.config")


def _env_bool(name: str) -> bool | None:
    raw = os.getenv(name)
    if raw is None or raw.strip() == "":
        return None
    return raw.strip().lower() in ("1", "true", "yes", "on")


class Settings:
    def __init__(self) -> None:
        self.ENV: str = os.getenv("ENV", "development").strip().lower()
        is_prod = self.ENV.lower() not in ("development", "test")

        self.DATABASE_URL: str = os.getenv(
            "DATABASE_URL", "sqlite+aiosqlite:///./agrostock_dev.db"
        )
        # Normalizar URLs postgres:// -> postgresql+asyncpg:// si vienen de Railway/Heroku
        if self.DATABASE_URL.startswith("postgres://"):
            self.DATABASE_URL = self.DATABASE_URL.replace(
                "postgres://", "postgresql+asyncpg://", 1
            )
        elif self.DATABASE_URL.startswith("postgresql://") and "+asyncpg" not in self.DATABASE_URL:
            self.DATABASE_URL = self.DATABASE_URL.replace(
                "postgresql://", "postgresql+asyncpg://", 1
            )

        raw_secret = os.getenv("JWT_SECRET_KEY")
        weak = (not raw_secret) or raw_secret.startswith("dev-") or len(raw_secret) < 32
        if is_prod and weak:
            raise RuntimeError(
                "JWT_SECRET_KEY inseguro: en producción debe definirse, no empezar con "
                "'dev-' y tener al menos 32 caracteres."
            )
        if weak:
            logger.warning(
                "JWT_SECRET_KEY débil o ausente; se usa un valor de desarrollo. "
                "No usar en producción."
            )
        self.JWT_SECRET_KEY: str = raw_secret or (
            "dev-insecure-secret-change-in-production-agrostock-2026"
        )
        self.JWT_ALGORITHM: str = "HS256"
        self.ACCESS_TOKEN_EXPIRE_MINUTES: int = int(
            os.getenv("ACCESS_TOKEN_EXPIRE_MINUTES", "15")
        )
        self.REFRESH_TOKEN_EXPIRE_DAYS: int = int(
            os.getenv("REFRESH_TOKEN_EXPIRE_DAYS", "7")
        )

        # Usuarios demo / reset administrativo: solo dev/test salvo override explícito
        seed_env = _env_bool("SEED_DEMO_USERS")
        self.SEED_DEMO_USERS: bool = seed_env if seed_env is not None else (not is_prod)
        reset_env = _env_bool("ALLOW_ADMIN_RESET")
        self.ALLOW_ADMIN_RESET: bool = reset_env if reset_env is not None else (not is_prod)

        # Rate limiting: activo por defecto, desactivado en ENV=test salvo override explícito
        rl_env = _env_bool("RATE_LIMIT_ENABLED")
        self.RATE_LIMIT_ENABLED: bool = (
            rl_env if rl_env is not None else (self.ENV != "test")
        )

        # Worker de outbox (segundos entre ciclos)
        self.OUTBOX_POLL_INTERVAL_SECONDS: int = int(
            os.getenv("OUTBOX_POLL_INTERVAL_SECONDS", "60")
        )

        # MongoDB Atlas (opcional: si no se define, outbox queda en PENDIENTE)
        self.MONGODB_URI: str | None = os.getenv("MONGODB_URI")
        self.MONGODB_DB: str = os.getenv("MONGODB_DB", "agrostock_auditoria")

        # Supabase Mirror (opcional: replica automáticamente los datos hacia Supabase REST API)
        self.SUPABASE_URL: str | None = os.getenv("SUPABASE_URL")
        self.SUPABASE_KEY: str | None = (
            os.getenv("SUPABASE_SECRET_KEY")
            or os.getenv("SUPABASE_SERVICE_ROLE_KEY")
            or os.getenv("SUPABASE_PUBLISHABLE_KEY")
            or os.getenv("SUPABASE_KEY")
        )

        # CORS: restringido en producción, abierto en dev local
        raw_origins = os.getenv("CORS_ORIGINS", "*")
        self.CORS_ORIGINS: list[str] = [
            o.strip() for o in raw_origins.split(",") if o.strip()
        ]


@lru_cache
def get_settings() -> Settings:
    return Settings()
