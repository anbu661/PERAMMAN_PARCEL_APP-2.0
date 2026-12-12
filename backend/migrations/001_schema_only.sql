-- ============================================================================
-- 001_schema_only.sql — Peramman Parcel Service (Schema Only, No Seed Data)
-- Target: Fresh Supabase PostgreSQL database
-- Matches: backend/models.py (10 tables) and backend/migrations/001_supabase_auth.sql
-- Safe & Idempotent: Does not drop tables or insert demo rows.
-- ============================================================================

BEGIN;

-- 1. Branches / Offices
CREATE TABLE IF NOT EXISTS public.branches (
  id SERIAL PRIMARY KEY,
  name TEXT NOT NULL,
  code TEXT NOT NULL,
  mobile TEXT NOT NULL,
  email TEXT NOT NULL,
  address TEXT NOT NULL,
  city TEXT NOT NULL DEFAULT 'Sivakasi',
  pincode TEXT NOT NULL DEFAULT '626123',
  hours TEXT NOT NULL DEFAULT '08:00 AM – 09:00 PM',
  status TEXT NOT NULL DEFAULT 'Active',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT branches_code_key UNIQUE (code)
);

-- 2. Users (Admin, Manager, Collector)
CREATE TABLE IF NOT EXISTS public.users (
  id SERIAL PRIMARY KEY,
  uid TEXT NOT NULL,
  supabase_auth_id TEXT,
  login_id TEXT NOT NULL,
  email TEXT NOT NULL,
  name TEXT NOT NULL,
  phone TEXT NOT NULL DEFAULT '',
  role TEXT NOT NULL,
  password_hash TEXT,
  branch_id INTEGER REFERENCES public.branches (id) ON DELETE SET NULL,
  manager_id INTEGER REFERENCES public.users (id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'Active',
  assigned_hq TEXT DEFAULT 'Sivakasi Main Hub',
  last_login_at TIMESTAMPTZ DEFAULT NOW(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT users_uid_key UNIQUE (uid)
);

-- 3. Crackers Shops
CREATE TABLE IF NOT EXISTS public.shops (
  id SERIAL PRIMARY KEY,
  code TEXT NOT NULL,
  name TEXT NOT NULL,
  owner_name TEXT NOT NULL,
  phone TEXT NOT NULL,
  address TEXT NOT NULL,
  area TEXT NOT NULL DEFAULT 'Sivakasi',
  pickup_hours TEXT NOT NULL DEFAULT '09:00 AM – 08:00 PM',
  branch_id INTEGER REFERENCES public.branches (id) ON DELETE SET NULL,
  manager_id INTEGER REFERENCES public.users (id) ON DELETE SET NULL,
  verified BOOLEAN NOT NULL DEFAULT TRUE,
  status TEXT NOT NULL DEFAULT 'Active',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT shops_code_key UNIQUE (code)
);

-- 4. Destination Hubs
CREATE TABLE IF NOT EXISTS public.hubs (
  id SERIAL PRIMARY KEY,
  name TEXT NOT NULL,
  city TEXT NOT NULL,
  phone TEXT NOT NULL,
  address TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'Active',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. Parcels
CREATE TABLE IF NOT EXISTS public.parcels (
  id SERIAL PRIMARY KEY,
  tracking_id TEXT NOT NULL,
  parcel_code TEXT NOT NULL,
  entry_type TEXT NOT NULL DEFAULT 'Office Entry',
  branch_id INTEGER REFERENCES public.branches (id) ON DELETE SET NULL,
  shop_id INTEGER REFERENCES public.shops (id) ON DELETE SET NULL,
  shop_name TEXT NOT NULL,
  sender_name TEXT NOT NULL,
  sender_mobile TEXT NOT NULL DEFAULT '',
  sender_address TEXT NOT NULL DEFAULT '',
  receiver_name TEXT NOT NULL,
  receiver_mobile TEXT NOT NULL,
  destination_type TEXT NOT NULL DEFAULT 'Outside Chennai (Select Hub)',
  hub_id INTEGER REFERENCES public.hubs (id) ON DELETE SET NULL,
  destination_name TEXT NOT NULL,
  destination_address TEXT NOT NULL DEFAULT '',
  product_type TEXT NOT NULL DEFAULT 'Crackers Box',
  description TEXT NOT NULL DEFAULT 'Standard Parcel',
  category TEXT NOT NULL DEFAULT 'Medium',
  quantity INTEGER NOT NULL DEFAULT 1,
  weight_kg NUMERIC(8, 2) NOT NULL DEFAULT 1.00,
  length_cm INTEGER NOT NULL DEFAULT 20,
  width_cm INTEGER NOT NULL DEFAULT 20,
  height_cm INTEGER NOT NULL DEFAULT 15,
  rate_per_kg INTEGER NOT NULL DEFAULT 55,
  base_charge INTEGER NOT NULL DEFAULT 0,
  additional_charge INTEGER NOT NULL DEFAULT 0,
  total_charge INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'Assigned',
  manager_id INTEGER REFERENCES public.users (id) ON DELETE SET NULL,
  collector_id INTEGER REFERENCES public.users (id) ON DELETE SET NULL,
  qr_ready BOOLEAN NOT NULL DEFAULT TRUE,
  qr_token TEXT,
  tracking_url TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 6. Parcel Status & QR Scan Events
CREATE TABLE IF NOT EXISTS public.parcel_events (
  id SERIAL PRIMARY KEY,
  parcel_id INTEGER NOT NULL REFERENCES public.parcels (id) ON DELETE CASCADE,
  stage TEXT NOT NULL,
  description TEXT NOT NULL,
  location TEXT NOT NULL,
  actor_name TEXT NOT NULL,
  actor_role TEXT NOT NULL,
  scanned_url TEXT,
  scan_method TEXT NOT NULL DEFAULT 'QR Tracking URL Scan',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 7. Pricing Configuration
CREATE TABLE IF NOT EXISTS public.pricing_config (
  id SERIAL PRIMARY KEY,
  product_types TEXT NOT NULL DEFAULT 'Crackers Box, Sparklers Carton, Gift Box',
  small_rate INTEGER NOT NULL DEFAULT 40,
  medium_rate INTEGER NOT NULL DEFAULT 55,
  large_rate INTEGER NOT NULL DEFAULT 75,
  handling_charge INTEGER NOT NULL DEFAULT 30,
  max_weight_kg INTEGER NOT NULL DEFAULT 50,
  min_charge INTEGER NOT NULL DEFAULT 50,
  max_dimensions TEXT NOT NULL DEFAULT '120 × 90 × 90',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 8. SMS / WhatsApp Message Templates
CREATE TABLE IF NOT EXISTS public.message_configs (
  id SERIAL PRIMARY KEY,
  manager_id INTEGER REFERENCES public.users (id) ON DELETE CASCADE,
  template_name TEXT NOT NULL DEFAULT 'Template A',
  sms_whatsapp_both BOOLEAN NOT NULL DEFAULT TRUE,
  trigger_order_placed BOOLEAN NOT NULL DEFAULT TRUE,
  trigger_parcel_packed BOOLEAN NOT NULL DEFAULT TRUE,
  trigger_dispatched BOOLEAN NOT NULL DEFAULT TRUE,
  trigger_in_transit BOOLEAN NOT NULL DEFAULT TRUE,
  trigger_reached_destination BOOLEAN NOT NULL DEFAULT TRUE,
  trigger_delivered BOOLEAN NOT NULL DEFAULT TRUE,
  template_body TEXT NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 9. Role / User Notifications
CREATE TABLE IF NOT EXISTS public.notifications (
  id SERIAL PRIMARY KEY,
  role TEXT NOT NULL,
  user_id INTEGER REFERENCES public.users (id) ON DELETE CASCADE,
  type TEXT NOT NULL DEFAULT 'parcel',
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  read BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 10. Password Reset OTPs
CREATE TABLE IF NOT EXISTS public.password_resets (
  id SERIAL PRIMARY KEY,
  identifier TEXT NOT NULL,
  role TEXT NOT NULL,
  otp_hash TEXT NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL,
  used BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Indexes
CREATE UNIQUE INDEX IF NOT EXISTS ix_branches_code ON public.branches (code);
CREATE UNIQUE INDEX IF NOT EXISTS ix_users_login_id ON public.users (login_id);
CREATE INDEX IF NOT EXISTS ix_users_email ON public.users (email);
CREATE UNIQUE INDEX IF NOT EXISTS ix_users_supabase_auth_id
  ON public.users (supabase_auth_id)
  WHERE supabase_auth_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_users_branch_id ON public.users (branch_id);
CREATE INDEX IF NOT EXISTS ix_users_manager_id ON public.users (manager_id);

CREATE INDEX IF NOT EXISTS ix_shops_branch_id ON public.shops (branch_id);
CREATE INDEX IF NOT EXISTS ix_shops_manager_id ON public.shops (manager_id);

CREATE UNIQUE INDEX IF NOT EXISTS ix_parcels_tracking_id ON public.parcels (tracking_id);
CREATE UNIQUE INDEX IF NOT EXISTS ix_parcels_parcel_code ON public.parcels (parcel_code);
CREATE UNIQUE INDEX IF NOT EXISTS ix_parcels_qr_token ON public.parcels (qr_token);
CREATE INDEX IF NOT EXISTS ix_parcels_branch_id ON public.parcels (branch_id);
CREATE INDEX IF NOT EXISTS ix_parcels_manager_id ON public.parcels (manager_id);
CREATE INDEX IF NOT EXISTS ix_parcels_collector_id ON public.parcels (collector_id);
CREATE INDEX IF NOT EXISTS ix_parcels_branch_status ON public.parcels (branch_id, status);
CREATE INDEX IF NOT EXISTS ix_parcels_collector_status ON public.parcels (collector_id, status);
CREATE INDEX IF NOT EXISTS ix_parcels_created_at_desc ON public.parcels (created_at DESC);

CREATE INDEX IF NOT EXISTS ix_parcel_events_parcel_id ON public.parcel_events (parcel_id);
CREATE INDEX IF NOT EXISTS ix_message_configs_manager_id ON public.message_configs (manager_id);
CREATE INDEX IF NOT EXISTS ix_notifications_role ON public.notifications (role);
CREATE INDEX IF NOT EXISTS ix_notifications_user_id ON public.notifications (user_id);
CREATE INDEX IF NOT EXISTS ix_notifications_role_user_created ON public.notifications (role, user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ix_password_resets_identifier ON public.password_resets (identifier);

-- Supabase Security & Row-Level Security (FastAPI uses private postgres connection)
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated;

ALTER TABLE public.branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shops ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hubs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.parcels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.parcel_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pricing_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.message_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.password_resets ENABLE ROW LEVEL SECURITY;

COMMIT;
