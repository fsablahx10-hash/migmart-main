-- MigMart initial schema
-- Run in Supabase Dashboard → SQL Editor, or: psql <connection-string> -f supabase/schema.sql

create extension if not exists "pgcrypto";

-- ── profiles ────────────────────────────────────────────────────────────────

create table if not exists public.profiles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users (id) on delete cascade,
  display_name text,
  avatar_url text,
  points integer not null default 0,
  tier text not null default 'Bronze',
  spins_available integer not null default 1,
  last_spin_date date,
  onboarding_completed boolean not null default false,
  onboarding_completed_at timestamptz,
  preferred_categories text[] default '{}',
  is_admin boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists profiles_points_idx on public.profiles (points desc);
create index if not exists profiles_user_id_idx on public.profiles (user_id);

-- ── user_events ─────────────────────────────────────────────────────────────

create table if not exists public.user_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  event_type text not null,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists user_events_user_id_idx on public.user_events (user_id);
create index if not exists user_events_created_at_idx on public.user_events (created_at desc);

-- ── spin_events ─────────────────────────────────────────────────────────────

create table if not exists public.spin_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  reward_points integer not null,
  reward_type text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists spin_events_user_id_idx on public.spin_events (user_id);

-- ── point_ledger ────────────────────────────────────────────────────────────

create table if not exists public.point_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  points_change integer not null,
  reason text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists point_ledger_user_id_idx on public.point_ledger (user_id);
create index if not exists point_ledger_created_at_idx on public.point_ledger (created_at desc);

-- ── achievements ────────────────────────────────────────────────────────────

create table if not exists public.achievements (
  id uuid primary key default gen_random_uuid(),
  key text not null unique,
  title text not null,
  description text not null,
  points_reward integer not null default 0,
  created_at timestamptz not null default now()
);

-- ── user_achievements ───────────────────────────────────────────────────────

create table if not exists public.user_achievements (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  achievement_id uuid not null references public.achievements (id) on delete cascade,
  unlocked_at timestamptz not null default now(),
  metadata jsonb not null default '{}'::jsonb,
  unique (user_id, achievement_id)
);

create index if not exists user_achievements_user_id_idx
  on public.user_achievements (user_id);

-- ── seed achievements ───────────────────────────────────────────────────────

insert into public.achievements (key, title, description, points_reward)
values
  ('first_spin', 'First Spin', 'Spun the wheel for the first time.', 0),
  ('big_spin', 'Big Win', 'Won 120+ points in a single spin.', 0),
  ('first_redemption', 'Reward Hunter', 'Redeemed points for the first time.', 0),
  ('first_purchase', 'First Purchase', 'Completed your first checkout.', 0),
  ('big_spender', 'Big Spender', 'Spent GHC 200+ in a single order.', 0),
  ('regular_shopper', 'Regular Shopper', 'Completed 3 or more checkouts.', 0),
  ('silver_member', 'Silver Member', 'Reached Silver tier.', 0),
  ('gold_member', 'Gold Member', 'Reached Gold tier.', 0),
  ('vip_member', 'VIP Member', 'Reached VIP tier.', 0),
  ('referral_master', 'Referral Master', 'Referred 1 or more friends to MigMart.', 0),
  ('challenge_master', 'Challenge Master', 'Completed 3 challenges.', 0)
on conflict (key) do nothing;

-- ── auto-create profile on signup ───────────────────────────────────────────

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (user_id, display_name)
  values (
    new.id,
    coalesce(
      new.raw_user_meta_data ->> 'display_name',
      split_part(new.email, '@', 1),
      'Shopper'
    )
  )
  on conflict (user_id) do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;

create trigger on_auth_user_created
  after insert on auth.users
  for each row
  execute function public.handle_new_user();

-- Backfill profiles for users created before this migration.
insert into public.profiles (user_id, display_name)
select
  id,
  coalesce(
    raw_user_meta_data ->> 'display_name',
    split_part(email, '@', 1),
    'Shopper'
  )
from auth.users
on conflict (user_id) do nothing;

-- ── updated_at trigger ──────────────────────────────────────────────────────

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists profiles_set_updated_at on public.profiles;

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row
  execute function public.set_updated_at();

-- ── unlock_achievement RPC ──────────────────────────────────────────────────

create or replace function public.unlock_achievement(p_key text, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_achievement_id uuid;
begin
  if p_user_id is distinct from auth.uid() then
    raise exception 'Not authorized to unlock achievements for another user';
  end if;

  select id
  into v_achievement_id
  from public.achievements
  where key = p_key;

  if v_achievement_id is null then
    return;
  end if;

  insert into public.user_achievements (user_id, achievement_id)
  values (p_user_id, v_achievement_id)
  on conflict (user_id, achievement_id) do nothing;
end;
$$;

grant execute on function public.unlock_achievement(text, uuid) to authenticated;

-- ── row level security ──────────────────────────────────────────────────────

alter table public.profiles enable row level security;
alter table public.user_events enable row level security;
alter table public.spin_events enable row level security;
alter table public.point_ledger enable row level security;
alter table public.achievements enable row level security;
alter table public.user_achievements enable row level security;

-- profiles
drop policy if exists "Profiles are viewable by authenticated users" on public.profiles;
create policy "Profiles are viewable by authenticated users"
  on public.profiles
  for select
  to authenticated
  using (true);

drop policy if exists "Users can insert their own profile" on public.profiles;
create policy "Users can insert their own profile"
  on public.profiles
  for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "Users can update their own profile" on public.profiles;
create policy "Users can update their own profile"
  on public.profiles
  for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- user_events
drop policy if exists "Authenticated users can view events" on public.user_events;
create policy "Authenticated users can view events"
  on public.user_events
  for select
  to authenticated
  using (true);

drop policy if exists "Users can insert their own events" on public.user_events;
create policy "Users can insert their own events"
  on public.user_events
  for insert
  to authenticated
  with check (auth.uid() = user_id);

-- spin_events
drop policy if exists "Users can view their own spin events" on public.spin_events;
create policy "Users can view their own spin events"
  on public.spin_events
  for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users can insert their own spin events" on public.spin_events;
create policy "Users can insert their own spin events"
  on public.spin_events
  for insert
  to authenticated
  with check (auth.uid() = user_id);

-- point_ledger
drop policy if exists "Users can view their own ledger entries" on public.point_ledger;
create policy "Users can view their own ledger entries"
  on public.point_ledger
  for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users can insert their own ledger entries" on public.point_ledger;
create policy "Users can insert their own ledger entries"
  on public.point_ledger
  for insert
  to authenticated
  with check (auth.uid() = user_id);

-- achievements (reference data)
drop policy if exists "Achievements are viewable by authenticated users" on public.achievements;
create policy "Achievements are viewable by authenticated users"
  on public.achievements
  for select
  to authenticated
  using (true);

-- user_achievements
drop policy if exists "Users can view their own achievements" on public.user_achievements;
create policy "Users can view their own achievements"
  on public.user_achievements
  for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users can insert their own achievements" on public.user_achievements;
create policy "Users can insert their own achievements"
  on public.user_achievements
  for insert
  to authenticated
  with check (auth.uid() = user_id);

-- ── realtime (admin dashboard live updates) ─────────────────────────────────

alter table public.profiles replica identity full;
alter table public.user_events replica identity full;

do $$
begin
  alter publication supabase_realtime add table public.profiles;
exception
  when duplicate_object then null;
end $$;

do $$
begin
  alter publication supabase_realtime add table public.user_events;
exception
  when duplicate_object then null;
end $$;
