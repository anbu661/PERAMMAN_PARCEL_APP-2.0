# Render Deployment Guide — Peramman Parcel Service

This guide covers deploying the FastAPI backend (`peramman_parcel_app/backend`) on **Render** connected to **Supabase PostgreSQL**.

> **Important Repository Note:** The Git repository root (`.git`) is `peramman_parcel_app/`, not the parent workspace folder. Set Render's **Root Directory** to `backend`.

---

## 1. Exact Render Service Settings

| Setting | Exact Value |
|---|---|
| **Service Type** | Web Service |
| **Root Directory** | `backend` |
| **Runtime** | `Python 3` (pinned by `backend/.python-version` to `3.12.10`) |
| **Build Command** | `pip install -r requirements.txt` |
| **Start Command** | `uvicorn main:app --host 0.0.0.0 --port $PORT` |
| **Health Check Path** | `/api/v1/health` |
| **Auto-Deploy** | Optional (`Yes` on `main`, or manual deploy after confirmation) |

### Why these settings work
- `backend/main.py` exposes the FastAPI app instance as `app`, so `uvicorn main:app --host 0.0.0.0 --port $PORT` binds all interfaces (`0.0.0.0`) on Render's injected `$PORT`.
- `backend/qr_service.py` respects `APP_BASE_URL` and Render's `X-Forwarded-Proto` / `X-Forwarded-Host` headers so every generated QR tracking URL resolves to `https://<your-service>.onrender.com/track/<qr_token>`.
- `GET /api/v1/health` checks database connectivity (`SELECT 1`) and returns HTTP `200` (`{"status": "ok", ...}`) or HTTP `503` if PostgreSQL is unreachable.

---

## 2. Required Environment Variables in Render

Configure these in **Render Dashboard -> Your Service -> Environment**:

| Variable | Value / Source |
|---|---|
| `DATABASE_URL` | **Supabase Session Pooler (port `5432`)** or **Transaction Pooler (port `6543`)** URI from Supabase Dashboard -> **Connect**. See note below! |
| `SUPABASE_URL` | Your Supabase Project URL (`https://<project-ref>.supabase.co`) |
| `SUPABASE_JWKS_URL` | `https://<project-ref>.supabase.co/auth/v1/.well-known/jwks.json` |
| `SUPABASE_SECRET_KEY` | Supabase Secret Key (`sb_secret_...`) from Supabase Dashboard -> Project Settings -> API Keys (required if Admin creates/resets users with Supabase Auth sync) |
| `SUPABASE_JWT_AUD` | `authenticated` |
| `SESSION_SECRET` | Strong random 64-char hex secret (`python -c "import secrets; print(secrets.token_hex(32))"`) |
| `APP_BASE_URL` | `https://<your-render-service>.onrender.com` (update right after Render assigns your URL) |
| `CORS_ORIGINS` | Comma-separated approved browser origins if using Flutter Web (e.g. `https://<your-render-service>.onrender.com`) |

> **CRITICAL — Do NOT use `db.<project-ref>.supabase.co:5432` on Render:**  
> DNS verification confirmed `db.<project-ref>.supabase.co` resolves **only to IPv6**, while standard Render Web Services route outbound traffic over **IPv4**. Use the **Session Pooler** (`aws-0-<region>.pooler.supabase.com:5432`, user `postgres.<project-ref>`) or **Transaction Pooler** (`:6543`) from Supabase Dashboard -> **Connect**. `backend/database.py` automatically enforces `sslmode=require` and selects `NullPool` on port `6543` or bounded pooling (`pool_size=5, max_overflow=5`) on port `5432`.

*(See [ENVIRONMENT_VARIABLES.md](file:///j:/PROJECT%20(PERCEL)/Parcel%20service/peramman_parcel_app/ENVIRONMENT_VARIABLES.md) for the complete list including optional variables.)*

---

## 3. Step-by-Step Render Dashboard Deployment

1. **Sanitize & Push Repository:**
   - Verify `backend/.env` and `supabase.env.json` remain gitignored (`.gitignore` already excludes them).
   - Verify `backend/.env.example` contains only placeholders (already sanitized).
   - Commit and push your changes to GitHub.
2. **Create Render Web Service:**
   - Open [Render Dashboard](https://dashboard.render.com) -> **New +** -> **Web Service**.
   - Connect your GitHub repository (`PERAMMAN_PARCEL_APP`).
3. **Configure Build & Run:**
   - **Name:** `peramman-parcel-api` (or preferred name)
   - **Region:** Choose the region closest to your Supabase project (e.g. Singapore / Mumbai / closest AWS region).
   - **Branch:** `main`
   - **Root Directory:** `backend`
   - **Runtime:** `Python 3`
   - **Build Command:** `pip install -r requirements.txt`
   - **Start Command:** `uvicorn main:app --host 0.0.0.0 --port $PORT`
4. **Set Health Check & Environment Variables:**
   - Under **Advanced -> Health Check Path**, set `/api/v1/health`.
   - Under **Environment**, add all variables listed in Section 2 (`APP_BASE_URL` can be updated immediately once Render displays the assigned `.onrender.com` URL).
5. **Deploy & Verify:**
   - Click **Create Web Service**.
   - Watch **Logs** for `Application startup complete.` and confirm no database errors appear.
   - Visit `https://<your-service>.onrender.com/api/v1/health` and confirm HTTP `200` with `"database": "supabase-postgresql"` and `"supabaseAuth": true`.
   - Visit `https://<your-service>.onrender.com/docs` to verify Swagger API documentation loads.

---

## 4. Connecting the Flutter Android APK After Render Deployment (Step 10)

Once Render gives you `https://<your-service>.onrender.com`:

1. Update `peramman_parcel_app/supabase.env.json` (`API_BASE_URL` only — never put DB passwords or secret keys in this file):
   ```json
   {
     "SUPABASE_URL": "https://<project-ref>.supabase.co",
     "SUPABASE_PUBLISHABLE_KEY": "<your-supabase-publishable-key>",
     "API_BASE_URL": "https://<your-service>.onrender.com"
   }
   ```
2. Rebuild the Android APK from `peramman_parcel_app/`:
   ```powershell
   flutter build apk --release --dart-define-from-file=supabase.env.json
   ```
3. Install `build\app\outputs\flutter-apk\app-release.apk` on your Android device and test login, parcel registration, QR scan verification, and public `/track/<token>` links.
