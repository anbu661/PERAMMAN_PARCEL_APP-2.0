-- 001_supabase_auth.sql
-- Apply after creating the ORM schema with `python migrate.py`.
-- Run as the postgres owner in Supabase SQL Editor.

BEGIN;

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS supabase_auth_id TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS ix_users_supabase_auth_id
  ON public.users (supabase_auth_id)
  WHERE supabase_auth_id IS NOT NULL;

-- Data access is through FastAPI; the Flutter client uses Supabase Auth only.
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated;

-- RLS is defense in depth. FastAPI's private database connection enforces application RBAC.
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
