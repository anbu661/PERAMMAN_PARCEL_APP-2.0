-- ============================================================================
-- 003_integrity_and_performance_indexes.sql
-- Additive, non-destructive migration for already-provisioned Supabase databases
-- (such as databases initialized via 000_complete_supabase_setup.sql or migrate.py).
-- Do NOT run without confirmation on production.
-- ============================================================================

BEGIN;

-- 1. Self-referential FK for users.manager_id -> users.id (NOT VALID avoids table lock; safe if legacy rows exist)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.users'::regclass
      AND conname = 'users_manager_id_fkey'
  ) THEN
    ALTER TABLE public.users
      ADD CONSTRAINT users_manager_id_fkey
      FOREIGN KEY (manager_id) REFERENCES public.users (id) ON DELETE SET NULL NOT VALID;
  END IF;
END $$;

-- 2. Helpful lookup & dashboard composite indexes
CREATE INDEX IF NOT EXISTS ix_users_manager_id ON public.users (manager_id);
CREATE INDEX IF NOT EXISTS ix_users_role_status ON public.users (role, status);
CREATE INDEX IF NOT EXISTS ix_parcels_branch_status ON public.parcels (branch_id, status);
CREATE INDEX IF NOT EXISTS ix_parcels_collector_status ON public.parcels (collector_id, status);
CREATE INDEX IF NOT EXISTS ix_parcels_created_at_desc ON public.parcels (created_at DESC);
CREATE INDEX IF NOT EXISTS ix_message_configs_manager_id ON public.message_configs (manager_id);
CREATE INDEX IF NOT EXISTS ix_notifications_role_user_created ON public.notifications (role, user_id, created_at DESC);

-- 3. Ensure Supabase RLS and least-privilege grants remain enforced
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon, authenticated;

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
