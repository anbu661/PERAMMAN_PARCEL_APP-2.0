# Peramman Parcel Service — FastAPI + PostgreSQL Backend (QR Tracking)

Standalone Python **FastAPI + PostgreSQL** backend built specifically for the Flutter frontend in `https://github.com/anbu661/PERAMMAN_PARCEL_APP` with **zero changes required in the Flutter frontend**.

## What Is Included
- **Unique Tracking URL QR Generation (`POST /api/v1/parcels`)**: Generates a unique cryptographic `qr_token` and tracking URL (`<APP_BASE_URL>/track/<qr_token>`), persists both in PostgreSQL (`parcels.qr_token`, `parcels.tracking_url`), and returns it in `qr_payload` so Flutter's `QrImageView` automatically encodes the scannable tracking URL.
- **QR Verification (`POST /api/v1/parcels/verify-qr`)**: Detects scanned tracking URLs (`/track/<token>`), legacy `PPS|...` codes, Tracking IDs (`#SVK_SPT_...`), and Parcel Codes (`PRC-...`); verifies collector/manager ownership; and blocks duplicate scans on already-delivered parcels.
- **QR Scan Status Update (`POST /api/v1/parcels/{id}/scan`)**: Updates `parcels.status`, writes an audit row into `parcel_events` with `scanned_url` and `scan_method`, creates Admin & Manager notifications, and broadcasts real-time updates over WebSocket (`/ws/tracking`).
- **Live Public Tracking**: `GET /track/{token}` (HTML tracking page) and `GET /api/v1/public/track/{token}` (JSON).
- **Full Flutter REST Contract**: Auth, Profile, Branches, Users, Shops, Hubs, Receivers, Pricing, Message Templates, Parcels, and Notifications on `/api/v1/*`.


## Run the Backend Locally (Port 8080 — matches Flutter's default `ApiClient`)
```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
# Edit .env and set the Supabase database connection values, SESSION_SECRET,
# and optional SEED_INITIAL_PASSWORD. Never commit .env.
# On a new, empty Supabase public schema, create the app schema explicitly:
python migrate.py
# Then run migrations/001_supabase_auth.sql in Supabase SQL Editor as postgres.
uvicorn main:app --host 0.0.0.0 --port 8080 --reload
```

`migrate.py` creates the 10 tables defined in `models.py`; it refuses to run if any
of those application tables already exist. It does not import data or alter an
existing schema. Do not run `database/01_schema.sql` for this backend: that script
defines a separate 30-table design. The FastAPI process no longer creates or alters
tables at startup; prepare the target schema before starting the API. The optional
`SOURCE_DATABASE_URL` is only a placeholder for a future, separately verified data
migration; no source database is accessed by `migrate.py`.

The security SQL denies direct table access to Supabase `anon` and `authenticated`
roles and enables RLS without client policies. FastAPI must use the configured
private database connection and enforce Admin/Manager/Collector authorization.

Then run your Flutter app with no code edits:
- **Android Emulator** (uses default `http://10.0.2.2:8080` automatically):
  ```bash
  flutter run
  ```
- **Physical Device / Flutter Web / Hosted URL**:
  ```bash
  flutter run --dart-define=API_BASE_URL=http://<YOUR_SERVER_IP>:8080
  ```
