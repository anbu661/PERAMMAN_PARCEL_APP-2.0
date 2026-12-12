import os
import sys
from urllib.parse import parse_qsl, quote_plus, urlencode, urlparse, urlunparse

_BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
if _BACKEND_DIR not in sys.path:
    sys.path.insert(0, _BACKEND_DIR)

from dotenv import load_dotenv
from sqlalchemy import create_engine
from sqlalchemy.orm import DeclarativeBase, sessionmaker
from sqlalchemy.pool import NullPool

load_dotenv(os.path.join(_BACKEND_DIR, ".env"))
load_dotenv()


def _build_database_url() -> str:
    raw_url = os.getenv("DATABASE_URL", "").strip()
    if not raw_url:
        host = os.getenv("SUPABASE_DB_HOST", "").strip()
        user = os.getenv("SUPABASE_DB_USER", "").strip()
        password = os.getenv("SUPABASE_DB_PASSWORD", "").strip()
        name = os.getenv("SUPABASE_DB_NAME", "postgres").strip() or "postgres"
        port = os.getenv("SUPABASE_DB_PORT", "5432").strip() or "5432"
        if host and user and password:
            raw_url = (
                f"postgresql://{quote_plus(user)}:{quote_plus(password)}"
                f"@{host}:{port}/{name}?sslmode=require"
            )

    if not raw_url:
        raise RuntimeError(
            "DATABASE_URL (or SUPABASE_DB_HOST/USER/PASSWORD) is not configured. "
            "Copy backend/.env.example to backend/.env and set your Supabase PostgreSQL details."
        )

    # Normalize legacy postgres:// URLs and pin the psycopg2 driver across SQLAlchemy 2.x releases.
    if raw_url.startswith("postgres://"):
        normalized = "postgresql+psycopg2://" + raw_url[len("postgres://") :]
    elif raw_url.startswith("postgresql://"):
        normalized = "postgresql+psycopg2://" + raw_url[len("postgresql://") :]
    else:
        normalized = raw_url

    parsed = urlparse(normalized)
    hostname = (parsed.hostname or "").lower()
    if "supabase.co" in hostname or "supabase.com" in hostname:
        query = dict(parse_qsl(parsed.query, keep_blank_values=True))
        query.setdefault("sslmode", "require")
        normalized = urlunparse(parsed._replace(query=urlencode(query)))
    return normalized


DATABASE_URL = _build_database_url()
_parsed_db = urlparse(DATABASE_URL)
_is_transaction_pooler = _parsed_db.port == 6543

_engine_kwargs: dict = {"future": True}
if _parsed_db.scheme.startswith("postgres"):
    _engine_kwargs["connect_args"] = {"connect_timeout": 10}
    if _is_transaction_pooler:
        # Supabase Transaction Pooler (PgBouncer port 6543) shares backend connections per transaction.
        _engine_kwargs["poolclass"] = NullPool
    else:
        _engine_kwargs["pool_pre_ping"] = True
        _engine_kwargs["pool_recycle"] = 300
        _engine_kwargs["pool_size"] = 5
        _engine_kwargs["max_overflow"] = 5

engine = create_engine(DATABASE_URL, **_engine_kwargs)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine, future=True)


class Base(DeclarativeBase):
    pass


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
