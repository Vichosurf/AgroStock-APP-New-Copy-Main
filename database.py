"""Re-export de la capa de base de datos oficial (backend.database).

Mantiene compatibilidad con imports históricos (`from database import ...`)
sin crear engines propios, sin echo y sin requerir un archivo .env.
"""

from backend.database import Base, get_db, get_engine, get_session_maker

__all__ = ["Base", "get_engine", "get_session_maker", "get_db"]
