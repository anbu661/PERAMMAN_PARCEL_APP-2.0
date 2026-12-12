# Backend Audit Report — Peramman Parcel Service

**Date:** 2026-12-12  
**Repository Root:** `peramman_parcel_app/`  
**Backend Directory:** `peramman_parcel_app/backend/`

---

## 1. Architecture & Entry Point

- **Framework:** FastAPI (`fastapi>=0.115.0`, installed `0.167.0`) running on Uvicorn (`uvicorn[standard]>=0.32.0`, installed `0.56.0`).
- **Python Runtime:** Tested on **Python 3.12.10** (pinned via `backend/.python-version`).
- **Real Entry Point:** `peramman_parcel_app/backend/main.py`
- **FastAPI Instance:** `app = FastAPI(title="Peramman Parcel Service API", version="1.0.0", lifespan=lifespan)`
- **Render Import Path (with Root Directory = `backend`):** `main:app`
- **Application Initialization (`lifespan`):**
  - Opens a SQLAlchemy session (`SessionLocal()`), executes `seed_initial_data(db)` only if the `branches` table has zero rows, and closes the session in `finally`.
  - Instantiates `ws_hub = TrackingConnectionManager()` in memory for WebSocket real-time parcel tracking updates.
  - Conditionally mounts `../build/web` at `/` using `StaticFiles` if `build/web/index.html` exists; otherwise serves a lightweight JSON root response (`GET /`).

---

## 2. Backend Files Inventory

| File | Purpose |
|---|---|
| `backend/main.py` | FastAPI app, REST endpoints (`/api/v1/*`), public tracking (`/track/{token}`), WebSocket hub (`/ws/tracking`), serializers, initial seeding |
| `backend/database.py` | SQLAlchemy engine builder (`DATABASE_URL` or `SUPABASE_DB_*`), SSL enforcement, pool configuration, `SessionLocal`, `get_db()` |
| `backend/models.py` | SQLAlchemy 2.0 ORM definitions for all 10 PostgreSQL tables |
| `backend/security.py` | Password hashing (`scrypt` / `pbkdf2`), HMAC session token fallback, Supabase GoTrue JWT verification (JWKS + HS256 fallback), `get_current_user`, `require_roles`, Supabase Admin API sync |
| `backend/qr_service.py` | Cryptographic QR token generation (`pps_<token>`), tracking URL origin resolution, QR payload parsing (`https://.../track/<token>`, `/track/<token>`, `pps_...`, `PPS|...`, `#SVK_...`, `PRC-...`), status normalization |
| `backend/migrate.py` | Bootstrap helper (`Base.metadata.create_all`) for a fresh empty `public` schema |
| `backend/requirements.txt` | Python dependencies |
| `backend/.python-version` | Pins `3.12.10` for Render |
| `backend/.env.example` | Environment variable template (sanitized) |
| `backend/.env` | Local environment config (gitignored; never commit) |

---

## 3. API Endpoints Inventory

### Health & Service Info
- `GET /` — Serves Flutter Web (`build/web`) if built, otherwise JSON service status `{service, status, health}`
- `GET /api/v1/health` — Runs `SELECT 1` against PostgreSQL (`503` if DB unreachable; `200` with `database`, `supabaseAuth`, `qrTracking`)

### Authentication & Profile
- `POST /api/v1/auth/resolve-login` — Public login lookup (`loginId` + `role` -> `{email}`) for Supabase email/password sign-in
- `POST /api/v1/auth/login` — Legacy/fallback login returning HMAC session token + serialized `user`
- `POST /api/v1/auth/claim-password` — First-time password setup (`password_hash` + optional Supabase Auth sync)
- `GET /api/v1/profile` — Authenticated user profile
- `PUT /api/v1/profile` — Update authenticated user profile (`name` admin-only, `email`, `phone`)
- `POST /api/v1/auth/change-password` — Change password (`password_hash` + Supabase Auth sync)
- `POST /api/v1/auth/forgot-password` — Generates 6-digit OTP (`password_resets`)
- `POST /api/v1/auth/reset-password` — Verifies OTP and resets password

### Branches (Admin-protected mutations)
- `GET /api/v1/branches` — Authenticated list of branches
- `POST /api/v1/branches` — Admin create branch (`409` on duplicate code)
- `PUT /api/v1/branches/{branch_id}` — Admin update branch (`409` on duplicate code)
- `PATCH /api/v1/branches/{branch_id}/status` — Admin toggle Active/Inactive
- `DELETE /api/v1/branches/{branch_id}` — Admin dependency-safe delete (`409` if users, shops, or non-delivered parcels exist)
- `POST /api/v1/branches/{branch_id}/assign-shops` — Admin bulk assign shops to branch and branch manager

### Users (Admin-protected mutations, role-scoped reads)
- `GET /api/v1/users` — Role-scoped user listing (Admin: all; Manager: self + own/branch collectors; Collector: self + parent manager)
- `POST /api/v1/users` — Admin create Manager or Collector (+ Supabase Auth provisioning when `SUPABASE_SECRET_KEY` is set)
- `PUT /api/v1/users/{user_id}` — Admin update user
- `PATCH /api/v1/users/{user_id}/status` — Admin toggle Active/Inactive (inactive users rejected immediately by `resolve_user_from_token`)
- `DELETE /api/v1/users/{user_id}` — Admin delete user (cannot delete self)

### Shops, Hubs & Receivers
- `GET /api/v1/shops` — Role-scoped shop listing (Manager sees only assigned shops / unassigned branch shops)
- `POST /api/v1/shops` — Admin create shop (`409` on duplicate code)
- `PUT /api/v1/shops/{shop_id}` — Admin update shop
- `DELETE /api/v1/shops/{shop_id}` — Admin delete shop
- `GET /api/v1/hubs` — Authenticated list of destination hubs
- `POST /api/v1/hubs` — Admin create hub
- `PATCH /api/v1/hubs/{hub_id}/status` — Admin toggle Active/Inactive
- `GET /api/v1/receivers` — Authenticated deduplicated receiver history derived from `parcels`

### Pricing & Message Templates
- `GET /api/v1/pricing` — Authenticated pricing rules
- `PUT /api/v1/pricing` — Admin update pricing rules
- `GET /api/v1/messages` — Authenticated SMS/WhatsApp template configs
- `PUT /api/v1/messages` — Admin update template config

### Parcels, QR Tracking & Notifications
- `GET /api/v1/parcels` — Role-scoped parcels with ordered `parcel_events`
- `POST /api/v1/parcels` — Admin/Manager register parcel, calculate charges, generate `tracking_id`, `parcel_code`, `qr_token`, `tracking_url`, initial `parcel_events`, notifications, and WebSocket broadcast
- `POST /api/v1/parcels/verify-qr` — Verify scanned tracking URL / QR token / tracking ID / parcel code with role ownership checks and duplicate-delivered guard
- `POST /api/v1/parcels/{parcel_id}/scan` — Update parcel status via QR scan, write `parcel_events`, create notifications, broadcast via WebSocket
- `GET /api/v1/public/track/{token}` — Public JSON live tracking lookup by `qr_token`
- `GET /track/{token}` — Public HTML tracking page
- `GET /api/v1/notifications` — Role/user-scoped notifications
- `DELETE /api/v1/notifications` — Clear notifications for current role
- `WS /ws/tracking` — Authenticated (`?token=...`) or public (`?trackToken=...`) real-time tracking WebSocket

---

## 4. Security, ORM, CORS & File Storage Audit

- **ORM & Database Config (`backend/database.py`):**
  - Uses SQLAlchemy 2.0 + `psycopg2-binary`.
  - Reads `DATABASE_URL` or builds a PostgreSQL URL from `SUPABASE_DB_HOST`, `SUPABASE_DB_PORT`, `SUPABASE_DB_NAME`, `SUPABASE_DB_USER`, `SUPABASE_DB_PASSWORD` (URL-encoded via `urllib.parse.quote_plus`).
  - Automatically normalizes `postgres://` / `postgresql://` -> `postgresql+psycopg2://` and appends `sslmode=require` for Supabase hosts.
  - Automatically uses `NullPool` on port `6543` (Supabase Transaction Pooler) and `pool_pre_ping=True`, `pool_recycle=300`, `pool_size=5`, `max_overflow=5` on session connections, with `connect_timeout=10`.
- **Authentication & Authorization (`backend/security.py`):**
  - Primary mode: Verifies Supabase GoTrue 3-segment JWTs via `SUPABASE_JWKS_URL` (`ES256`, `RS256`, `EdDSA`) or `SUPABASE_JWT_SECRET` (`HS256`), validates `audience` and `issuer`, and resolves active `User` rows from PostgreSQL (`users.supabase_auth_id` or case-insensitive email match).
  - Fallback mode: Verifies 2-segment HMAC-SHA256 session tokens signed with `SESSION_SECRET`.
  - Passwords hashed with `hashlib.scrypt` (`n=16384, r=8, p=1, dklen=64`) with PBKDF2-SHA256 fallback (`210,000` iterations).
- **CORS (`backend/main.py`):**
  - Allowlisted origins from `CORS_ORIGINS` (comma-separated) + `APP_BASE_URL`, plus regex `^http://(localhost|127\.0\.0\.1)(:\d{1,5})?$`. `allow_credentials=False` (Bearer token auth).
- **File Uploads / Local Storage:**
  - No file upload endpoints or persistent local disk storage exist. Compatible with Render's ephemeral filesystem.
- **Background Jobs:**
  - None. Only async WebSocket broadcast inside `create_parcel` and `scan_parcel`.

---

## 5. Issues Identified During Audit & Fixes Applied

1. **CRITICAL — Render IPv4 vs Supabase Direct DB Host (IPv6-only DNS):**
   - **Finding:** `socket.getaddrinfo("db.llarhagjvpdhwrzqkegk.supabase.co", 5432)` returned **only IPv6 (`AF_INET6`)**. Standard Render web services use IPv4 egress, so direct connection fails on Render.
   - **Action:** Documented and updated `backend/.env.example` to instruct using Supabase's IPv4-compatible **Session Pooler (`port 5432`)** or **Transaction Pooler (`port 6543`)** `DATABASE_URL` in Render, and bounded SQLAlchemy pool size (`pool_size=5, max_overflow=5, connect_timeout=10`) in `backend/database.py`.
2. **CRITICAL — Database Password Exposed in `backend/.env.example`:**
   - **Finding:** `backend/.env.example` (tracked in git) contained a real `SUPABASE_DB_PASSWORD` value.
   - **Action:** Replaced it immediately with `REPLACE_WITH_SUPABASE_DB_PASSWORD`. *(Recommend rotating the database password in Supabase Dashboard if this repo was pushed to GitHub.)*
3. **WebSocket DB Connection Leak (`backend/main.py`):**
   - **Finding:** `/ws/tracking` held an open SQLAlchemy `SessionLocal()` connection checked out for the entire idle lifetime of every connected WebSocket client.
   - **Action:** Refactored `tracking_websocket` to close `db` immediately after authenticating/verifying the token, before entering `await websocket.receive_text()`.
4. **Parcel Category Pricing Mismatch (`backend/main.py` vs Flutter `ManagerRegistrationScreen`):**
   - **Finding:** Flutter sends `category` formatted as `"Small (₹40/kg)"` / `"Large (₹75/kg)"`, whereas `create_parcel` checked exact equality `in ("Small", "Large")` and defaulted everything else to `"Medium"`.
   - **Action:** Normalized `category` in `create_parcel` (`"small"` / `"large"` substring match) so `Small`, `Medium`, and `Large` rates compute accurately without modifying Flutter.
5. **Manager Shop Scoping & `create_parcel` Ownership / Collision Guards (`backend/main.py`):**
   - **Finding:** `list_shops` exposed all shops in a branch to any manager in that branch; `create_parcel` did not validate `shopId` ownership or `collectorId` existence or retry random `tracking_id`/`parcel_code` collisions; `create_shop` lacked `IntegrityError` handling for duplicate codes.
   - **Action:** Added manager shop scoping (`s.manager_id == me.id` or unassigned branch shop), `shopId`/`collectorId` checks, 5-attempt `IntegrityError` retry loop for tracking/parcel code allocation, and HTTP `409` handling in `create_shop`.
6. **Production Logging, Root Route & Dotenv Path (`backend/main.py`):**
   - **Finding:** Missing structured logging and global exception handler; `load_dotenv()` relied on CWD; `GET /` returned 404 when `build/web` is absent (as on Render).
   - **Action:** Added structured `logging`, a safe global 500 handler (never logs request bodies or credentials), explicit `load_dotenv(os.path.join(_BACKEND_DIR, ".env"))`, and JSON `GET /` service info fallback when Flutter Web build is absent.
7. **Observed Security Note (Preserved for Existing Client Compatibility):**
   - `POST /api/v1/auth/forgot-password` returns `verificationCode` in the JSON response (legacy behavior). If public self-service password reset is enabled in production, deliver the OTP via SMS/email instead of returning it in the HTTP response.
