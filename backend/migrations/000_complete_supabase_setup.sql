-- ============================================================================
-- PERAMMAN PARCEL SERVICE — Complete Supabase PostgreSQL Schema & Seed Script
-- Compatible with:
--   - Flutter Frontend (lib/data/models/models.dart)
--   - FastAPI Backend  (backend/models.py, backend/main.py, backend/security.py)
--   - Supabase Auth    (backend/migrations/001_supabase_auth.sql)
--
-- Safe & Idempotent:
--   Run directly inside Supabase Dashboard -> SQL Editor -> New Query.
--   Safe to run on an empty Supabase database or an already-migrated one.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. TABLES (matching backend/models.py exactly)
-- ----------------------------------------------------------------------------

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
  manager_id INTEGER,
  status TEXT NOT NULL DEFAULT 'Active',
  assigned_hq TEXT DEFAULT 'Sivakasi Main Hub',
  last_login_at TIMESTAMPTZ DEFAULT NOW(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT users_uid_key UNIQUE (uid)
);

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS supabase_auth_id TEXT;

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

CREATE TABLE IF NOT EXISTS public.hubs (
  id SERIAL PRIMARY KEY,
  name TEXT NOT NULL,
  city TEXT NOT NULL,
  phone TEXT NOT NULL,
  address TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'Active',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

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

CREATE TABLE IF NOT EXISTS public.password_resets (
  id SERIAL PRIMARY KEY,
  identifier TEXT NOT NULL,
  role TEXT NOT NULL,
  otp_hash TEXT NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL,
  used BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 2. INDEXES & CONSTRAINTS
-- ----------------------------------------------------------------------------

CREATE UNIQUE INDEX IF NOT EXISTS ix_branches_code ON public.branches (code);
CREATE UNIQUE INDEX IF NOT EXISTS ix_users_login_id ON public.users (login_id);
CREATE INDEX IF NOT EXISTS ix_users_email ON public.users (email);
CREATE UNIQUE INDEX IF NOT EXISTS ix_users_supabase_auth_id
  ON public.users (supabase_auth_id)
  WHERE supabase_auth_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_users_branch_id ON public.users (branch_id);

CREATE INDEX IF NOT EXISTS ix_shops_branch_id ON public.shops (branch_id);
CREATE INDEX IF NOT EXISTS ix_shops_manager_id ON public.shops (manager_id);

CREATE UNIQUE INDEX IF NOT EXISTS ix_parcels_tracking_id ON public.parcels (tracking_id);
CREATE UNIQUE INDEX IF NOT EXISTS ix_parcels_parcel_code ON public.parcels (parcel_code);
CREATE UNIQUE INDEX IF NOT EXISTS ix_parcels_qr_token ON public.parcels (qr_token);
CREATE INDEX IF NOT EXISTS ix_parcels_branch_id ON public.parcels (branch_id);
CREATE INDEX IF NOT EXISTS ix_parcels_manager_id ON public.parcels (manager_id);
CREATE INDEX IF NOT EXISTS ix_parcels_collector_id ON public.parcels (collector_id);

CREATE INDEX IF NOT EXISTS ix_parcel_events_parcel_id ON public.parcel_events (parcel_id);
CREATE INDEX IF NOT EXISTS ix_notifications_role ON public.notifications (role);
CREATE INDEX IF NOT EXISTS ix_notifications_user_id ON public.notifications (user_id);
CREATE INDEX IF NOT EXISTS ix_password_resets_identifier ON public.password_resets (identifier);

-- ----------------------------------------------------------------------------
-- 3. SUPABASE SECURITY & ROW LEVEL SECURITY (matches 001_supabase_auth.sql)
-- ----------------------------------------------------------------------------
-- Data operations run through FastAPI's private database connection.
-- Flutter uses Supabase Auth only and never reads/writes Postgres directly.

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

-- ----------------------------------------------------------------------------
-- 4. INITIAL DATA SEED (matches backend/main.py seed_initial_data)
-- ----------------------------------------------------------------------------

-- Branches
INSERT INTO public.branches (
  name, code, mobile, email, address, city, pincode, hours, status, created_at
)
SELECT v.name, v.code, v.mobile, v.email, v.address, v.city, v.pincode, '08:00 AM – 09:00 PM', 'Active', NOW()
FROM (
  VALUES
    ('PER OFFICE', 'SVK_PER', '+91 98421 10001', 'per@peramman.com', '12 Main Bazaar Rd, Sivakasi', 'Sivakasi', '626123'),
    ('MPT OFFICE', 'SVK_SPT', '+91 98421 10002', 'mpt@peramman.com', '44 Bypass Junction, Sivakasi', 'Sivakasi', '626123')
) AS v(name, code, mobile, email, address, city, pincode)
WHERE NOT EXISTS (
  SELECT 1 FROM public.branches b WHERE b.code = v.code
)
ON CONFLICT DO NOTHING;

-- Admin & Manager Users
INSERT INTO public.users (
  uid, login_id, email, name, phone, role, branch_id, status, assigned_hq, last_login_at, created_at
)
SELECT
  v.uid, v.login_id, v.email, v.name, v.phone, v.role, v.branch_id, 'Active', 'Sivakasi Main Hub', NOW(), NOW()
FROM (
  VALUES
    (
      'seed_admin_1',
      'admin@peramman.com',
      'admin@peramman.com',
      'Peramman Admin',
      '+91 98421 00100',
      'admin',
      CAST(NULL AS INTEGER)
    ),
    (
      'seed_mgr_1',
      'M01_karthik',
      'karthik@peramman.com',
      'Karthik R.',
      '+91 98400 22110',
      'manager',
      (SELECT id FROM public.branches WHERE code = 'SVK_SPT' LIMIT 1)
    )
) AS v(uid, login_id, email, name, phone, role, branch_id)
WHERE NOT EXISTS (
  SELECT 1 FROM public.users u WHERE u.login_id = v.login_id OR u.uid = v.uid
)
ON CONFLICT DO NOTHING;

-- Collector User (linked to Manager Karthik R.)
INSERT INTO public.users (
  uid, login_id, email, name, phone, role, branch_id, manager_id, status, assigned_hq, last_login_at, created_at
)
SELECT
  'seed_col_1',
  'COL-M01-04',
  'aravind@peramman.com',
  'Aravind S.',
  '+91 98421 77650',
  'collector',
  (SELECT id FROM public.branches WHERE code = 'SVK_SPT' LIMIT 1),
  (SELECT id FROM public.users WHERE login_id = 'M01_karthik' LIMIT 1),
  'Active',
  'Sivakasi Main Hub',
  NOW(),
  NOW()
WHERE NOT EXISTS (
  SELECT 1 FROM public.users u WHERE u.login_id = 'COL-M01-04' OR u.uid = 'seed_col_1'
)
ON CONFLICT DO NOTHING;

-- Shops (assigned to Manager Karthik R. and Branch SVK_SPT)
INSERT INTO public.shops (
  code, name, owner_name, phone, address, area, pickup_hours, branch_id, manager_id, verified, status, created_at
)
SELECT
  v.code,
  v.name,
  v.owner_name,
  v.phone,
  v.address,
  'Sivakasi',
  '09:00 AM – 08:00 PM',
  (SELECT id FROM public.branches WHERE code = 'SVK_SPT' LIMIT 1),
  (SELECT id FROM public.users WHERE login_id = 'M01_karthik' LIMIT 1),
  TRUE,
  'Active',
  NOW()
FROM (
  VALUES
    ('SHP-SPT-01', 'Sri Murugan Crackers', 'Selvamani K.', '+91 98421 44510', '14 Bypass Rd, Sivakasi, TN 626123'),
    ('SHP-SPT-02', 'Lakshmi Fireworks Depot', 'Murugesan P.', '+91 98421 44520', '88 Anna Salai, Sivakasi, TN 626123')
) AS v(code, name, owner_name, phone, address)
WHERE NOT EXISTS (
  SELECT 1 FROM public.shops s WHERE s.code = v.code
)
ON CONFLICT DO NOTHING;

-- Destination Hubs
INSERT INTO public.hubs (name, city, phone, address, status, created_at)
SELECT v.name, v.city, v.phone, v.address, 'Active', NOW()
FROM (
  VALUES
    ('Madurai Point Hub', 'Madurai', '+91 94431 22890', '42 West Masi Street, Madurai'),
    ('Coimbatore Central Hub', 'Coimbatore', '+91 94431 55110', '18 Gandhipuram Main Rd, Coimbatore')
) AS v(name, city, phone, address)
WHERE NOT EXISTS (
  SELECT 1 FROM public.hubs h WHERE h.name = v.name
);

-- Pricing Configuration
INSERT INTO public.pricing_config (
  product_types, small_rate, medium_rate, large_rate,
  handling_charge, max_weight_kg, min_charge, max_dimensions, updated_at
)
SELECT
  'Crackers Box, Sparklers Carton, Gift Box', 40, 55, 75, 30, 50, 50, '120 × 90 × 90', NOW()
WHERE NOT EXISTS (SELECT 1 FROM public.pricing_config);

-- Message Configuration
INSERT INTO public.message_configs (
  manager_id, template_name, sms_whatsapp_both,
  trigger_order_placed, trigger_parcel_packed, trigger_dispatched,
  trigger_in_transit, trigger_reached_destination, trigger_delivered,
  template_body, updated_at
)
SELECT
  (SELECT id FROM public.users WHERE login_id = 'M01_karthik' LIMIT 1),
  'Default SMS / WhatsApp',
  TRUE,
  TRUE, TRUE, TRUE, TRUE, TRUE, TRUE,
  'Peramman Parcel {TRACKING_ID} from {SHOP_NAME} to {RECEIVER_NAME} at {DESTINATION} is now {PARCEL_STATUS}.',
  NOW()
WHERE NOT EXISTS (SELECT 1 FROM public.message_configs);

-- Sample Parcel
INSERT INTO public.parcels (
  tracking_id, parcel_code, entry_type,
  branch_id, shop_id, shop_name,
  sender_name, sender_mobile, sender_address,
  receiver_name, receiver_mobile,
  destination_type, hub_id, destination_name, destination_address,
  product_type, description, category,
  quantity, weight_kg, length_cm, width_cm, height_cm,
  rate_per_kg, base_charge, additional_charge, total_charge,
  status, manager_id, collector_id,
  qr_ready, qr_token, tracking_url,
  created_at, updated_at
)
SELECT
  '#SVK_SPT_000105',
  'PRC-8841',
  'Shop Collection',
  b.id,
  s.id,
  s.name,
  s.name,
  s.phone,
  s.address,
  'Arun Kumar',
  '+91 87654 32109',
  'Outside Chennai (Select Hub)',
  h.id,
  h.name,
  h.address || ' (' || h.phone || ')',
  'Crackers Box',
  'Festival Assorted Pack',
  'Medium',
  2,
  4.00,
  20,
  20,
  15,
  55,
  220,
  30,
  250,
  'Assigned',
  mgr.id,
  col.id,
  TRUE,
  'pps_seed_svk_spt_000105',
  'http://localhost:8080/track/pps_seed_svk_spt_000105',
  NOW(),
  NOW()
FROM public.branches b
JOIN public.shops s ON s.code = 'SHP-SPT-01'
JOIN public.hubs h ON h.name = 'Madurai Point Hub'
JOIN public.users mgr ON mgr.login_id = 'M01_karthik'
JOIN public.users col ON col.login_id = 'COL-M01-04'
WHERE b.code = 'SVK_SPT'
  AND NOT EXISTS (
    SELECT 1 FROM public.parcels p WHERE p.tracking_id = '#SVK_SPT_000105'
  )
ON CONFLICT DO NOTHING;

-- Sample Parcel Event
INSERT INTO public.parcel_events (
  parcel_id, stage, description, location,
  actor_name, actor_role, scanned_url, scan_method, created_at
)
SELECT
  p.id,
  'Assigned',
  'Order Placed & Unique Tracking QR Generated by Manager',
  COALESCE(b.name, 'MPT OFFICE'),
  COALESCE(mgr.name, 'Karthik R.'),
  'manager',
  p.tracking_url,
  'QR Generated',
  NOW()
FROM public.parcels p
LEFT JOIN public.branches b ON b.id = p.branch_id
LEFT JOIN public.users mgr ON mgr.id = p.manager_id
WHERE p.tracking_id = '#SVK_SPT_000105'
  AND NOT EXISTS (
    SELECT 1 FROM public.parcel_events pe WHERE pe.parcel_id = p.id
  );

-- Sample Collector Notification
INSERT INTO public.notifications (role, user_id, type, title, body, read, created_at)
SELECT
  'collector',
  col.id,
  'qr',
  'New parcel assigned to you',
  p.tracking_id || ' · ' || p.shop_name || ' → ' || p.destination_name,
  FALSE,
  NOW()
FROM public.parcels p
JOIN public.users col ON col.id = p.collector_id
WHERE p.tracking_id = '#SVK_SPT_000105'
  AND NOT EXISTS (
    SELECT 1 FROM public.notifications
  );

-- Sync serial sequences safely
SELECT setval(pg_get_serial_sequence('public.branches', 'id'), COALESCE((SELECT MAX(id) FROM public.branches), 1), EXISTS (SELECT 1 FROM public.branches));
SELECT setval(pg_get_serial_sequence('public.users', 'id'), COALESCE((SELECT MAX(id) FROM public.users), 1), EXISTS (SELECT 1 FROM public.users));
SELECT setval(pg_get_serial_sequence('public.shops', 'id'), COALESCE((SELECT MAX(id) FROM public.shops), 1), EXISTS (SELECT 1 FROM public.shops));
SELECT setval(pg_get_serial_sequence('public.hubs', 'id'), COALESCE((SELECT MAX(id) FROM public.hubs), 1), EXISTS (SELECT 1 FROM public.hubs));
SELECT setval(pg_get_serial_sequence('public.parcels', 'id'), COALESCE((SELECT MAX(id) FROM public.parcels), 1), EXISTS (SELECT 1 FROM public.parcels));
SELECT setval(pg_get_serial_sequence('public.parcel_events', 'id'), COALESCE((SELECT MAX(id) FROM public.parcel_events), 1), EXISTS (SELECT 1 FROM public.parcel_events));
SELECT setval(pg_get_serial_sequence('public.pricing_config', 'id'), COALESCE((SELECT MAX(id) FROM public.pricing_config), 1), EXISTS (SELECT 1 FROM public.pricing_config));
SELECT setval(pg_get_serial_sequence('public.message_configs', 'id'), COALESCE((SELECT MAX(id) FROM public.message_configs), 1), EXISTS (SELECT 1 FROM public.message_configs));
SELECT setval(pg_get_serial_sequence('public.notifications', 'id'), COALESCE((SELECT MAX(id) FROM public.notifications), 1), EXISTS (SELECT 1 FROM public.notifications));
SELECT setval(pg_get_serial_sequence('public.password_resets', 'id'), COALESCE((SELECT MAX(id) FROM public.password_resets), 1), EXISTS (SELECT 1 FROM public.password_resets));

COMMIT;
