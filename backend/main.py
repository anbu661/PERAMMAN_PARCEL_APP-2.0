import html
import hmac
import json
import logging
import os
import re
import secrets
import sys
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone
from typing import Any

_BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
if _BACKEND_DIR not in sys.path:
    sys.path.insert(0, _BACKEND_DIR)

from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel
from sqlalchemy import desc, func, or_, text
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from sqlalchemy.orm import Session

from database import SessionLocal, get_db
from models import (
    Branch,
    Hub,
    MessageConfig,
    Notification,
    Parcel,
    ParcelEvent,
    PasswordReset,
    PricingConfig,
    Shop,
    User,
    utcnow,
)
from qr_service import (
    QR_TOKEN_RE,
    build_tracking_url,
    extract_qr_lookup,
    generate_qr_token,
    get_request_origin,
    normalize_scan_stage,
    resolve_live_tracking_url,
    suggest_next_stage,
)
from security import (
    get_current_user,
    hash_otp,
    hash_password,
    require_roles,
    resolve_user_from_token,
    sign_session_token,
    sync_supabase_auth_user,
    verify_password,
)

load_dotenv(os.path.join(_BACKEND_DIR, ".env"))
load_dotenv()

logging.basicConfig(
    level=os.getenv("LOG_LEVEL", "INFO").upper(),
    format="%(asctime)s %(levelname)s [%(name)s] %(message)s",
)
logger = logging.getLogger("peramman_api")


# ==================== REAL-TIME WEBSOCKET HUB ====================


class TrackingConnectionManager:
    def __init__(self) -> None:
        self._clients: list[dict[str, Any]] = []

    async def connect(
        self,
        websocket: WebSocket,
        user: User | None = None,
        track_token: str | None = None,
    ) -> dict[str, Any]:
        await websocket.accept()
        meta = {"ws": websocket, "user": user, "track_token": track_token}
        self._clients.append(meta)
        await websocket.send_text(
            json.dumps({"type": "connected", "timestamp": utcnow().isoformat()})
        )
        return meta

    def disconnect(self, meta: dict[str, Any]) -> None:
        if meta in self._clients:
            self._clients.remove(meta)

    async def broadcast(
        self,
        event_type: str,
        payload: dict[str, Any],
        branch_id: int | None,
        manager_id: int | None,
        collector_id: int | None,
        qr_token: str | None,
    ) -> None:
        message = json.dumps(
            {
                "type": event_type,
                "payload": payload,
                "timestamp": utcnow().isoformat(),
            }
        )
        stale: list[dict[str, Any]] = []
        for client in list(self._clients):
            try:
                if client["track_token"]:
                    if qr_token and client["track_token"] == qr_token:
                        await client["ws"].send_text(message)
                    continue
                u: User | None = client["user"]
                if not u:
                    continue
                allowed = (
                    u.role == "admin"
                    or (
                        u.role == "manager"
                        and (manager_id == u.id or (u.branch_id is not None and branch_id == u.branch_id))
                    )
                    or (u.role == "collector" and collector_id == u.id)
                )
                if allowed:
                    await client["ws"].send_text(message)
            except Exception:
                stale.append(client)
        for s in stale:
            self.disconnect(s)


ws_hub = TrackingConnectionManager()


# ==================== SEEDING ====================


def seed_initial_data(db: Session) -> None:
    initial_pw = os.getenv("SEED_INITIAL_PASSWORD", "").strip()
    initial_hash = hash_password(initial_pw) if len(initial_pw) >= 8 else None

    if db.query(Branch).first():
        if initial_hash:
            seed_users = (
                db.query(User)
                .filter(User.uid.in_(["seed_admin_1", "seed_mgr_1", "seed_col_1"]))
                .all()
            )
            changed = False
            for su in seed_users:
                if not su.password_hash:
                    su.password_hash = initial_hash
                    changed = True
                if not su.supabase_auth_id and "@" in (su.email or ""):
                    synced_id = sync_supabase_auth_user(
                        email=su.email,
                        password=initial_pw,
                        role=su.role,
                        name=su.name,
                    )
                    if synced_id:
                        su.supabase_auth_id = synced_id
                        changed = True
            if changed:
                db.commit()
        return

    b1 = Branch(
        name="PER OFFICE",
        code="SVK_PER",
        status="Active",
        mobile="+91 98421 10001",
        email="per@peramman.com",
        address="12 Main Bazaar Rd, Sivakasi",
        city="Sivakasi",
        pincode="626123",
    )
    b2 = Branch(
        name="MPT OFFICE",
        code="SVK_SPT",
        status="Active",
        mobile="+91 98421 10002",
        email="mpt@peramman.com",
        address="44 Bypass Junction, Sivakasi",
        city="Sivakasi",
        pincode="626123",
    )
    db.add_all([b1, b2])
    db.flush()

    admin = User(
        uid="seed_admin_1",
        supabase_auth_id=(
            sync_supabase_auth_user(
                email="admin@peramman.com",
                password=initial_pw,
                role="admin",
                name="Peramman Admin",
            )
            if len(initial_pw) >= 8
            else None
        ),
        login_id="admin@peramman.com",
        email="admin@peramman.com",
        name="Peramman Admin",
        phone="+91 98421 00100",
        role="admin",
        password_hash=initial_hash,
        status="Active",
        assigned_hq="Sivakasi Main Hub",
    )
    mgr = User(
        uid="seed_mgr_1",
        supabase_auth_id=(
            sync_supabase_auth_user(
                email="karthik@peramman.com",
                password=initial_pw,
                role="manager",
                name="Karthik R.",
            )
            if len(initial_pw) >= 8
            else None
        ),
        login_id="M01_karthik",
        email="karthik@peramman.com",
        name="Karthik R.",
        phone="+91 98400 22110",
        role="manager",
        password_hash=initial_hash,
        branch_id=b2.id,
        status="Active",
    )
    db.add_all([admin, mgr])
    db.flush()

    col = User(
        uid="seed_col_1",
        supabase_auth_id=(
            sync_supabase_auth_user(
                email="aravind@peramman.com",
                password=initial_pw,
                role="collector",
                name="Aravind S.",
            )
            if len(initial_pw) >= 8
            else None
        ),
        login_id="COL-M01-04",
        email="aravind@peramman.com",
        name="Aravind S.",
        phone="+91 98421 77650",
        role="collector",
        password_hash=initial_hash,
        branch_id=b2.id,
        manager_id=mgr.id,
        status="Active",
    )
    db.add(col)
    db.flush()

    s1 = Shop(
        code="SHP-SPT-01",
        name="Sri Murugan Crackers",
        owner_name="Selvamani K.",
        phone="+91 98421 44510",
        address="14 Bypass Rd, Sivakasi, TN 626123",
        area="Sivakasi",
        branch_id=b2.id,
        manager_id=mgr.id,
    )
    s2 = Shop(
        code="SHP-SPT-02",
        name="Lakshmi Fireworks Depot",
        owner_name="Murugesan P.",
        phone="+91 98421 44520",
        address="88 Anna Salai, Sivakasi, TN 626123",
        area="Sivakasi",
        branch_id=b2.id,
        manager_id=mgr.id,
    )
    h1 = Hub(
        name="Madurai Point Hub",
        city="Madurai",
        phone="+91 94431 22890",
        address="42 West Masi Street, Madurai",
    )
    h2 = Hub(
        name="Coimbatore Central Hub",
        city="Coimbatore",
        phone="+91 94431 55110",
        address="18 Gandhipuram Main Rd, Coimbatore",
    )
    db.add_all([s1, s2, h1, h2])
    db.flush()

    db.add(PricingConfig())
    db.add(
        MessageConfig(
            manager_id=mgr.id,
            template_name="Default SMS / WhatsApp",
            template_body=(
                "Peramman Parcel {TRACKING_ID} from {SHOP_NAME} to {RECEIVER_NAME} "
                "at {DESTINATION} is now {PARCEL_STATUS}."
            ),
        )
    )

    base_origin = os.getenv("APP_BASE_URL", "http://localhost:8080").strip().rstrip("/")
    tok1 = generate_qr_token()
    url1 = build_tracking_url(tok1, base_origin)
    p1 = Parcel(
        tracking_id="#SVK_SPT_000105",
        parcel_code="PRC-8841",
        entry_type="Shop Collection",
        branch_id=b2.id,
        shop_id=s1.id,
        shop_name=s1.name,
        sender_name=s1.name,
        sender_mobile=s1.phone,
        sender_address=s1.address,
        receiver_name="Arun Kumar",
        receiver_mobile="+91 87654 32109",
        destination_type="Outside Chennai (Select Hub)",
        hub_id=h1.id,
        destination_name=h1.name,
        destination_address=f"{h1.address} ({h1.phone})",
        product_type="Crackers Box",
        description="Festival Assorted Pack",
        category="Medium",
        quantity=2,
        weight_kg=4.0,
        length_cm=20,
        width_cm=20,
        height_cm=15,
        rate_per_kg=55,
        base_charge=220,
        additional_charge=30,
        total_charge=250,
        status="Assigned",
        manager_id=mgr.id,
        collector_id=col.id,
        qr_token=tok1,
        tracking_url=url1,
    )
    db.add(p1)
    db.flush()

    db.add(
        ParcelEvent(
            parcel_id=p1.id,
            stage="Assigned",
            description="Order Placed & Unique Tracking QR Generated by Manager",
            location=b2.name,
            actor_name=mgr.name,
            actor_role="manager",
            scanned_url=url1,
            scan_method="QR Generated",
        )
    )
    db.add(
        Notification(
            role="collector",
            user_id=col.id,
            type="qr",
            title="New parcel assigned to you",
            body=f"{p1.tracking_id} · {p1.shop_name} → {p1.destination_name}",
        )
    )
    db.commit()


@asynccontextmanager
async def lifespan(_app: FastAPI):
    db = SessionLocal()
    try:
        seed_initial_data(db)
    finally:
        db.close()
    yield


app = FastAPI(title="Peramman Parcel Service API", version="1.0.0", lifespan=lifespan)


@app.exception_handler(Exception)
async def unhandled_exception_handler(request: Request, exc: Exception):
    # Log exception class and path only; never log raw request bodies or secrets.
    logger.error("Unhandled %s on %s %s", type(exc).__name__, request.method, request.url.path)
    return JSONResponse(status_code=500, content={"detail": "Internal server error."})

# Allowlisted CORS (never wildcard '*' on authenticated routes)
_extra_origins = [
    o.strip().rstrip("/")
    for o in os.getenv("CORS_ORIGINS", "").split(",")
    if o.strip()
]
_app_base = os.getenv("APP_BASE_URL", "").strip().rstrip("/")
if _app_base and _app_base not in _extra_origins:
    _extra_origins.append(_app_base)

app.add_middleware(
    CORSMiddleware,
    allow_origins=_extra_origins,
    allow_origin_regex=r"^http://(localhost|127\.0\.0\.1)(:\d{1,5})?$",
    allow_credentials=False,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type"],
)


# ==================== SERIALIZERS (MATCHING FLUTTER models.dart) ====================


def fmt_ts(dt: datetime | None) -> str:
    if not dt:
        return ""
    return dt.strftime("%d %b %Y • %I:%M %p")


def parse_dimensions(dim_str: str | None) -> tuple[int, int, int]:
    if isinstance(dim_str, str):
        nums = [int(n) for n in re.findall(r"\d+", dim_str) if int(n) > 0]
        if len(nums) >= 3:
            return (nums[0], nums[1], nums[2])
    return (20, 20, 15)


def serialize_user(
    u: User,
    branch_map: dict[int, Branch],
    user_map: dict[int, User],
    shop_by_mgr: dict[int, str] | None = None,
) -> dict[str, Any]:
    b = branch_map.get(u.branch_id) if u.branch_id else None
    parent = user_map.get(u.manager_id) if u.manager_id else None
    return {
        "id": u.id,
        "name": u.name,
        "role": u.role,
        "login_id": u.login_id,
        "email": u.email,
        "phone": u.phone,
        "branch_id": u.branch_id,
        "branch_name": b.name if b else None,
        "branch_code": b.code if b else None,
        "parent_manager_id": u.manager_id,
        "parent_manager_name": parent.name if parent else None,
        "assigned_shop_name": shop_by_mgr.get(u.id) if shop_by_mgr else None,
        "status": u.status,
        "last_login_at": fmt_ts(u.last_login_at),
    }


def serialize_branch(b: Branch) -> dict[str, Any]:
    return {
        "id": b.id,
        "name": b.name,
        "code": b.code,
        "status": b.status,
        "phone": b.mobile,
        "email": b.email,
        "address": b.address,
        "city": b.city,
        "pincode": b.pincode,
        "operating_hours": b.hours,
    }


def serialize_shop(s: Shop, branch_map: dict[int, Branch], user_map: dict[int, User]) -> dict[str, Any]:
    b = branch_map.get(s.branch_id) if s.branch_id else None
    m = user_map.get(s.manager_id) if s.manager_id else None
    return {
        "id": s.id,
        "shop_code": s.code,
        "name": s.name,
        "owner_name": s.owner_name,
        "phone": s.phone,
        "address": s.address,
        "pickup_hours": s.pickup_hours,
        "branch_id": s.branch_id,
        "branch_name": b.name if b else "",
        "manager_id": s.manager_id,
        "manager_name": m.name if m else "",
        "verified": s.verified,
        "status": s.status,
    }


def serialize_hub(h: Hub) -> dict[str, Any]:
    return {
        "id": h.id,
        "name": h.name,
        "location": h.city,
        "phone": h.phone,
        "address": h.address,
        "status": h.status,
    }


def serialize_pricing(p: PricingConfig | None) -> dict[str, Any]:
    if not p:
        return {
            "product_types": "Crackers Box, Sparklers Carton, Gift Box",
            "small_rate": 40,
            "medium_rate": 55,
            "large_rate": 75,
            "collection_charge": 30,
            "max_weight_kg": 50,
            "min_charge": 50,
            "max_dimensions_cm": "120 × 90 × 90",
        }
    return {
        "product_types": p.product_types,
        "small_rate": float(p.small_rate),
        "medium_rate": float(p.medium_rate),
        "large_rate": float(p.large_rate),
        "collection_charge": float(p.handling_charge),
        "max_weight_kg": float(p.max_weight_kg),
        "min_charge": float(p.min_charge),
        "max_dimensions_cm": p.max_dimensions,
    }


def serialize_message(
    m: MessageConfig,
    user_map: dict[int, User],
    branch_map: dict[int, Branch],
) -> dict[str, Any]:
    mgr = user_map.get(m.manager_id) if m.manager_id else None
    br = branch_map.get(mgr.branch_id) if mgr and mgr.branch_id else None
    triggers: list[str] = []
    if m.trigger_order_placed:
        triggers.append("Order Placed")
    if m.trigger_parcel_packed:
        triggers.append("Parcel Packed")
    if m.trigger_dispatched:
        triggers.append("Dispatched")
    if m.trigger_in_transit:
        triggers.append("In Transit")
    if m.trigger_reached_destination:
        triggers.append("Reached Destination Hub")
    if m.trigger_delivered:
        triggers.append("Delivered")
    label = f"{mgr.name} ({br.name})" if mgr and br else (mgr.name if mgr else m.template_name)
    return {
        "id": m.id,
        "manager_label": label,
        "sms_whatsapp_enabled": m.sms_whatsapp_both,
        "trigger_events": triggers,
        "template_body": m.template_body,
    }


def serialize_parcel(
    p: Parcel,
    events: list[ParcelEvent],
    user_map: dict[int, User],
    live_url: str,
) -> dict[str, Any]:
    mgr = user_map.get(p.manager_id) if p.manager_id else None
    col = user_map.get(p.collector_id) if p.collector_id else None
    dest_lower = (p.destination_type or "").lower()
    dest_type = "chennai" if dest_lower == "chennai" or "within chennai" in dest_lower else "outside"
    ordered = sorted(events, key=lambda e: e.created_at)
    return {
        "id": p.id,
        "parcel_code": p.parcel_code,
        "tracking_id": p.tracking_id,
        "qr_payload": live_url or f"PPS|{p.tracking_id}|{p.parcel_code}",
        "qr_token": p.qr_token,
        "tracking_url": live_url,
        "entry_type": p.entry_type,
        "branch_id": p.branch_id,
        "source_name": p.shop_name,
        "sender_name": p.sender_name,
        "sender_mobile": p.sender_mobile,
        "sender_address": p.sender_address,
        "receiver_name": p.receiver_name,
        "receiver_mobile": p.receiver_mobile,
        "destination_type": dest_type,
        "destination_name": p.destination_name,
        "destination_address": p.destination_address,
        "product_type": p.product_type,
        "description": p.description,
        "quantity": int(p.quantity),
        "weight_kg": float(p.weight_kg),
        "dimensions_cm": f"{p.length_cm} × {p.width_cm} × {p.height_cm} cm",
        "category": p.category,
        "base_charge": float(p.base_charge),
        "additional_charge": float(p.additional_charge),
        "total_charge": float(p.total_charge),
        "status": p.status,
        "manager_id": p.manager_id,
        "manager_name": mgr.name if mgr else "Karthik R.",
        "collector_id": p.collector_id,
        "collector_name": col.name if col else None,
        "collector_phone": col.phone if col else None,
        "created_at": fmt_ts(p.created_at),
        "updated_at": fmt_ts(p.updated_at),
        "history": [
            {
                "status": ev.stage,
                "created_at": fmt_ts(ev.created_at),
                "location": ev.location,
                "actor_name": ev.actor_name,
                "qr_scanned": "scan" in (ev.scan_method or "").lower(),
                "scanned_url": ev.scanned_url,
                "scan_method": ev.scan_method,
            }
            for ev in ordered
        ],
    }


def serialize_notification(n: Notification) -> dict[str, Any]:
    m = re.search(r"#[A-Z0-9_]+", n.body or "")
    return {
        "id": n.id,
        "target_role": n.role,
        "title": n.title,
        "subtitle": n.body,
        "created_at": fmt_ts(n.created_at),
        "category": n.type,
        "parcel_tracking_id": m.group(0) if m else None,
    }


# ==================== REQUEST SCHEMAS ====================


class LoginBody(BaseModel):
    loginId: str
    password: str
    role: str


class ResolveLoginBody(BaseModel):
    loginId: str
    role: str


class ClaimPasswordBody(BaseModel):
    loginId: str
    password: str
    role: str


class ProfileUpdateBody(BaseModel):
    name: str | None = None
    email: str | None = None
    phone: str | None = None


class ChangePasswordBody(BaseModel):
    currentPassword: str | None = None
    newPassword: str


class ForgotPasswordBody(BaseModel):
    contact: str | None = None
    identifier: str | None = None
    role: str | None = None


class ResetPasswordBody(BaseModel):
    contact: str | None = None
    identifier: str | None = None
    otp: str
    newPassword: str


class VerifyQrBody(BaseModel):
    qrPayload: str | None = None
    scannedData: str | None = None


class ScanParcelBody(BaseModel):
    status: str | None = None
    stage: str | None = None
    location: str = "Sivakasi Collection Point"
    qrPayload: str | None = None
    scannedUrl: str | None = None


# ==================== HEALTH ====================


@app.get("/api/v1/health")
def health(db: Session = Depends(get_db)):
    try:
        db.execute(text("SELECT 1"))
    except SQLAlchemyError:
        raise HTTPException(status_code=503, detail="Database connection unavailable.")
    supabase_url = os.getenv("SUPABASE_URL", "").strip()
    return {
        "status": "ok",
        "api": "v1",
        "database": "supabase-postgresql" if supabase_url else "postgresql",
        "supabaseAuth": bool(supabase_url),
        "qrTracking": "enabled",
    }


@app.post("/api/v1/auth/resolve-login")
def resolve_login_email(body: ResolveLoginBody, db: Session = Depends(get_db)):
    normalized = body.loginId.strip().lower()
    role = body.role.strip().lower()
    if not normalized:
        raise HTTPException(status_code=400, detail="Login ID is required.")
    user = (
        db.query(User)
        .filter(
            or_(
                func.lower(User.login_id) == normalized,
                func.lower(User.email) == normalized,
            ),
            func.lower(User.role) == role,
        )
        .first()
    )
    if not user:
        raise HTTPException(status_code=404, detail="Invalid credentials for selected role.")
    if user.status != "Active":
        raise HTTPException(status_code=403, detail="Account is deactivated. Contact Admin.")
    return {"email": user.email}


# ==================== AUTH & PROFILE ====================


@app.post("/api/v1/auth/login")
def login(body: LoginBody, db: Session = Depends(get_db)):
    normalized = body.loginId.strip().lower()
    role = body.role.strip().lower()
    if not normalized or not body.password:
        raise HTTPException(status_code=400, detail="Login ID and password are required.")

    user = (
        db.query(User)
        .filter(
            or_(
                func.lower(User.login_id) == normalized,
                func.lower(User.email) == normalized,
            ),
            func.lower(User.role) == role,
        )
        .first()
    )
    env_admin_pass = os.getenv("ADMIN_PASSCODE", "").strip()

    def _verify_for(target: User) -> bool:
        if target.password_hash and verify_password(body.password, target.password_hash):
            return True
        if target.role == "admin" and env_admin_pass:
            return hmac.compare_digest(body.password, env_admin_pass)
        return False

    if not user:
        other = (
            db.query(User)
            .filter(
                or_(
                    func.lower(User.login_id) == normalized,
                    func.lower(User.email) == normalized,
                )
            )
            .first()
        )
        if other and _verify_for(other):
            raise HTTPException(
                status_code=403,
                detail=f"This account belongs to {other.role.title()}, not {role.title()}.",
            )
        raise HTTPException(status_code=401, detail="Invalid credentials for selected role.")
    if user.status != "Active":
        raise HTTPException(status_code=403, detail="Account is deactivated. Contact Admin.")

    if not user.password_hash and not (user.role == "admin" and env_admin_pass):
        raise HTTPException(
            status_code=403,
            detail="First-time password setup required. Please set your password to continue.",
        )

    if not _verify_for(user):
        raise HTTPException(status_code=401, detail="Incorrect password. Please try again.")

    if not user.supabase_auth_id and len(body.password) >= 6 and "@" in (user.email or ""):
        synced_id = sync_supabase_auth_user(
            email=user.email,
            password=body.password,
            role=user.role,
            name=user.name,
        )
        if synced_id:
            user.supabase_auth_id = synced_id

    user.last_login_at = utcnow()
    db.commit()

    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in db.query(User).all()}
    shop_by_mgr: dict[int, str] = {}
    for s in db.query(Shop).all():
        if s.manager_id and s.manager_id not in shop_by_mgr:
            shop_by_mgr[s.manager_id] = s.name

    return {
        "token": sign_session_token(user),
        "user": serialize_user(user, branch_map, user_map, shop_by_mgr),
    }


@app.post("/api/v1/auth/claim-password")
def claim_password(body: ClaimPasswordBody, db: Session = Depends(get_db)):
    if len(body.password) < 8:
        raise HTTPException(status_code=400, detail="Password must be at least 8 characters.")
    normalized = body.loginId.strip().lower()
    role = body.role.strip().lower()
    user = (
        db.query(User)
        .filter(
            or_(
                func.lower(User.login_id) == normalized,
                func.lower(User.email) == normalized,
            ),
            func.lower(User.role) == role,
        )
        .first()
    )
    if not user:
        raise HTTPException(status_code=404, detail="Account not found for selected role.")
    if user.role == "admin" and os.getenv("ADMIN_PASSCODE", "").strip():
        raise HTTPException(status_code=403, detail="Admin password is managed by environment secrets.")
    if user.password_hash:
        raise HTTPException(status_code=409, detail="Password already configured. Please sign in normally.")

    user.password_hash = hash_password(body.password)
    user.supabase_auth_id = sync_supabase_auth_user(
        email=user.email,
        password=body.password,
        role=user.role,
        name=user.name,
        existing_auth_id=user.supabase_auth_id,
    )
    user.last_login_at = utcnow()
    db.commit()

    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in db.query(User).all()}
    return {
        "token": sign_session_token(user),
        "user": serialize_user(user, branch_map, user_map),
    }


@app.get("/api/v1/profile")
def get_profile(me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in db.query(User).all()}
    shop_by_mgr = {s.manager_id: s.name for s in db.query(Shop).all() if s.manager_id}
    return {"user": serialize_user(me, branch_map, user_map, shop_by_mgr)}


@app.put("/api/v1/profile")
def update_profile(
    body: ProfileUpdateBody,
    me: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if body.name and body.name.strip() and me.role == "admin":
        me.name = body.name.strip()
    if body.email and body.email.strip():
        me.email = body.email.strip()
    if body.phone and body.phone.strip():
        me.phone = body.phone.strip()
    db.commit()
    db.refresh(me)
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in db.query(User).all()}
    return {"user": serialize_user(me, branch_map, user_map)}


@app.post("/api/v1/auth/change-password")
def change_password(
    body: ChangePasswordBody,
    me: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if len(body.newPassword) < 8:
        raise HTTPException(status_code=400, detail="New password must be at least 8 characters.")
    if me.password_hash:
        if not body.currentPassword or not verify_password(body.currentPassword, me.password_hash):
            raise HTTPException(status_code=400, detail="Current password is incorrect.")
    me.password_hash = hash_password(body.newPassword)
    me.supabase_auth_id = sync_supabase_auth_user(
        email=me.email,
        password=body.newPassword,
        role=me.role,
        name=me.name,
        existing_auth_id=me.supabase_auth_id,
    )
    db.commit()
    return {"message": "Password updated successfully."}


@app.post("/api/v1/auth/forgot-password")
def forgot_password(body: ForgotPasswordBody, db: Session = Depends(get_db)):
    q = (body.contact or body.identifier or "").strip()
    if not q:
        raise HTTPException(status_code=400, detail="Registered email, Login ID, or phone is required.")
    q_lower = q.lower()
    query = db.query(User).filter(
        or_(
            func.lower(User.email) == q_lower,
            func.lower(User.login_id) == q_lower,
            User.phone == q,
        )
    )
    if body.role and body.role.strip():
        query = query.filter(func.lower(User.role) == body.role.strip().lower())
    user = query.first()
    if not user:
        raise HTTPException(status_code=404, detail="No registered account found for that contact.")

    otp = str(100000 + secrets.randbelow(900000))
    db.add(
        PasswordReset(
            identifier=user.login_id,
            role=user.role,
            otp_hash=hash_otp(otp),
            expires_at=utcnow() + timedelta(minutes=15),
            used=False,
        )
    )
    db.commit()
    return {
        "message": "Verification code generated.",
        "resolvedIdentifier": user.login_id,
        "verificationCode": otp,
    }


@app.post("/api/v1/auth/reset-password")
def reset_password(body: ResetPasswordBody, db: Session = Depends(get_db)):
    q = (body.contact or body.identifier or "").strip()
    if not q or len(body.newPassword) < 8:
        raise HTTPException(status_code=400, detail="Valid contact, OTP, and password (min 8 chars) required.")
    q_lower = q.lower()
    user = db.query(User).filter(
        or_(
            func.lower(User.login_id) == q_lower,
            func.lower(User.email) == q_lower,
            User.phone == q,
        )
    ).first()
    if not user:
        raise HTTPException(status_code=404, detail="Account not found.")
    latest = (
        db.query(PasswordReset)
        .filter(PasswordReset.identifier == user.login_id, PasswordReset.used.is_(False))
        .order_by(desc(PasswordReset.created_at))
        .first()
    )
    if not latest:
        raise HTTPException(status_code=400, detail="Verification code expired or invalid.")
    expires_at = (
        latest.expires_at
        if latest.expires_at.tzinfo is not None
        else latest.expires_at.replace(tzinfo=timezone.utc)
    )
    if expires_at < utcnow():
        raise HTTPException(status_code=400, detail="Verification code expired or invalid.")
    if not hmac.compare_digest(hash_otp(body.otp.strip()), latest.otp_hash):
        raise HTTPException(status_code=400, detail="Invalid 6-digit verification code.")

    user.password_hash = hash_password(body.newPassword)
    user.supabase_auth_id = sync_supabase_auth_user(
        email=user.email,
        password=body.newPassword,
        role=user.role,
        name=user.name,
        existing_auth_id=user.supabase_auth_id,
    )
    latest.used = True
    db.commit()
    return {"message": "Password reset successfully."}


# ==================== BRANCHES ====================


@app.get("/api/v1/branches")
def list_branches(_me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    rows = db.query(Branch).order_by(Branch.id).all()
    return {"branches": [serialize_branch(b) for b in rows]}


@app.post("/api/v1/branches", status_code=201)
def create_branch(
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    name = str(payload.get("name") or "").strip()
    code = str(payload.get("code") or "").strip().upper()
    if not name or not code:
        raise HTTPException(status_code=400, detail="Branch name and code are required.")
    b = Branch(
        name=name,
        code=code,
        status="Inactive" if payload.get("status") == "Inactive" else "Active",
        mobile=str(payload.get("phone") or payload.get("mobile") or "+91 98422 88901").strip(),
        email=str(payload.get("email") or "branch@perammanparcel.in").strip(),
        address=str(payload.get("address") or "Sivakasi Main Road").strip(),
        city=str(payload.get("city") or "Sivakasi").strip(),
        pincode=str(payload.get("pincode") or "626123").strip(),
        hours=str(payload.get("operatingHours") or "08:00 AM – 09:00 PM").strip(),
    )
    db.add(b)
    try:
        db.commit()
        db.refresh(b)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Branch code already exists.")
    return {"branch": serialize_branch(b)}


@app.patch("/api/v1/branches/{branch_id}/status")
def update_branch_status(
    branch_id: int,
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    b = db.query(Branch).filter(Branch.id == branch_id).first()
    if not b:
        raise HTTPException(status_code=404, detail="Branch not found.")
    b.status = "Inactive" if payload.get("status") == "Inactive" else "Active"
    db.commit()
    return {"branch": serialize_branch(b)}


@app.put("/api/v1/branches/{branch_id}")
def update_branch(
    branch_id: int,
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    b = db.query(Branch).filter(Branch.id == branch_id).first()
    if not b:
        raise HTTPException(status_code=404, detail="Branch not found.")
    if payload.get("name"):
        b.name = str(payload["name"]).strip()
    if payload.get("code"):
        b.code = str(payload["code"]).strip().upper()
    if payload.get("status"):
        b.status = "Inactive" if payload["status"] == "Inactive" else "Active"
    if payload.get("phone") or payload.get("mobile"):
        b.mobile = str(payload.get("phone") or payload.get("mobile")).strip()
    if payload.get("email"):
        b.email = str(payload["email"]).strip()
    if payload.get("address") is not None:
        b.address = str(payload["address"]).strip()
    if payload.get("city") is not None:
        b.city = str(payload["city"]).strip()
    if payload.get("pincode") is not None:
        b.pincode = str(payload["pincode"]).strip()
    try:
        db.commit()
        db.refresh(b)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Branch code already exists.")
    return {"branch": serialize_branch(b)}


@app.delete("/api/v1/branches/{branch_id}")
def delete_branch(
    branch_id: int,
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    b = db.query(Branch).filter(Branch.id == branch_id).first()
    if not b:
        raise HTTPException(status_code=404, detail="Branch not found.")
    user_count = db.query(User).filter(User.branch_id == branch_id).count()
    shop_count = db.query(Shop).filter(Shop.branch_id == branch_id).count()
    active_parcels = (
        db.query(Parcel)
        .filter(Parcel.branch_id == branch_id, ~Parcel.status.ilike("%deliver%"))
        .count()
    )
    if user_count or shop_count or active_parcels:
        raise HTTPException(
            status_code=409,
            detail="Cannot delete branch with associated Managers, Collectors, Shops, or active Parcels.",
        )
    db.delete(b)
    db.commit()
    return {"deleted": True}


@app.post("/api/v1/branches/{branch_id}/assign-shops")
def assign_shops_to_branch(
    branch_id: int,
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    branch = db.query(Branch).filter(Branch.id == branch_id).first()
    if not branch:
        raise HTTPException(status_code=404, detail="Branch not found.")
    shop_ids = payload.get("shopIds") or []
    clean_ids = [int(i) for i in shop_ids if str(i).isdigit()]
    mgr = db.query(User).filter(User.role == "manager", User.branch_id == branch_id).first()
    if clean_ids:
        db.query(Shop).filter(Shop.id.in_(clean_ids)).update(
            {"branch_id": branch_id, **({"manager_id": mgr.id} if mgr else {})},
            synchronize_session=False,
        )
        db.commit()
    return {"assigned": len(clean_ids)}


# ==================== USERS ====================


@app.get("/api/v1/users")
def list_users(me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    all_users = db.query(User).order_by(User.id).all()
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in all_users}
    shop_by_mgr = {s.manager_id: s.name for s in db.query(Shop).all() if s.manager_id}

    if me.role == "manager":
        scoped = [
            u
            for u in all_users
            if u.id == me.id
            or (
                u.role == "collector"
                and (u.manager_id == me.id or (me.branch_id is not None and u.branch_id == me.branch_id))
            )
        ]
    elif me.role == "collector":
        scoped = [u for u in all_users if u.id == me.id or u.id == me.manager_id]
    else:
        scoped = all_users

    return {"users": [serialize_user(u, branch_map, user_map, shop_by_mgr) for u in scoped]}


@app.post("/api/v1/users", status_code=201)
def create_user(
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    name = str(payload.get("name") or "").strip()
    login_id = str(payload.get("loginId") or "").strip()
    password = str(payload.get("password") or "")
    role = str(payload.get("role") or "").strip().lower()
    if not name or not login_id or len(password) < 6:
        raise HTTPException(status_code=400, detail="Name, Login ID, and password (min 6 chars) are required.")
    if role not in ("manager", "collector"):
        raise HTTPException(status_code=400, detail="Role must be manager or collector.")

    email = str(payload.get("email") or "").strip().lower()
    if not email:
        email = login_id.lower() if "@" in login_id else f"{login_id.lower()}@peramman.com"
    existing_login = db.query(User).filter(func.lower(User.login_id) == login_id.lower()).first()
    if existing_login:
        raise HTTPException(status_code=409, detail="Login ID already exists.")
    mgr_id = payload.get("parentManagerId") or payload.get("managerId")
    u = User(
        uid=f"local_{login_id}_{secrets.token_hex(4)}",
        supabase_auth_id=sync_supabase_auth_user(
            email=email,
            password=password,
            role=role,
            name=name,
        ),
        login_id=login_id,
        email=email,
        name=name,
        phone=str(payload.get("phone") or "").strip(),
        role=role,
        password_hash=hash_password(password),
        branch_id=int(payload["branchId"]) if payload.get("branchId") else None,
        manager_id=int(mgr_id) if mgr_id else None,
        status="Inactive" if payload.get("status") == "Inactive" else "Active",
    )
    db.add(u)
    try:
        db.commit()
        db.refresh(u)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Login ID already exists.")

    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {x.id: x for x in db.query(User).all()}
    return {"user": serialize_user(u, branch_map, user_map)}


@app.put("/api/v1/users/{user_id}")
def update_user(
    user_id: int,
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    u = db.query(User).filter(User.id == user_id).first()
    if not u:
        raise HTTPException(status_code=404, detail="User not found.")
    if payload.get("name"):
        u.name = str(payload["name"]).strip()
    if payload.get("loginId"):
        new_login = str(payload["loginId"]).strip()
        if new_login.lower() != u.login_id.lower():
            clash = (
                db.query(User)
                .filter(func.lower(User.login_id) == new_login.lower(), User.id != u.id)
                .first()
            )
            if clash:
                raise HTTPException(status_code=409, detail="Login ID already exists.")
        u.login_id = new_login
    if "phone" in payload:
        u.phone = str(payload.get("phone") or "").strip()
    if payload.get("email"):
        u.email = str(payload["email"]).strip().lower()
    if payload.get("status") in ("Active", "Inactive"):
        u.status = payload["status"]
    if "branchId" in payload:
        u.branch_id = int(payload["branchId"]) if payload["branchId"] else None
    if "parentManagerId" in payload or "managerId" in payload:
        mgr = payload.get("parentManagerId") if "parentManagerId" in payload else payload.get("managerId")
        u.manager_id = int(mgr) if mgr else None

    new_password = str(payload.get("password") or "")
    if new_password:
        if len(new_password) < 6:
            raise HTTPException(status_code=400, detail="Password must be at least 6 characters.")
        u.password_hash = hash_password(new_password)

    if new_password or payload.get("email") or payload.get("name"):
        u.supabase_auth_id = sync_supabase_auth_user(
            email=u.email,
            password=new_password or None,
            role=u.role,
            name=u.name,
            existing_auth_id=u.supabase_auth_id,
        )

    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Login ID already exists.")
    db.refresh(u)
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {x.id: x for x in db.query(User).all()}
    return {"user": serialize_user(u, branch_map, user_map)}


@app.patch("/api/v1/users/{user_id}/status")
def patch_user_status(
    user_id: int,
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    u = db.query(User).filter(User.id == user_id).first()
    if not u:
        raise HTTPException(status_code=404, detail="User not found.")
    u.status = "Inactive" if payload.get("status") == "Inactive" else "Active"
    db.commit()
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {x.id: x for x in db.query(User).all()}
    return {"user": serialize_user(u, branch_map, user_map)}


@app.delete("/api/v1/users/{user_id}")
def delete_user(
    user_id: int,
    admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    if user_id == admin.id:
        raise HTTPException(status_code=400, detail="Cannot delete your own active admin account.")
    db.query(User).filter(User.id == user_id).delete()
    db.commit()
    return {"deleted": True}


# ==================== SHOPS, HUBS, RECEIVERS ====================


@app.get("/api/v1/shops")
def list_shops(me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    all_shops = db.query(Shop).order_by(Shop.id).all()
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in db.query(User).all()}
    if me.role == "manager":
        scoped = [
            s
            for s in all_shops
            if s.manager_id == me.id
            or (s.manager_id is None and me.branch_id is not None and s.branch_id == me.branch_id)
        ]
    elif me.role == "collector":
        scoped = [s for s in all_shops if me.branch_id and s.branch_id == me.branch_id]
    else:
        scoped = all_shops
    return {"shops": [serialize_shop(s, branch_map, user_map) for s in scoped]}


@app.post("/api/v1/shops", status_code=201)
def create_shop(
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    name = str(payload.get("name") or "").strip()
    phone = str(payload.get("phone") or "").strip()
    address = str(payload.get("address") or "").strip()
    if not name or not phone or not address:
        raise HTTPException(status_code=400, detail="Shop name, phone, and address are required.")
    code = str(payload.get("shopCode") or f"SHP-{secrets.token_hex(2).upper()}").strip().upper()
    s = Shop(
        code=code,
        name=name,
        owner_name=str(payload.get("ownerName") or name).strip(),
        phone=phone,
        address=address,
        area=str(payload.get("area") or "Sivakasi").strip(),
        pickup_hours=str(payload.get("pickupHours") or "09:00 AM – 08:00 PM").strip(),
        branch_id=int(payload["branchId"]) if payload.get("branchId") else None,
        manager_id=int(payload["managerId"]) if payload.get("managerId") else None,
    )
    db.add(s)
    try:
        db.commit()
        db.refresh(s)
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Shop code already exists.")
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in db.query(User).all()}
    return {"shop": serialize_shop(s, branch_map, user_map)}


@app.put("/api/v1/shops/{shop_id}")
def update_shop(
    shop_id: int,
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    s = db.query(Shop).filter(Shop.id == shop_id).first()
    if not s:
        raise HTTPException(status_code=404, detail="Shop not found.")
    for src, dst in [
        ("name", "name"),
        ("ownerName", "owner_name"),
        ("phone", "phone"),
        ("address", "address"),
        ("area", "area"),
        ("pickupHours", "pickup_hours"),
    ]:
        if payload.get(src):
            setattr(s, dst, str(payload[src]).strip())
    if "branchId" in payload:
        s.branch_id = int(payload["branchId"]) if payload["branchId"] else None
    if "managerId" in payload:
        s.manager_id = int(payload["managerId"]) if payload["managerId"] else None
    db.commit()
    db.refresh(s)
    branch_map = {b.id: b for b in db.query(Branch).all()}
    user_map = {u.id: u for u in db.query(User).all()}
    return {"shop": serialize_shop(s, branch_map, user_map)}


@app.delete("/api/v1/shops/{shop_id}")
def delete_shop(
    shop_id: int,
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    db.query(Shop).filter(Shop.id == shop_id).delete()
    db.commit()
    return {"deleted": True}


@app.get("/api/v1/hubs")
def list_hubs(_me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return {"hubs": [serialize_hub(h) for h in db.query(Hub).order_by(Hub.id).all()]}


@app.post("/api/v1/hubs", status_code=201)
def create_hub(
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    name = str(payload.get("name") or "").strip()
    city = str(payload.get("location") or payload.get("city") or "").strip()
    phone = str(payload.get("phone") or "").strip()
    address = str(payload.get("address") or "").strip()
    if not name or not city or not phone or not address:
        raise HTTPException(status_code=400, detail="Hub name, location, phone, and address are required.")
    h = Hub(name=name, city=city, phone=phone, address=address)
    db.add(h)
    db.commit()
    db.refresh(h)
    return {"hub": serialize_hub(h)}


@app.patch("/api/v1/hubs/{hub_id}/status")
def patch_hub_status(
    hub_id: int,
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    h = db.query(Hub).filter(Hub.id == hub_id).first()
    if not h:
        raise HTTPException(status_code=404, detail="Hub not found.")
    h.status = "Inactive" if payload.get("status") == "Inactive" else "Active"
    db.commit()
    return {"hub": serialize_hub(h)}


@app.get("/api/v1/receivers")
def list_receivers(_me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    seen: dict[str, dict[str, Any]] = {}
    idx = 1
    for p in db.query(Parcel).order_by(desc(Parcel.created_at)).all():
        key = f"{p.receiver_name.lower()}|{p.receiver_mobile}"
        if key not in seen:
            seen[key] = {
                "id": idx,
                "name": p.receiver_name,
                "phone": p.receiver_mobile,
                "default_address": p.destination_address or p.destination_name,
            }
            idx += 1
    return {"receivers": list(seen.values())}


# ==================== PRICING & MESSAGES ====================


@app.get("/api/v1/pricing")
def get_pricing(_me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return {"pricing": serialize_pricing(db.query(PricingConfig).first())}


@app.put("/api/v1/pricing")
def update_pricing(
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    row = db.query(PricingConfig).first()
    if not row:
        row = PricingConfig()
        db.add(row)
    row.product_types = str(payload.get("productTypes") or row.product_types).strip()
    row.small_rate = max(1, int(round(float(payload.get("smallRate") or row.small_rate))))
    row.medium_rate = max(1, int(round(float(payload.get("mediumRate") or row.medium_rate))))
    row.large_rate = max(1, int(round(float(payload.get("largeRate") or row.large_rate))))
    row.handling_charge = max(
        0, int(round(float(payload.get("collectionCharge", payload.get("handlingCharge", row.handling_charge)))))
    )
    row.max_weight_kg = max(1, int(round(float(payload.get("maxWeightKg") or row.max_weight_kg))))
    row.min_charge = max(0, int(round(float(payload.get("minCharge") or row.min_charge))))
    row.max_dimensions = str(payload.get("maxDimensionsCm") or payload.get("maxDimensions") or row.max_dimensions).strip()
    row.updated_at = utcnow()
    db.commit()
    db.refresh(row)
    return {"pricing": serialize_pricing(row)}


@app.get("/api/v1/messages")
def list_messages(_me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    user_map = {u.id: u for u in db.query(User).all()}
    branch_map = {b.id: b for b in db.query(Branch).all()}
    rows = db.query(MessageConfig).order_by(MessageConfig.id).all()
    return {"templates": [serialize_message(m, user_map, branch_map) for m in rows]}


@app.put("/api/v1/messages")
def update_message(
    payload: dict[str, Any],
    _admin: User = Depends(require_roles("admin")),
    db: Session = Depends(get_db),
):
    tid = payload.get("id")
    row = db.query(MessageConfig).filter(MessageConfig.id == int(tid)).first() if tid else db.query(MessageConfig).first()
    if not row:
        row = MessageConfig(template_body="")
        db.add(row)
    triggers = {str(t).lower() for t in (payload.get("triggerEvents") or [])}
    row.sms_whatsapp_both = bool(payload.get("smsWhatsappEnabled", True))
    row.trigger_order_placed = "order placed" in triggers
    row.trigger_parcel_packed = "parcel packed" in triggers
    row.trigger_dispatched = "dispatched" in triggers
    row.trigger_in_transit = "in transit" in triggers
    row.trigger_reached_destination = "reached destination hub" in triggers
    row.trigger_delivered = "delivered" in triggers
    row.template_body = str(payload.get("templateBody") or row.template_body).strip()
    row.updated_at = utcnow()
    db.commit()
    db.refresh(row)
    user_map = {u.id: u for u in db.query(User).all()}
    branch_map = {b.id: b for b in db.query(Branch).all()}
    return {"template": serialize_message(row, user_map, branch_map)}


# ==================== PARCELS & REAL-TIME QR TRACKING ====================


@app.get("/api/v1/parcels")
def list_parcels(
    request: Request,
    me: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    all_parcels = db.query(Parcel).order_by(desc(Parcel.created_at)).all()
    user_map = {u.id: u for u in db.query(User).all()}
    if me.role == "manager":
        scoped = [
            p
            for p in all_parcels
            if p.manager_id == me.id or (me.branch_id is not None and p.branch_id == me.branch_id)
        ]
    elif me.role == "collector":
        scoped = [p for p in all_parcels if p.collector_id == me.id]
    else:
        scoped = all_parcels

    return {
        "parcels": [
            serialize_parcel(
                p,
                list(p.events),
                user_map,
                resolve_live_tracking_url(p.qr_token, p.tracking_url, request),
            )
            for p in scoped
        ]
    }


@app.post("/api/v1/parcels", status_code=201)
async def create_parcel(
    request: Request,
    payload: dict[str, Any],
    me: User = Depends(require_roles("admin", "manager")),
    db: Session = Depends(get_db),
):
    sender_name = str(payload.get("senderName") or "").strip()
    receiver_name = str(payload.get("receiverName") or "").strip()
    receiver_mobile = str(payload.get("receiverMobile") or "").strip()
    if not sender_name or not receiver_name or not receiver_mobile:
        raise HTTPException(status_code=400, detail="Sender and receiver details are required.")

    pricing = db.query(PricingConfig).first() or PricingConfig()
    wt = max(0.5, float(payload.get("weightKg") or 1.0))
    if wt > float(pricing.max_weight_kg):
        raise HTTPException(
            status_code=400,
            detail=f"Parcel weight exceeds Admin limit of {pricing.max_weight_kg} kg.",
        )

    raw_cat = str(payload.get("category") or "").strip().lower()
    if "small" in raw_cat:
        cat = "Small"
    elif "large" in raw_cat:
        cat = "Large"
    else:
        cat = "Medium"
    rate = pricing.small_rate if cat == "Small" else (pricing.large_rate if cat == "Large" else pricing.medium_rate)
    base_charge = max(pricing.min_charge, int(round(wt * rate)))
    entry_type = "Shop Collection" if "shop" in str(payload.get("entryType") or "").lower() else "Office Entry"
    add_charge = pricing.handling_charge if entry_type == "Shop Collection" else 0
    total_charge = base_charge + add_charge

    branch_id = int(payload["branchId"]) if payload.get("branchId") else me.branch_id
    branch = db.query(Branch).filter(Branch.id == branch_id).first() if branch_id else db.query(Branch).first()
    if branch and not branch_id:
        branch_id = branch.id
    shop_id = int(payload["shopId"]) if payload.get("shopId") else None
    if shop_id is not None:
        shop = db.query(Shop).filter(Shop.id == shop_id).first()
        if not shop:
            raise HTTPException(status_code=404, detail="Selected shop not found.")
        if (
            me.role == "manager"
            and shop.manager_id != me.id
            and not (shop.manager_id is None and me.branch_id is not None and shop.branch_id == me.branch_id)
        ):
            raise HTTPException(status_code=403, detail="Selected shop is not assigned to you.")
    collector_id = int(payload["collectorId"]) if payload.get("collectorId") else None
    if collector_id is not None:
        collector = db.query(User).filter(User.id == collector_id, User.role == "collector").first()
        if not collector:
            raise HTTPException(status_code=400, detail="Assigned collector not found.")

    prefix = branch.code if branch else "SVK_SPT"
    l_cm, w_cm, h_cm = parse_dimensions(payload.get("dimensionsCm"))
    origin = get_request_origin(request)

    parcel = None
    tracking_id = ""
    tracking_url = ""
    for _ in range(5):
        seq = str(100106 + secrets.randbelow(899000))[-6:]
        tracking_id = f"#{prefix}_{seq}"
        parcel_code = f"PRC-{1000 + secrets.randbelow(9000)}"
        qr_token = generate_qr_token()
        tracking_url = build_tracking_url(qr_token, origin)
        candidate = Parcel(
            tracking_id=tracking_id,
            parcel_code=parcel_code,
            entry_type=entry_type,
            branch_id=branch_id,
            shop_id=shop_id,
            shop_name=str(payload.get("sourceName") or payload.get("shopName") or sender_name).strip(),
            sender_name=sender_name,
            sender_mobile=str(payload.get("senderMobile") or "").strip(),
            sender_address=str(payload.get("senderAddress") or "").strip(),
            receiver_name=receiver_name,
            receiver_mobile=receiver_mobile,
            destination_type=(
                "Within Chennai"
                if str(payload.get("destinationType") or "").lower() == "chennai"
                else "Outside Chennai (Select Hub)"
            ),
            hub_id=int(payload["hubId"]) if payload.get("hubId") else None,
            destination_name=str(payload.get("destinationName") or "Madurai Point Hub").strip(),
            destination_address=str(payload.get("destinationAddress") or "").strip(),
            product_type=str(payload.get("productType") or "Crackers Box").strip(),
            description=str(payload.get("description") or "Standard Parcel").strip(),
            category=cat,
            quantity=max(1, int(payload.get("quantity") or 1)),
            weight_kg=round(wt, 2),
            length_cm=l_cm,
            width_cm=w_cm,
            height_cm=h_cm,
            rate_per_kg=rate,
            base_charge=base_charge,
            additional_charge=add_charge,
            total_charge=total_charge,
            status="Assigned" if collector_id else "Order Placed",
            manager_id=me.id,
            collector_id=collector_id,
            qr_ready=True,
            qr_token=qr_token,
            tracking_url=tracking_url,
        )
        db.add(candidate)
        try:
            db.flush()
            parcel = candidate
            break
        except IntegrityError:
            db.rollback()
    if parcel is None:
        raise HTTPException(status_code=503, detail="Unable to allocate unique parcel tracking ID.")

    ev = ParcelEvent(
        parcel_id=parcel.id,
        stage=parcel.status,
        description="Order Placed & Unique Tracking QR Generated by Manager",
        location=branch.name if branch else "Sivakasi Branch",
        actor_name=me.name,
        actor_role=me.role,
        scanned_url=tracking_url,
        scan_method="QR Generated",
    )
    db.add(ev)

    notifs = [
        Notification(
            role="admin",
            type="parcel",
            title="New parcel registered",
            body=f"{tracking_id} · Mgr: {me.name}",
        ),
        Notification(
            role="manager",
            user_id=me.id,
            type="qr",
            title="Order placed & QR ready",
            body=f"{tracking_id} · {parcel.shop_name}",
        ),
    ]
    if collector_id:
        notifs.append(
            Notification(
                role="collector",
                user_id=collector_id,
                type="qr",
                title="New parcel assigned to you",
                body=f"{tracking_id} · {parcel.shop_name} → {parcel.destination_name}",
            )
        )
    db.add_all(notifs)
    db.commit()
    db.refresh(parcel)

    await ws_hub.broadcast(
        "parcel:created",
        {
            "parcelId": parcel.id,
            "trackingId": parcel.tracking_id,
            "parcelCode": parcel.parcel_code,
            "status": parcel.status,
            "qrToken": parcel.qr_token,
            "trackingUrl": parcel.tracking_url,
            "actorName": me.name,
        },
        parcel.branch_id,
        parcel.manager_id,
        parcel.collector_id,
        parcel.qr_token,
    )

    user_map = {u.id: u for u in db.query(User).all()}
    return {"parcel": serialize_parcel(parcel, [ev], user_map, tracking_url)}


@app.post("/api/v1/parcels/verify-qr")
def verify_qr(
    request: Request,
    body: VerifyQrBody,
    me: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    raw = (body.qrPayload or body.scannedData or "").strip()
    if not raw:
        raise HTTPException(status_code=400, detail="Please scan a QR code or enter a Tracking ID.")

    parsed = extract_qr_lookup(raw)
    parcel: Parcel | None = None
    if parsed.qr_token:
        parcel = db.query(Parcel).filter(Parcel.qr_token == parsed.qr_token).first()
    if not parcel and parsed.parcel_code:
        parcel = db.query(Parcel).filter(func.upper(Parcel.parcel_code) == parsed.parcel_code.upper()).first()
    if not parcel and parsed.tracking_id:
        parcel = db.query(Parcel).filter(func.upper(Parcel.tracking_id) == parsed.tracking_id.upper()).first()

    if not parcel:
        raise HTTPException(status_code=404, detail=f'Invalid QR / Tracking ID "{raw}" — parcel not found.')

    if me.role == "collector" and parcel.collector_id != me.id:
        raise HTTPException(
            status_code=403,
            detail="Unauthorized scan: parcel is assigned to another collector.",
        )
    if (
        me.role == "manager"
        and parcel.manager_id != me.id
        and (me.branch_id is None or parcel.branch_id != me.branch_id)
    ):
        raise HTTPException(
            status_code=403,
            detail=f"Unauthorized scan: parcel {parcel.tracking_id} belongs to another branch.",
        )
    if "deliver" in (parcel.status or "").lower():
        raise HTTPException(
            status_code=409,
            detail="Duplicate scan blocked: parcel is already Delivered.",
        )

    user_map = {u.id: u for u in db.query(User).all()}
    live_url = resolve_live_tracking_url(parcel.qr_token, parcel.tracking_url, request)
    return {
        "verified": True,
        "detected_url": live_url,
        "qr_token": parcel.qr_token,
        "suggested_next_stage": suggest_next_stage(parcel.status),
        "parcel": serialize_parcel(parcel, list(parcel.events), user_map, live_url),
    }


@app.post("/api/v1/parcels/{parcel_id}/scan")
async def scan_parcel(
    parcel_id: int,
    request: Request,
    body: ScanParcelBody,
    me: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    raw_status = (body.status or body.stage or "").strip()
    if not raw_status:
        raise HTTPException(status_code=400, detail="Operational stage/status is required.")

    parcel = db.query(Parcel).filter(Parcel.id == parcel_id).first()
    if not parcel:
        raise HTTPException(status_code=404, detail="Parcel not found.")

    if me.role == "collector" and parcel.collector_id != me.id:
        raise HTTPException(
            status_code=403,
            detail="Unauthorized scan: parcel is assigned to another collector.",
        )
    if (
        me.role == "manager"
        and parcel.manager_id != me.id
        and (me.branch_id is None or parcel.branch_id != me.branch_id)
    ):
        raise HTTPException(
            status_code=403,
            detail="Unauthorized scan: parcel belongs to another branch.",
        )

    raw_qr = (body.qrPayload or body.scannedUrl or "").strip()
    if raw_qr:
        parsed_qr = extract_qr_lookup(raw_qr)
        if parsed_qr.qr_token and parcel.qr_token and parsed_qr.qr_token != parcel.qr_token:
            raise HTTPException(status_code=400, detail="Scanned QR URL token does not match this parcel.")

    new_status, timeline_stage = normalize_scan_stage(raw_status)
    if "deliver" in (parcel.status or "").lower():
        raise HTTPException(status_code=409, detail="Duplicate scan blocked: parcel is already Delivered.")
    if (parcel.status or "").lower() == new_status.lower():
        raise HTTPException(status_code=409, detail=f"Duplicate scan blocked: parcel is already {new_status}.")

    scan_location = (body.location or "Sivakasi Collection Point").strip()
    live_url = resolve_live_tracking_url(parcel.qr_token, parcel.tracking_url, request)
    scanned_url = raw_qr if re.match(r"^https?://", raw_qr, re.IGNORECASE) else live_url
    scan_method = "QR Tracking URL Scan" if "/track/" in raw_qr else "Mobile QR Scan"

    parcel.status = new_status
    parcel.tracking_url = live_url
    parcel.updated_at = utcnow()

    ev = ParcelEvent(
        parcel_id=parcel.id,
        stage=timeline_stage,
        description=f"{timeline_stage} via {scan_method}",
        location=scan_location,
        actor_name=me.name,
        actor_role=me.role,
        scanned_url=scanned_url,
        scan_method=scan_method,
    )
    db.add(ev)

    db.add_all(
        [
            Notification(
                role="admin",
                type="message" if new_status == "Delivered" else "dispatch",
                title="Delivered by Collector" if new_status == "Delivered" else f"Parcel {new_status}",
                body=f"{parcel.tracking_id} · {me.name}",
            ),
            Notification(
                role="manager",
                user_id=parcel.manager_id,
                type="dispatch",
                title=f"Collector updated parcel to {new_status}",
                body=f"{me.name} scanned {parcel.tracking_id} at {scan_location}",
            ),
        ]
    )
    db.commit()
    db.refresh(parcel)

    await ws_hub.broadcast(
        "parcel:scanned",
        {
            "parcelId": parcel.id,
            "trackingId": parcel.tracking_id,
            "parcelCode": parcel.parcel_code,
            "status": parcel.status,
            "stage": timeline_stage,
            "location": scan_location,
            "actorName": me.name,
            "actorRole": me.role,
            "scanMethod": scan_method,
            "scannedUrl": scanned_url,
            "qrToken": parcel.qr_token,
        },
        parcel.branch_id,
        parcel.manager_id,
        parcel.collector_id,
        parcel.qr_token,
    )

    user_map = {u.id: u for u in db.query(User).all()}
    return {"parcel": serialize_parcel(parcel, list(parcel.events), user_map, live_url)}


# ==================== PUBLIC LIVE TRACKING URL ====================


@app.get("/api/v1/public/track/{token}")
def public_track_json(token: str, request: Request, db: Session = Depends(get_db)):
    clean = token.strip()
    if not QR_TOKEN_RE.match(clean):
        raise HTTPException(status_code=400, detail="Invalid tracking URL token.")
    parcel = db.query(Parcel).filter(Parcel.qr_token == clean).first()
    if not parcel:
        raise HTTPException(status_code=404, detail="Parcel not found for this tracking URL.")
    user_map = {u.id: u for u in db.query(User).all()}
    live_url = resolve_live_tracking_url(parcel.qr_token, parcel.tracking_url, request)
    return {"parcel": serialize_parcel(parcel, list(parcel.events), user_map, live_url)}


@app.get("/track/{token}", response_class=HTMLResponse)
def public_track_page(token: str, db: Session = Depends(get_db)):
    clean = token.strip()
    if not QR_TOKEN_RE.match(clean):
        raise HTTPException(status_code=400, detail="Invalid tracking URL token.")
    parcel = db.query(Parcel).filter(Parcel.qr_token == clean).first()
    if not parcel:
        raise HTTPException(status_code=404, detail="Parcel not found for this tracking URL.")

    events_html = "".join(
        f"<li><strong>{html.escape(ev.stage)}</strong> — {html.escape(ev.location)} "
        f"<small>({html.escape(fmt_ts(ev.created_at))} · {html.escape(ev.actor_name)})</small></li>"
        for ev in sorted(parcel.events, key=lambda e: e.created_at, reverse=True)
    )
    page = f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Track {html.escape(parcel.tracking_id)} — Peramman Parcel Service</title>
  <style>
    body {{ font-family: system-ui, sans-serif; background: #F9FBFF; color: #00194F; margin: 0; padding: 24px; }}
    .card {{ max-width: 520px; margin: 0 auto; background: #fff; border: 1px solid #E2E8F0; border-radius: 16px; padding: 24px; }}
    .badge {{ display: inline-block; padding: 4px 12px; border-radius: 999px; background: #EBF2FF; color: #0043AA; font-weight: 600; }}
    ul {{ padding-left: 18px; line-height: 1.7; }}
  </style>
</head>
<body>
  <div class="card">
    <h2>Peramman Parcel Tracking</h2>
    <p><strong>Tracking ID:</strong> {html.escape(parcel.tracking_id)} ({html.escape(parcel.parcel_code)})</p>
    <p><strong>Status:</strong> <span class="badge">{html.escape(parcel.status)}</span></p>
    <p><strong>From:</strong> {html.escape(parcel.shop_name)} &rarr; <strong>To:</strong> {html.escape(parcel.destination_name)}</p>
    <h3>QR Scan Timeline</h3>
    <ul>{events_html}</ul>
  </div>
</body>
</html>"""
    return HTMLResponse(content=page)


# ==================== NOTIFICATIONS ====================


@app.get("/api/v1/notifications")
def list_notifications(me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    rows = (
        db.query(Notification)
        .filter(Notification.role == me.role)
        .order_by(desc(Notification.created_at))
        .all()
    )
    filtered = [n for n in rows if n.user_id is None or n.user_id == me.id]
    return {"notifications": [serialize_notification(n) for n in filtered]}


@app.delete("/api/v1/notifications")
def clear_notifications(me: User = Depends(get_current_user), db: Session = Depends(get_db)):
    db.query(Notification).filter(Notification.role == me.role).delete()
    db.commit()
    return {"cleared": True}


# ==================== REAL-TIME WEBSOCKET ENDPOINT ====================


@app.websocket("/ws/tracking")
async def tracking_websocket(websocket: WebSocket):
    token = (websocket.query_params.get("token") or "").strip()
    track_token = (websocket.query_params.get("trackToken") or "").strip()
    user: User | None = None
    verified_track_token: str | None = None

    # Release the DB session immediately after handshake auth instead of holding a pool connection while idle.
    db = SessionLocal()
    try:
        if token:
            user = resolve_user_from_token(token, db)
            if user is not None:
                db.expunge(user)
        elif track_token and QR_TOKEN_RE.match(track_token):
            exists = db.query(Parcel.id).filter(Parcel.qr_token == track_token).first()
            if exists:
                verified_track_token = track_token
    finally:
        db.close()

    meta: dict[str, Any] | None = None
    try:
        if user is not None:
            meta = await ws_hub.connect(websocket, user=user)
        elif verified_track_token is not None:
            meta = await ws_hub.connect(websocket, track_token=verified_track_token)
        else:
            await websocket.close(code=4401 if not track_token else 4404)
            return

        while True:
            await websocket.receive_text()
    except WebSocketDisconnect:
        pass
    finally:
        if meta:
            ws_hub.disconnect(meta)


_FLUTTER_WEB_DIR = os.path.abspath(os.path.join(_BACKEND_DIR, "..", "build", "web"))
if os.path.isfile(os.path.join(_FLUTTER_WEB_DIR, "index.html")):
    app.mount("/", StaticFiles(directory=_FLUTTER_WEB_DIR, html=True), name="flutter_web")
else:

    @app.get("/")
    def service_root():
        return {
            "service": "Peramman Parcel Service API",
            "status": "ok",
            "health": "/api/v1/health",
        }


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        "main:app",
        host="0.0.0.0",
        port=int(os.getenv("PORT", "8080")),
    )
