-- Esquema de Sondea. Ejecutar en el SQL Editor de Supabase.

create table if not exists public.catches (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  lat double precision not null,
  lng double precision not null,
  created_at timestamptz not null,
  species text,
  weight_kg double precision,
  bait text,
  note text
);

create table if not exists public.waypoints (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  lat double precision not null,
  lng double precision not null
);

alter table public.catches enable row level security;
alter table public.waypoints enable row level security;

-- Cada usuario solo ve y modifica lo suyo.
create policy "catches_own" on public.catches
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "waypoints_own" on public.waypoints
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create index if not exists catches_user_idx on public.catches(user_id);
create index if not exists waypoints_user_idx on public.waypoints(user_id);

-- Si ya tenías la tabla creada de antes:
alter table public.catches add column if not exists note text;

-- Sondas de profundidad (para generar isobatas)
create table if not exists public.soundings (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  reservoir_id text not null,
  lat double precision not null,
  lng double precision not null,
  depth_m double precision not null,
  created_at timestamptz not null
);
alter table public.soundings enable row level security;
create policy "soundings_own" on public.soundings
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
create index if not exists soundings_user_idx on public.soundings(user_id);
