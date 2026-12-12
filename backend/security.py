import base64
import hashlib
import hmac
import json
import os
import secrets
import time
import urllib.error
import urllib.request
from typing import Callable

from fastapi import Depends, Header, HTTPException
from sqlalchemy import func
from sqlalchemy.orm import Session

try:
    import jwt
    from jwt import PyJWKClient
except ImportError:  # pragma: no cover - installed via requirements.txt
    jwt = None
    PyJWKClient = None

from database import get_db
from models import User

_RUNTIME_FALLBACK_SECRET = secrets.token_hex(32)
TOKEN_TTL_SECONDS = 7 * 24 * 60 * 60
PBKDF2_ITERATIONS = 210_000
_JWKS_CLIENT: PyJWKClient | None = None
_JWKS_URL_CACHE: str | None = None


def _get_session_secret() -> bytes:
    configured = os.getenv("SESSION_SECRET", "").strip()
    if configured and "REPLACE_WITH" not in configured:
        return configured.encode("utf-8")
    return _RUNTIME_FALLBACK_SECRET.encode("utf-8")


def hash_password(password: str) -> str:
    salt = secrets.token_hex(16)
    if hasattr(hashlib, "scrypt"):
        derived = hashlib.scrypt(
            password.encode("utf-8"),
            salt=salt.encode("utf-8"),
            n=16384,
            r=8,
            p=1,
            dklen=64,
        )
        return f"scrypt:{salt}:{derived.hex()}"
    # Portable fallback for macOS LibreSSL / minimal OpenSSL builds without hashlib.scrypt
    derived = hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt.encode("utf-8"), PBKDF2_ITERATIONS, dklen=64
    )
    return f"pbkdf2:{salt}:{derived.hex()}"


def verify_password(password: str, stored_hash: str) -> bool:
    if not password or not stored_hash:
        return False
    parts = stored_hash.split(":")
    try:
        if len(parts) == 3:
            algo, salt, expected_hex = parts
            if not salt or not expected_hex:
                return False
            if algo == "scrypt" and hasattr(hashlib, "scrypt"):
                derived = hashlib.scrypt(
                    password.encode("utf-8"),
                    salt=salt.encode("utf-8"),
                    n=16384,
                    r=8,
                    p=1,
                    dklen=64,
                )
                return hmac.compare_digest(derived.hex(), expected_hex)
            if algo == "pbkdf2":
                derived = hashlib.pbkdf2_hmac(
                    "sha256",
                    password.encode("utf-8"),
                    salt.encode("utf-8"),
                    PBKDF2_ITERATIONS,
                    dklen=64,
                )
                return hmac.compare_digest(derived.hex(), expected_hex)
            return False

        # Backward compatibility with legacy salt:hex scrypt hashes from Node backend
        if len(parts) == 2 and hasattr(hashlib, "scrypt"):
            salt, expected_hex = parts
            if not salt or not expected_hex:
                return False
            derived = hashlib.scrypt(
                password.encode("utf-8"),
                salt=salt.encode("utf-8"),
                n=16384,
                r=8,
                p=1,
                dklen=64,
            )
            return hmac.compare_digest(derived.hex(), expected_hex)
    except (ValueError, TypeError):
        return False
    return False


def hash_otp(otp: str) -> str:
    return hmac.new(_get_session_secret(), otp.encode("utf-8"), hashlib.sha256).hexdigest()


def sign_session_token(user: User) -> str:
    payload = {
        "userId": user.id,
        "uid": user.uid,
        "role": user.role,
        "loginId": user.login_id,
        "exp": int(time.time()) + TOKEN_TTL_SECONDS,
    }
    encoded = base64.urlsafe_b64encode(
        json.dumps(payload, separators=(",", ":")).encode("utf-8")
    ).decode("ascii")
    sig = hmac.new(_get_session_secret(), encoded.encode("ascii"), hashlib.sha256).hexdigest()
    return f"{encoded}.{sig}"


def verify_session_token(token: str) -> dict | None:
    if "." not in token:
        return None
    encoded, provided_sig = token.split(".", 1)
    expected_sig = hmac.new(_get_session_secret(), encoded.encode("ascii"), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(provided_sig, expected_sig):
        return None
    try:
        padded = encoded + "=" * (-len(encoded) % 4)
        payload = json.loads(base64.urlsafe_b64decode(padded.encode("ascii")).decode("utf-8"))
        if int(payload.get("exp", 0)) < int(time.time()):
            return None
        return payload
    except Exception:
        return None


def _get_jwks_client() -> PyJWKClient | None:
    global _JWKS_CLIENT, _JWKS_URL_CACHE
    explicit_jwks = os.getenv("SUPABASE_JWKS_URL", "").strip()
    supabase_url = os.getenv("SUPABASE_URL", "").strip().rstrip("/")
    jwks_url = explicit_jwks or (
        f"{supabase_url}/auth/v1/.well-known/jwks.json" if supabase_url else ""
    )
    if not jwks_url or PyJWKClient is None:
        return None
    if _JWKS_CLIENT is None or _JWKS_URL_CACHE != jwks_url:
        _JWKS_CLIENT = PyJWKClient(jwks_url, cache_keys=True)
        _JWKS_URL_CACHE = jwks_url
    return _JWKS_CLIENT


def verify_supabase_jwt(token: str) -> dict | None:
    """Verify a Supabase GoTrue JWT via asymmetric JWKS (ES256/RS256) or HS256 fallback."""
    if jwt is None or token.count(".") != 2:
        return None

    supabase_url = os.getenv("SUPABASE_URL", "").strip().rstrip("/")
    jwt_secret = os.getenv("SUPABASE_JWT_SECRET", "").strip()
    audience = os.getenv("SUPABASE_JWT_AUD", "authenticated").strip() or "authenticated"
    issuer = f"{supabase_url}/auth/v1" if supabase_url else None

    try:
        header = jwt.get_unverified_header(token)
        alg = str(header.get("alg") or "").upper()
        decode_kwargs: dict = {"audience": audience}
        if issuer:
            decode_kwargs["issuer"] = issuer

        if alg == "HS256" and jwt_secret:
            return jwt.decode(
                token,
                jwt_secret,
                algorithms=["HS256"],
                leeway=10,
                **decode_kwargs,
            )

        jwks_client = _get_jwks_client()
        if jwks_client is not None:
            signing_key = jwks_client.get_signing_key_from_jwt(token)
            return jwt.decode(
                token,
                signing_key.key,
                algorithms=["ES256", "RS256", "EdDSA"],
                leeway=10,
                **decode_kwargs,
            )
    except Exception:
        return None
    return None


def resolve_user_from_token(token: str, db: Session) -> User | None:
    # 1) Standard 3-segment JWT -> verify with Supabase Auth (GoTrue JWKS / HS256)
    if token.count(".") == 2:
        claims = verify_supabase_jwt(token)
        if not claims:
            return None
        sub = str(claims.get("sub") or "").strip()
        email = str(claims.get("email") or "").strip().lower()
        if not sub:
            return None

        # Never trust user_metadata for authorization; resolve active role & user row from Postgres.
        user = db.query(User).filter(User.supabase_auth_id == sub).first()
        if not user and email:
            user = db.query(User).filter(func.lower(User.email) == email).first()
            if user and not user.supabase_auth_id:
                try:
                    user.supabase_auth_id = sub
                    db.commit()
                except Exception:
                    db.rollback()
        if not user or user.status != "Active":
            return None
        return user

    # 2) Legacy 2-segment HMAC session token fallback
    payload = verify_session_token(token)
    if not payload or not isinstance(payload.get("userId"), int):
        return None
    user = db.query(User).filter(User.id == payload["userId"]).first()
    if not user or user.status != "Active":
        return None
    return user


def get_current_user(
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> User:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Unauthorized: Missing authentication token.")
    token = authorization[7:].strip()
    user = resolve_user_from_token(token, db)
    if not user:
        raise HTTPException(status_code=401, detail="Unauthorized: Invalid or expired session token.")
    return user


def require_roles(*allowed_roles: str) -> Callable:
    def _dep(user: User = Depends(get_current_user)) -> User:
        if user.role not in allowed_roles:
            raise HTTPException(status_code=403, detail="Forbidden: Insufficient role permissions.")
        return user

    return _dep


def _supabase_admin_request(method: str, path: str, body: dict | None = None) -> dict | None:
    supabase_url = os.getenv("SUPABASE_URL", "").strip().rstrip("/")
    secret_key = os.getenv("SUPABASE_SECRET_KEY", "").strip()
    if not supabase_url or not secret_key:
        return None
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(
        f"{supabase_url}{path}",
        data=data,
        method=method,
        headers={
            "apikey": secret_key,
            "Authorization": f"Bearer {secret_key}",
            "Content-Type": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=8) as resp:
        raw = resp.read().decode("utf-8")
        return json.loads(raw) if raw else {}


def _find_supabase_auth_user_id(email: str) -> str | None:
    target = email.strip().lower()
    if not target:
        return None
    try:
        res = _supabase_admin_request("GET", "/auth/v1/admin/users?page=1&per_page=1000")
        for u in (res or {}).get("users", []):
            if str(u.get("email") or "").strip().lower() == target:
                return str(u.get("id") or "").strip() or None
    except Exception:
        return None
    return None


def sync_supabase_auth_user(
    *,
    email: str,
    password: str | None = None,
    role: str = "collector",
    name: str = "",
    existing_auth_id: str | None = None,
) -> str | None:
    """Provision or update a Supabase Auth user via Admin API when SUPABASE_SECRET_KEY is configured."""
    if not os.getenv("SUPABASE_URL", "").strip() or not os.getenv("SUPABASE_SECRET_KEY", "").strip():
        return existing_auth_id
    auth_id = (existing_auth_id or "").strip() or _find_supabase_auth_user_id(email)
    payload: dict = {
        "email": email.strip(),
        "email_confirm": True,
        "app_metadata": {"role": role},
        "user_metadata": {"name": name},
    }
    if password:
        payload["password"] = password

    try:
        if auth_id:
            _supabase_admin_request("PUT", f"/auth/v1/admin/users/{auth_id}", payload)
            return auth_id
        created = _supabase_admin_request("POST", "/auth/v1/admin/users", payload)
        return str((created or {}).get("id") or "").strip() or None
    except urllib.error.HTTPError:
        return auth_id or _find_supabase_auth_user_id(email)
    except Exception:
        return existing_auth_id
