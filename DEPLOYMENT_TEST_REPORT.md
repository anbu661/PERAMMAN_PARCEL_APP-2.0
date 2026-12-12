# Deployment & Verification Test Report — Peramman Parcel Service

**Date:** 2026-12-12  
**Tested After Final Edits:** Yes

---

## 1. Local Backend + Render-Mode Isolated E2E Verification

Executed against an isolated test SQLite database with Render-style environment configuration (`PORT=18081`, `APP_BASE_URL=https://peramman-parcel-api.onrender.com`, `CORS_ORIGINS=https://peramman-web.onrender.com`, Uvicorn listening on `0.0.0.0:18081`):

| Check | Result | Notes |
|---|---|---|
| Schema bootstrap (`Base.metadata.create_all`) | **PASS** | Created all 10 ORM tables (`models.py`) |
| `GET /api/v1/health` | **PASS** | `200 OK`, `{"status": "ok", "api": "v1", "qrTracking": "enabled"}` |
| `GET /` | **PASS** | `200 OK` |
| `OPTIONS /api/v1/health` (CORS preflight) | **PASS** | `Access-Control-Allow-Origin` returned for allowlisted origin |
| Unauthenticated `GET /api/v1/parcels` | **PASS** | Rejected with `401 Unauthorized` |
| `POST /api/v1/auth/login` (Admin, Manager, Collector) | **PASS** | All 3 roles authenticated and received tokens |
| RBAC on `POST /api/v1/branches` | **PASS** | Manager and Collector blocked with `403 Forbidden` |
| Admin branch & shop creation + Manager shop scoping | **PASS** | Manager only sees own/branch-unassigned shops |
| `POST /api/v1/parcels` with Flutter category `"Small (₹40/kg)"` | **PASS** | `201 Created`, classified `"Small"`, `base_charge = 120.0` (`3 kg * 40`), tracking URL `https://peramman-parcel-api.onrender.com/track/pps_...` |
| Cross-manager/branch `shopId` tamper guard | **PASS** | Rejected with `403 Forbidden` |
| `POST /api/v1/parcels/verify-qr` using HTTPS tracking URL | **PASS** | `200 OK`, `verified: true` |
| `POST /api/v1/parcels/{id}/scan` (`Collected` -> `Delivered` -> duplicate block) | **PASS** | Transitions persisted; duplicate scan blocked with `409 Conflict` |
| `GET /api/v1/public/track/{token}` & `GET /track/{token}` | **PASS** | Returned JSON and HTML live tracking page |

---

## 2. Live Local FastAPI + Live Supabase PostgreSQL (Read-Only Checks)

Executed against local Uvicorn (`0.0.0.0:8080`) connected to the live Supabase PostgreSQL instance (`db.llarhagjvpdhwrzqkegk.supabase.co:5432`) via `backend/.env`:

| Check | Result | Notes |
|---|---|---|
| `GET /api/v1/health` | **PASS** | `200 OK`, `database: "supabase-postgresql"`, `supabaseAuth: true`, `qrTracking: "enabled"` |
| `POST /api/v1/auth/resolve-login` (Admin, Manager, Collector) | **PASS** | Resolved `admin@peramman.com`, `karthik@peramman.com`, and `aravind@peramman.com` |
| `GET /api/v1/parcels` without Bearer token | **PASS** | `401 Unauthorized` |
| `POST /api/v1/auth/login` with invalid password | **PASS** | `401 Unauthorized` |
| `GET /api/v1/public/track/{token}` (existing parcel `#SVK_SPT_000105`) | **PASS** | `200 OK` |
| `GET /track/{token}` (existing parcel `#SVK_SPT_000105`) | **PASS** | `200 OK` HTML |
| `WS /ws/tracking?trackToken={token}` | **PASS** | Handshake succeeded (`{"type": "connected", ...}`) and DB session released prior to idle loop |
| DNS family check on `db.llarhagjvpdhwrzqkegk.supabase.co:5432` | **VERIFIED** | Returned `AF_INET6` only (proving Render requires Supabase Pooler IPv4 URI) |
| Supabase RLS & `anon`/`authenticated`/`PUBLIC` grants inspection | **VERIFIED** | All 10 tables have `rls = true` and `0` public/anon/auth grants |

---

## 3. Flutter Application Tests

Command: `flutter test` in `peramman_parcel_app/` (executed during verification; see below for post-final-edit re-run):
- **7 / 7 tests passed** (`test/app_workflow_test.dart`), covering Splash/Login/Admin Dashboard, Manager Dashboard, Collector QR verification & guard workflow, Manager shop isolation, Office Entry 4-step registration, Admin Branches edit/delete/wizard, and Supabase Auth JWT + RBAC session handling.

---

## 4. Not Yet Executed (Awaiting Your Confirmation / Next Steps)

1. **Production DB Migration (`003_integrity_and_performance_indexes.sql`):** Not executed automatically on Supabase (waiting for your confirmation per Step 9).
2. **Live Render Deployment:** Not deployed automatically (waiting for your confirmation and Render Dashboard setup).
3. **Production Flutter APK Rebuild Against Render URL:** Pending Step 10 after you provide the live `https://<your-service>.onrender.com` URL.
