-- Eine generische Tabelle für alle Daten (Training V1, Ernährung V2 ohne Migration).
-- kind: session | set | week | supp_day | settings | supplements
-- V2 geplant: meal_plan | shopping_list | food_log | body_weight
create table if not exists public.records (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  id text not null,
  kind text not null,
  day date,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null,
  deleted boolean not null default false,
  server_at timestamptz not null default clock_timestamp(),
  primary key (user_id, id)
);
create index if not exists records_user_server on public.records (user_id, server_at);
create index if not exists records_user_kind_day on public.records (user_id, kind, day);

alter table public.records enable row level security;
-- Ohne Login (Rolle anon) keinerlei Zugriff, zusätzlich zu RLS.
revoke all on public.records from anon;
drop policy if exists "own rows" on public.records;
create policy "own rows" on public.records for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- Letzter Schreibzugriff gewinnt (nach updated_at des Geräts); server_at für den Abgleich.
create or replace function public.records_lww() returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.updated_at < old.updated_at then
    return null;
  end if;
  new.server_at := clock_timestamp();
  return new;
end $$;
drop trigger if exists records_lww on public.records;
create trigger records_lww before insert or update on public.records
  for each row execute function public.records_lww();

-- Keepalive (23.11.2026): Supabase Free pausiert Projekte nach 7 Tagen ohne Aktivität.
-- Die GitHub Action "Keepalive" ruft alle 2 Tage diese Funktion auf. Sie liest keine Daten.
create or replace function public.keepalive() returns timestamptz
  language sql stable security invoker set search_path = '' as $$ select now() $$;
revoke all on function public.keepalive() from public;
grant execute on function public.keepalive() to anon, authenticated;

-- 07.12.2026: Der reine Lese-Ping hat die Pause am ~01.12. nicht verhindert.
-- Neu: keepalive() schreibt bei jedem Aufruf einen Zeitstempel (echte Datenbank-Aktivität).
-- Die Tabelle enthält nur diese eine Zeile, keine persönlichen Daten; ohne Login kein direkter Zugriff.
create table if not exists public.heartbeat (id int primary key, at timestamptz not null);
alter table public.heartbeat enable row level security;
revoke all on public.heartbeat from anon, authenticated;
drop function if exists public.keepalive();
create function public.keepalive() returns timestamptz
  language sql volatile security definer set search_path = '' as $$
  insert into public.heartbeat (id, at) values (1, now())
    on conflict (id) do update set at = excluded.at
  returning at $$;
revoke all on function public.keepalive() from public;
grant execute on function public.keepalive() to anon, authenticated;
