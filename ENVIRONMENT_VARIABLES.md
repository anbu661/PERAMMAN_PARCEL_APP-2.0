# Environment Variables Reference — Peramman Parcel Service

Only variables actually read by `backend/` and the Flutter frontend are listed below. **No secrets or real passwords are stored in this document.**

---

## 1. Backend Environment Variables (`peramman_parcel_app/backend/`)

### Database Connection (`backend/database.py`)

| Variable | Required? | Secret? | Local Example | Render Production Value |
|---|---|---|---|---|
| `DATABASE_URL` | Yes (or `SUPABASE_DB_*`) | **YES** | Leave blank if using `SUPABASE_DB_*` | `postgresql://postgres.<ref>:<URL_ENCODED_PW>@aws-0-<region>.pooler.supabase.com:5432/postgres?sslmode=require` |
| `SUPABASE_DB_HOST` | Fallback if `DATABASE_URL` empty | No | `db.<project-ref>.supabase.co` | `aws-0-<region>.pooler.supabase.com` |
| `SUPABASE_DB_PORT` | Fallback if `DATABASE_URL` empty | No | `5432` | `5432` (Session Pooler) or `6543` (Transaction Pooler) |
| `SUPABASE_DB_NAME` | Fallback if `DATABASE_URL` empty | No | `postgres` | `postgres` |
| `SUPABASE_DB_USER` | Fallback if `DATABASE_URL` empty | No | `postgres` | `postgres.<project-ref>` (for pooler) |
| `SUPABASE_DB_PASSWORD` | Fallback if `DATABASE_URL` empty | **YES** | `<set in backend/.env>` | `<set in Render Dashboard>` |

### Supabase Auth & JWT Verification (`backend/security.py`, `backend/main.py`)

| Variable | Required? | Secret? | Description |
|---|---|---|---|
| `SUPABASE_URL` | Yes | No | Supabase project base URL (`https://<project-ref>.supabase.co`) |
| `SUPABASE_JWKS_URL` | Recommended | No | `https://<project-ref>.supabase.co/auth/v1/.well-known/jwks.json` |
| `SUPABASE_JWT_AUD` | Optional (default `authenticated`) | No | Expected JWT `aud` claim |
| `SUPABASE_JWT_SECRET` | Optional (HS256 fallback) | **YES** | Only needed if verifying legacy HS256 JWTs instead of JWKS |
| `SUPABASE_SECRET_KEY` | Recommended for Admin user provisioning | **YES** | Supabase Secret/Service key (`sb_secret_...`) used server-side by `sync_supabase_auth_user()` — **never put in Flutter** |

### FastAPI Server, CORS & Auth Fallback (`backend/main.py`, `backend/security.py`, `backend/qr_service.py`)

| Variable | Required? | Secret? | Local Value | Render Production Value |
|---|---|---|---|---|
| `PORT` | Auto-set by Render | No | `8080` | Injected automatically by Render |
| `SESSION_SECRET` | Yes | **YES** | Random 64-hex string | Random 64-hex string |
| `APP_BASE_URL` | Yes | No | `http://localhost:8080` | `https://<your-render-service>.onrender.com` |
| `CORS_ORIGINS` | Optional (for Flutter Web) | No | `http://localhost:8085` | Comma-separated approved HTTPS origins |
| `LOG_LEVEL` | Optional (default `INFO`) | No | `INFO` | `INFO` |
| `ADMIN_PASSCODE` | Optional | **YES** | Empty (use normal DB/Supabase auth) | Empty unless static admin override is desired |
| `SEED_INITIAL_PASSWORD` | Optional (dev/first boot only) | **YES** | Empty in production | Empty in production |

---

## 2. Flutter Build-Time Defines (`peramman_parcel_app/supabase.env.json`)

Passed at build/run time via `--dart-define-from-file=supabase.env.json` (read by `lib/core/config/supabase_config.dart` and `lib/data/services/api_client.dart`).

| Define Key | Secret? | Description |
|---|---|---|
| `SUPABASE_URL` | No (public) | `https://<project-ref>.supabase.co` |
| `SUPABASE_PUBLISHABLE_KEY` | No (public anon/publishable key) | `sb_publishable_...` |
| `API_BASE_URL` | No | Local LAN (`http://192.168.1.16:8080`) or hosted Render URL (`https://<your-service>.onrender.com`) |

> **Security Rule:** Never place `SUPABASE_SECRET_KEY`, `SUPABASE_DB_PASSWORD`, `DATABASE_URL`, or `SESSION_SECRET` into `supabase.env.json` or any Dart file.
