-- ============================================================================
-- 004_verify_migration.sql — Read-Only Supabase Migration Verification Checklist
-- Run inside Supabase Dashboard -> SQL Editor after applying migrations.
-- ============================================================================

-- 1. Expect all 10 application tables in public schema
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'public'
  AND table_type = 'BASE TABLE'
ORDER BY table_name;

-- 2. Expect rowsecurity = true on all 10 tables
SELECT c.relname AS table_name, c.relrowsecurity AS rls_enabled
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind = 'r'
ORDER BY c.relname;

-- 3. Expect 0 rows (anon/authenticated/PUBLIC must have zero direct table access)
SELECT grantee, table_name, privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND grantee IN ('PUBLIC', 'anon', 'authenticated')
ORDER BY grantee, table_name;

-- 4. Verify foreign keys
SELECT conrelid::regclass::text AS table_name, conname, pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE connamespace = 'public'::regnamespace
  AND contype = 'f'
ORDER BY table_name, conname;

-- 5. Verify row counts
SELECT 'branches' AS tbl, COUNT(*) AS rows FROM public.branches
UNION ALL SELECT 'users', COUNT(*) FROM public.users
UNION ALL SELECT 'shops', COUNT(*) FROM public.shops
UNION ALL SELECT 'hubs', COUNT(*) FROM public.hubs
UNION ALL SELECT 'parcels', COUNT(*) FROM public.parcels
UNION ALL SELECT 'parcel_events', COUNT(*) FROM public.parcel_events
UNION ALL SELECT 'pricing_config', COUNT(*) FROM public.pricing_config
UNION ALL SELECT 'message_configs', COUNT(*) FROM public.message_configs
UNION ALL SELECT 'notifications', COUNT(*) FROM public.notifications
UNION ALL SELECT 'password_resets', COUNT(*) FROM public.password_resets;
