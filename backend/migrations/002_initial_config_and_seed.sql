-- ============================================================================
-- 002_initial_config_and_seed.sql — Separated Configuration & Optional Seed
-- Run AFTER 001_schema_only.sql on a fresh database.
-- Production Note:
--   - Section A sets required initial pricing/message defaults and core branches/hubs.
--   - Section B inserts demo users/shops/sample parcel ONLY if needed for staging/dev.
--   - Passwords are NOT stored in SQL; set SEED_INITIAL_PASSWORD only during dev
--     boot or provision users via Supabase Auth + FastAPI Admin API.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- SECTION A: INITIAL CONFIGURATION DATA (Safe & Idempotent)
-- ----------------------------------------------------------------------------

INSERT INTO public.pricing_config (
  product_types, small_rate, medium_rate, large_rate,
  handling_charge, max_weight_kg, min_charge, max_dimensions, updated_at
)
SELECT
  'Crackers Box, Sparklers Carton, Gift Box', 40, 55, 75, 30, 50, 50, '120 × 90 × 90', NOW()
WHERE NOT EXISTS (SELECT 1 FROM public.pricing_config);

INSERT INTO public.branches (
  name, code, mobile, email, address, city, pincode, hours, status, created_at
)
SELECT v.name, v.code, v.mobile, v.email, v.address, v.city, v.pincode, '08:00 AM – 09:00 PM', 'Active', NOW()
FROM (
  VALUES
    ('PER OFFICE', 'SVK_PER', '+91 98421 10001', 'per@peramman.com', '12 Main Bazaar Rd, Sivakasi', 'Sivakasi', '626123'),
    ('MPT OFFICE', 'SVK_SPT', '+91 98421 10002', 'mpt@peramman.com', '44 Bypass Junction, Sivakasi', 'Sivakasi', '626123')
) AS v(name, code, mobile, email, address, city, pincode)
WHERE NOT EXISTS (SELECT 1 FROM public.branches b WHERE b.code = v.code)
ON CONFLICT DO NOTHING;

INSERT INTO public.hubs (name, city, phone, address, status, created_at)
SELECT v.name, v.city, v.phone, v.address, 'Active', NOW()
FROM (
  VALUES
    ('Madurai Point Hub', 'Madurai', '+91 94431 22890', '42 West Masi Street, Madurai'),
    ('Coimbatore Central Hub', 'Coimbatore', '+91 94431 55110', '18 Gandhipuram Main Rd, Coimbatore')
) AS v(name, city, phone, address)
WHERE NOT EXISTS (SELECT 1 FROM public.hubs h WHERE h.name = v.name);

-- ----------------------------------------------------------------------------
-- SECTION B: DEVELOPMENT / DEMO SEED DATA (Skip for clean production)
-- ----------------------------------------------------------------------------

INSERT INTO public.users (
  uid, login_id, email, name, phone, role, branch_id, status, assigned_hq, last_login_at, created_at
)
SELECT
  v.uid, v.login_id, v.email, v.name, v.phone, v.role, v.branch_id, 'Active', 'Sivakasi Main Hub', NOW(), NOW()
FROM (
  VALUES
    ('seed_admin_1', 'admin@peramman.com', 'admin@peramman.com', 'Peramman Admin', '+91 98421 00100', 'admin', CAST(NULL AS INTEGER)),
    ('seed_mgr_1', 'M01_karthik', 'karthik@peramman.com', 'Karthik R.', '+91 98400 22110', 'manager', (SELECT id FROM public.branches WHERE code = 'SVK_SPT' LIMIT 1))
) AS v(uid, login_id, email, name, phone, role, branch_id)
WHERE NOT EXISTS (SELECT 1 FROM public.users u WHERE u.login_id = v.login_id OR u.uid = v.uid)
ON CONFLICT DO NOTHING;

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
WHERE NOT EXISTS (SELECT 1 FROM public.users u WHERE u.login_id = 'COL-M01-04' OR u.uid = 'seed_col_1')
ON CONFLICT DO NOTHING;

INSERT INTO public.shops (
  code, name, owner_name, phone, address, area, pickup_hours, branch_id, manager_id, verified, status, created_at
)
SELECT
  v.code, v.name, v.owner_name, v.phone, v.address, 'Sivakasi', '09:00 AM – 08:00 PM',
  (SELECT id FROM public.branches WHERE code = 'SVK_SPT' LIMIT 1),
  (SELECT id FROM public.users WHERE login_id = 'M01_karthik' LIMIT 1),
  TRUE, 'Active', NOW()
FROM (
  VALUES
    ('SHP-SPT-01', 'Sri Murugan Crackers', 'Selvamani K.', '+91 98421 44510', '14 Bypass Rd, Sivakasi, TN 626123'),
    ('SHP-SPT-02', 'Lakshmi Fireworks Depot', 'Murugesan P.', '+91 98421 44520', '88 Anna Salai, Sivakasi, TN 626123')
) AS v(code, name, owner_name, phone, address)
WHERE NOT EXISTS (SELECT 1 FROM public.shops s WHERE s.code = v.code)
ON CONFLICT DO NOTHING;

INSERT INTO public.message_configs (
  manager_id, template_name, sms_whatsapp_both,
  trigger_order_placed, trigger_parcel_packed, trigger_dispatched,
  trigger_in_transit, trigger_reached_destination, trigger_delivered,
  template_body, updated_at
)
SELECT
  (SELECT id FROM public.users WHERE login_id = 'M01_karthik' LIMIT 1),
  'Default SMS / WhatsApp',
  TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, TRUE,
  'Peramman Parcel {TRACKING_ID} from {SHOP_NAME} to {RECEIVER_NAME} at {DESTINATION} is now {PARCEL_STATUS}.',
  NOW()
WHERE NOT EXISTS (SELECT 1 FROM public.message_configs);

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
