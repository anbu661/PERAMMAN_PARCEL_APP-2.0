# Database Audit Report — Peramman Parcel Service

**Date:** 2026-12-12  
**Live Database Inspected:** Supabase PostgreSQL (`db.llarhagjvpdhwrzqkegk.supabase.co`, read-only inspection)

---

## 1. Executive Summary

The repository contains **two distinct PostgreSQL database designs**:

1. **Active Application Schema (10 tables)** — Defined in `backend/models.py` and `backend/migrations/`. This is the schema used by the FastAPI backend (`backend/main.py`), the Flutter frontend (`lib/data/repositories/parcel_repository.dart`), and **currently deployed in your Supabase PostgreSQL database** with RLS enabled and live operational data.
2. **Legacy / Standalone v3 Reference Schema (30 tables)** — Stored in `database/01_schema.sql`, `database/migrations/0002_security_fixes.sql`, and `database/migrations/0003_prod_hardening.sql` (imported in git commit `6d50772`). It uses different table names (`offices`, `crackers_shops`, `parcel_statuses`, `pricing_configs`, `parcel_status_history`), database-side `app.user_id` session variables, and trigger-enforced business logic meant for an earlier `parcel-backend-v0_2` prototype. **It is incompatible with the current FastAPI backend and Flutter app and must NOT be executed on the Supabase database.**

---

## 2. Inventory of All Database Files Found

### A. Active Backend Migrations & ORM (`peramman_parcel_app/backend/`)

| File Path | Purpose | Tables | Safe on Fresh Supabase? |
|---|---|---|---|
| `backend/models.py` | SQLAlchemy 2.0 ORM definitions (source of truth for FastAPI) | 10 tables (`branches`, `users`, `shops`, `hubs`, `parcels`, `parcel_events`, `pricing_config`, `message_configs`, `notifications`, `password_resets`) | Used by `migrate.py` |
| `backend/migrate.py` | Creates the 10 ORM tables on an empty `public` schema; refuses if any already exist | 10 tables | Safe on empty DB only |
| `backend/migrations/000_complete_supabase_setup.sql` | Combined idempotent schema + indexes + RLS + seed data (`#SVK_SPT_000105`, sample branches/users/shops/hubs) | 10 tables | Yes (safe & idempotent; mixes schema + demo seed) |
| `backend/migrations/001_supabase_auth.sql` | Adds `users.supabase_auth_id`, revokes `PUBLIC`/`anon`/`authenticated` grants, enables RLS on all 10 tables | Alters `users`, secures 10 tables | Yes (run after `migrate.py`) |
| `backend/migrations/001_schema_only.sql` *(New)* | Cleanly separated schema-only DDL (10 tables, PKs, FKs, indexes, RLS, least-privilege revokes, zero seed rows) | 10 tables | Yes — recommended for fresh DB |
| `backend/migrations/002_initial_config_and_seed.sql` *(New)* | Separated initial config (`pricing_config`, branches, hubs) + optional dev seed + sequence sync | Populates initial/demo rows | Yes (run after `001_schema_only.sql`) |
| `backend/migrations/003_integrity_and_performance_indexes.sql` *(New)* | Additive non-destructive FK (`users.manager_id -> users.id`) + composite dashboard indexes + RLS check | Alters `users`, adds indexes | Yes (safe for live DB; await confirmation before applying) |
| `backend/migrations/004_verify_migration.sql` *(New)* | Read-only SQL verification queries (table count, RLS status, anon grants, FKs, row counts) | Read-only | Yes |

### B. Legacy Standalone PostgreSQL v3 Files (`peramman_parcel_app/database/`)

| File Path | Purpose | Key Objects / Notes | Safe on Supabase for This App? |
|---|---|---|---|
| `database/01_schema.sql` | Standalone PostgreSQL 16 v3 schema (841 lines) | 30 tables (`roles`, `permissions`, `offices`, `hubs`, `users`, `refresh_tokens`, `password_reset_otps`, `device_tokens`, `notifications`, `system_settings`, `receivers`, `crackers_shops`, `parcel_categories`, `product_types`, `pricing_configs`, `rate_slabs`, `parcel_statuses`, `status_roles`, `status_transitions`, `office_tracking_counters`, `parcels`, `collection_records`, `parcel_status_history`, `parcel_charge_corrections`, `dispatch_trips`, `dispatch_parcels`, `message_templates`, `notification_logs`, `audit_log`), `btree_gist` extension, 13+ trigger functions (`calc_parcel_charge`, `parcels_before_insert`, `parcels_before_update`, `audit_row`, etc.), seed rows for `roles`, `offices`, `parcel_statuses` | **NO** — Conflicts with FastAPI's `users`, `hubs`, `parcels`, `notifications` tables and breaks `backend/main.py` |
| `database/migrations/0002_security_fixes.sql` | Adds `schema_migrations`, `app_is_owner()`, `app_office_id`-style security fixes, lockout/dispatch triggers | Applies only on top of `database/01_schema.sql` | **NO** (requires v3 30-table schema) |
| `database/migrations/0003_prod_hardening.sql` | Adds re-dispatch `unloaded_at`, `failed_login_attempts`, RLS policies using `app_user_id()` | Applies only on top of `0002_security_fixes.sql` | **NO** (requires v3 30-table schema) |
| `database/02_first_admin.sql` | `psql` script to insert initial Admin into v3 `users` | Uses `psql` `\if` meta-commands and `roles` table | **NO** (`psql`-only + v3 schema) |
| `database/03_app_db_user.sql` | Creates `parcel_app` DB role with restricted privileges | `psql` script referencing `audit_log`, `refresh_tokens`, etc. | **NO** (v3 schema + Supabase manages DB roles) |
| `database/04_health_check.sql` | `psql` check expecting 30 tables | `psql`-only | **NO** (v3 schema) |
| `database/install.sh`, `backup.sh`, `restore.sh`, `make_password_hash.py` | Shell ops scripts for self-hosted Postgres 16 | `backup.sh` (`pg_dump`) can still be adapted for backups | Ops reference only |
| `database/tests/*.sql` (`run_tests_v3.sql`, `run_tests_0002.sql`, `run_tests_0003.sql`, `test_only_v3.sql`, `t19_fixed_v3.sql`) | `psql` test suite for the v3 30-table trigger schema | Dev/test scripts | **NO** (v3 schema) |

---

## 3. Live Supabase Database State (Read-Only Inspection)

Inspected `public` schema in Supabase (`llarhagjvpdhwrzqkegk`):

| Table | Rows | RLS Enabled | Primary Key | Foreign Keys |
|---|---|---|---|---|
| `branches` | 3 | `true` | `id` | None |
| `users` | 5 | `true` | `id` | `branch_id -> branches.id` (`ON DELETE SET NULL`) |
| `shops` | 3 | `true` | `id` | `branch_id -> branches.id`, `manager_id -> users.id` |
| `hubs` | 2 | `true` | `id` | None |
| `parcels` | 4 | `true` | `id` | `branch_id`, `shop_id`, `hub_id`, `manager_id`, `collector_id` |
| `parcel_events` | 4 | `true` | `id` | `parcel_id -> parcels.id` (`ON DELETE CASCADE`) |
| `pricing_config` | 1 | `true` | `id` | None |
| `message_configs` | 1 | `true` | `id` | `manager_id -> users.id` (`ON DELETE CASCADE`) |
| `notifications` | 10 | `true` | `id` | `user_id -> users.id` (`ON DELETE CASCADE`) |
| `password_resets` | 0 | `true` | `id` | None |

- **Direct `PUBLIC` / `anon` / `authenticated` table privileges:** `[]` (0 grants — properly locked down).
- **Timestamp Columns:** All 13 timestamp columns across the 10 tables are `timestamp with time zone` (`TIMESTAMPTZ`).
- **Supabase Auth Linkage:** All 5 existing `users` rows (`admin@peramman.com`, `M01_karthik`, `COL-M01-04`, `M04_rajesh`, `COL-CBE-01`) have both `supabase_auth_id` and `password_hash` populated.

---

## 4. Feature-by-Schema Verification Against FastAPI & Flutter

| Workflow / Feature | Backing Table(s) & Columns | Status | Notes / Findings |
|---|---|---|---|
| Admin / Manager / Collector Users | `users` (`id`, `uid`, `supabase_auth_id`, `login_id`, `email`, `role`, `password_hash`, `branch_id`, `manager_id`, `status`) | Supported | Missing FK constraint `users.manager_id -> users.id` in live DB (`003_integrity_and_performance_indexes.sql` adds it safely). |
| Branches & Offices | `branches` (`id`, `name`, `code`, `mobile`, `email`, `address`, `city`, `pincode`, `hours`, `status`) | Supported | Unique `code` enforced. |
| Crackers Shops | `shops` (`id`, `code`, `name`, `owner_name`, `phone`, `address`, `area`, `pickup_hours`, `branch_id`, `manager_id`, `verified`, `status`) | Supported | Unique `code` enforced; `POST /api/v1/shops` now catches `IntegrityError` -> `409`. |
| Manager-to-Branch & Manager-to-Shop Assignments | `users.branch_id`, `shops.branch_id`, `shops.manager_id`, `POST /api/v1/branches/{id}/assign-shops` | Supported | Fixed `GET /api/v1/shops` so Managers only see shops assigned to them (or unassigned branch shops). |
| Destination Hubs | `hubs` (`id`, `name`, `city`, `phone`, `address`, `status`) | Supported | Active/Inactive status supported. |
| Collector Assignments | `users.manager_id`, `parcels.collector_id` | Supported | `create_parcel` now validates `collector_id` belongs to an existing collector. |
| Parcel Categories & Pricing | `pricing_config` (`product_types`, `small_rate`, `medium_rate`, `large_rate`, `handling_charge`, `max_weight_kg`, `min_charge`, `max_dimensions`) | Fixed in Backend | Fixed `create_parcel` category parser to match Flutter's `'Small (₹40/kg)'` / `'Large (₹75/kg)'` strings. |
| Sender & Receiver Info | Stored directly on `parcels` (`sender_name`, `sender_mobile`, `sender_address`, `receiver_name`, `receiver_mobile`, `destination_address`) | Supported | `GET /api/v1/receivers` derives deduplicated receiver directory from `parcels` (no separate `receivers` table needed by Flutter). |
| Parcel Registration, Tracking IDs & QR | `parcels` (`tracking_id`, `parcel_code`, `qr_token`, `tracking_url`, `qr_ready`) | Supported | Added retry loop on `tracking_id`/`parcel_code` collision; `qr_service.py` dynamically builds live `APP_BASE_URL` / `x-forwarded-host` URLs. |
| Parcel Status History & QR Scans | `parcel_events` (`parcel_id`, `stage`, `description`, `location`, `actor_name`, `actor_role`, `scanned_url`, `scan_method`, `created_at`) | Supported | Ordered chronologically; duplicate `Delivered`/same-stage scans return `409`. |
| Dispatch Information | Tracked as parcel stage (`Dispatched`, `In Transit`) in `parcels.status` and `parcel_events` | Supported | Matches Flutter workflow (`ManagerParcelsQrScreens` / `CollectorScreens`). |
| SMS / WhatsApp Templates | `message_configs` (`manager_id`, `template_name`, `sms_whatsapp_both`, 6 `trigger_*` booleans, `template_body`) | Supported | Matches `MessageTemplateModel`. |
| Reports & Analytics | Computed in Flutter (`AppState`) from `/api/v1/parcels` | Supported | Composite indexes on `parcels(branch_id, status)`, `parcels(collector_id, status)`, and `parcels(created_at DESC)` added in `003_integrity_and_performance_indexes.sql`. |

---

## 5. Summary of Gaps Found

1. **Missing FK on `users.manager_id`** in live Supabase DB and `000_complete_supabase_setup.sql` (added to `models.py`, `001_schema_only.sql`, and `003_integrity_and_performance_indexes.sql`).
2. **Missing composite indexes** for branch/collector status filtering and notification sorting (added in `001_schema_only.sql` and `003_integrity_and_performance_indexes.sql`).
3. **Seed parcel `tracking_url` in DB** contains `http://localhost:8080/track/...` from initial local seeding, which `qr_service.resolve_live_tracking_url()` already dynamically rewrites to `APP_BASE_URL` / `x-forwarded-host` on every API response.
4. **No ORM-to-DB column name or nullability mismatches** exist between `backend/models.py` and the live 10-table Supabase database.
