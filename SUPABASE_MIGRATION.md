# Supabase PostgreSQL Migration Guide — Peramman Parcel Service

---

## 1. Current Supabase State & Migration System Choice

- **ORM & Migration Approach:** The active FastAPI backend uses **SQLAlchemy 2.0** (`backend/models.py`) + **versioned SQL scripts in `backend/migrations/`** (applied via Supabase SQL Editor) alongside `backend/migrate.py` for fresh empty schemas. No Alembic setup exists in this repository, so keeping ordered, idempotent SQL migrations in `backend/migrations/` avoids introducing a conflicting second migration tool.
- **Live Database Observation:** Your Supabase project (`llarhagjvpdhwrzqkegk`) **already has all 10 application tables, Row-Level Security (`RLS = true`), revoked `PUBLIC`/`anon`/`authenticated` grants, and live seed/test rows** (`branches: 3`, `users: 5`, `shops: 3`, `hubs: 2`, `parcels: 4`, `parcel_events: 4`, `pricing_config: 1`, `message_configs: 1`, `notifications: 10`).
- **Important Warning:** Do **NOT** execute `database/01_schema.sql`, `database/migrations/0002_security_fixes.sql`, or `database/migrations/0003_prod_hardening.sql` on Supabase. Those belong to an older 30-table prototype schema and are incompatible with `backend/main.py` and the Flutter app.

---

## 2. Exact SQL Migration Execution Order

### Case A — Already-Provisioned Supabase Database (Your Current Database)

Do **not** drop tables or re-run full schema creation. After you confirm, run only the additive index/FK migration and verification script in **Supabase Dashboard -> SQL Editor**:

1. `backend/migrations/003_integrity_and_performance_indexes.sql`  
   - Adds `users_manager_id_fkey` (`NOT VALID`, non-blocking) and composite lookup indexes (`ix_users_manager_id`, `ix_users_role_status`, `ix_parcels_branch_status`, `ix_parcels_collector_status`, `ix_parcels_created_at_desc`, `ix_message_configs_manager_id`, `ix_notifications_role_user_created`).  
   - Re-verifies RLS and least-privilege grants.
2. `backend/migrations/004_verify_migration.sql`  
   - Read-only check verifying 10 tables, `rls_enabled = true`, 0 `anon`/`authenticated` grants, all FKs, and row counts.

### Case B — Fresh Empty Supabase Database (New Environment / Staging)

Apply in this exact order inside **Supabase Dashboard -> SQL Editor**:

1. `backend/migrations/001_schema_only.sql` — Creates all 10 tables, PKs, FKs, indexes, `REVOKE ALL`, and `ENABLE ROW LEVEL SECURITY` (**no seed rows**).
2. `backend/migrations/002_initial_config_and_seed.sql` —
   - **Section A (Production Required):** Initial `pricing_config`, core `branches`, and `hubs`.
   - **Section B (Optional Dev/Demo Only):** Sample `users` (without plaintext passwords), `shops`, `message_configs`, and sequence sync (`setval`). Skip Section B if provisioning a clean production database via API.
3. `backend/migrations/004_verify_migration.sql` — Verify tables, RLS, grants, FKs, and sequences.

*(Legacy combined file `backend/migrations/000_complete_supabase_setup.sql` and `backend/migrations/001_supabase_auth.sql` remain preserved for reference.)*

---

## 3. Supabase Connection Setup for Render vs Local

### Obtaining the Pooler Connection String (Required for Render)
1. Open **Supabase Dashboard -> Project -> Connect** (top bar).
2. Under **Connection String -> Type: URI**, choose **Method: Session Pooler** (port `5432`, recommended for persistent Render FastAPI web services) or **Transaction Pooler** (port `6543`).
3. Copy the URI, which looks like:
   ```text
   postgresql://postgres.<project-ref>:[YOUR-PASSWORD]@aws-0-<region>.pooler.supabase.com:5432/postgres
   ```
4. If your database password contains special characters (`@`, `#`, `:`, `/`, `%`, etc.), URL-encode the password in `DATABASE_URL`, **or** pass the unencoded parts via `SUPABASE_DB_HOST`, `SUPABASE_DB_PORT`, `SUPABASE_DB_NAME`, `SUPABASE_DB_USER`, and `SUPABASE_DB_PASSWORD` (note: Session/Transaction Pooler username is `postgres.<project-ref>`).
5. `backend/database.py` automatically:
   - Normalizes `postgres://` / `postgresql://` -> `postgresql+psycopg2://`
   - Enforces `?sslmode=require` for `*.supabase.co` / `*.supabase.com`
   - Enables `NullPool` when port is `6543` (Transaction Pooler)
   - Uses bounded pooling (`pool_size=5, max_overflow=5, pool_pre_ping=True, pool_recycle=300`) when port is `5432` (Session Pooler)

### Local vs Render Connection Mode
- **Local Machine (with IPv6):** `db.<project-ref>.supabase.co:5432` works if your ISP/network supports IPv6, or use Session Pooler (`aws-0-<region>.pooler.supabase.com:5432`) everywhere for IPv4+IPv6 compatibility.
- **Render (IPv4-only egress):** Must use **Session Pooler (`:5432`)** or **Transaction Pooler (`:6543`)**.

---

## 4. Migrating Data from a Local PostgreSQL Database (If Applicable)

Your live Supabase database already holds the 10-table schema and initial records. If you also have additional rows in a separate local PostgreSQL instance that must be merged:

1. Take a safety backup first (`pg_dump --format=custom --no-owner`).
2. Never overwrite existing Supabase rows blindly (`--clean` / `DROP`).
3. Export data-only inserts (`pg_dump --data-only --inserts --column-inserts --no-owner`) from your local DB, inspect for primary key / `tracking_id` / `login_id` conflicts, and apply into Supabase followed by the `setval(...)` sequence sync at the end of `002_initial_config_and_seed.sql`.

---

## 5. Migration Verification Checklist

- [ ] All 10 tables exist in `public` (`branches`, `hubs`, `message_configs`, `notifications`, `parcel_events`, `parcels`, `password_resets`, `pricing_config`, `shops`, `users`).
- [ ] `relrowsecurity = true` on all 10 tables (`004_verify_migration.sql` Query 2).
- [ ] `PUBLIC`, `anon`, and `authenticated` have `0` grants on `public` tables (`004_verify_migration.sql` Query 3).
- [ ] Serial sequences synced (`MAX(id)` matches sequence state).
- [ ] `GET /api/v1/health` returns `200 OK` with `"database": "supabase-postgresql"`.
- [ ] All `users` who sign in via Flutter have `supabase_auth_id` populated and matching accounts in Supabase Authentication -> Users.
