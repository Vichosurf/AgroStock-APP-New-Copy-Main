import os
import pytest
import pytest_asyncio
from httpx import ASGITransport, AsyncClient

# Configurar entorno aislado de pruebas antes de importar la app
os.environ["ENV"] = "test"
os.environ["DATABASE_URL"] = "sqlite+aiosqlite:///./test_agrostock.db"
os.environ["JWT_SECRET_KEY"] = "test-secret-key-agrostock-2026-only-for-pytest"
os.environ["MONGODB_URI"] = ""

from backend.config import get_settings

get_settings.cache_clear()

import backend.database as db_mod
from backend.app import create_app
from backend.seed import init_db_and_seed


@pytest_asyncio.fixture(scope="session", autouse=True)
async def setup_test_db():
    # Eliminar base de pruebas previa si existiera
    if os.path.exists("./test_agrostock.db"):
        os.remove("./test_agrostock.db")
    db_mod._engine = None
    db_mod._session_maker = None
    await init_db_and_seed()
    yield
    if db_mod._engine is not None:
        await db_mod._engine.dispose()
    if os.path.exists("./test_agrostock.db"):
        os.remove("./test_agrostock.db")


@pytest_asyncio.fixture
async def client():
    app = create_app()
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        yield ac
