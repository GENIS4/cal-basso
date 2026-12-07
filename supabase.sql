-- Cal Bassó · Reserves i factures de Cal Pitxo i Cal Miquel
-- Com fer-ho servir: Supabase > SQL Editor > New query > enganxa-ho tot > Run.
-- Es pot tornar a executar sense perill: no esborra cap dada.
-- Accés: només els usuaris que has creat a Authentication > Users poden llegir i escriure.

-- 1. Taules ---------------------------------------------------------------
create table if not exists reserves(
  id           uuid primary key default gen_random_uuid(),
  apt          text not null check (apt in ('pitxo','miquel')),
  entrada      date not null,
  sortida      date not null check (sortida > entrada),
  nom          text,
  doc          text,
  pais         text,
  adreca       text,
  email        text,
  tel          text,
  hostes       int default 1,
  total        numeric(10,2) not null default 0,
  iva_inclos   boolean default true,
  factura      text unique,
  data_factura date,
  creat        timestamptz default now()
);

create table if not exists config(
  id         int primary key default 1 check (id = 1),
  nom        text,
  nif        text,
  adreca     text,
  serie      text default 'F',
  reg_pitxo  text,
  reg_miquel text
);

create table if not exists trimestres(
  clau     text primary key,          -- p. ex. 2026-T4
  suportat numeric(10,2) default 0    -- IVA suportat deduïble
);

-- 2. Regles d'accés: sense iniciar sessió no es veu ni es toca res ----------
alter table reserves   enable row level security;
alter table config     enable row level security;
alter table trimestres enable row level security;

revoke all on reserves, config, trimestres from anon;
grant select, insert, update, delete on reserves, config, trimestres to authenticated;

drop policy if exists reserves_usuaris   on reserves;
drop policy if exists config_usuaris     on config;
drop policy if exists trimestres_usuaris on trimestres;
create policy reserves_usuaris   on reserves   for all to authenticated using (true) with check (true);
create policy config_usuaris     on config     for all to authenticated using (true) with check (true);
create policy trimestres_usuaris on trimestres for all to authenticated using (true) with check (true);

-- 3. Numeració de factures correlativa i sense duplicats ----------------------
create or replace function emet_factura(p_id uuid, p_data date) returns text
language plpgsql security definer set search_path = public as $$
declare v_ser text; v_pre text; v_max int; v_num text; v_cur text;
begin
  if auth.uid() is null then raise exception 'Cal iniciar sessió per emetre factures'; end if;
  perform pg_advisory_xact_lock(4242);
  select factura into v_cur from reserves where id = p_id for update;
  if not found then raise exception 'Reserva inexistent'; end if;
  if v_cur is not null then return v_cur; end if;
  select coalesce(nullif(trim(serie), ''), 'F') into v_ser from config where id = 1;
  v_ser := coalesce(v_ser, 'F');
  v_pre := v_ser || extract(year from p_data)::int || '-';
  select coalesce(max(substring(factura from length(v_pre) + 1)::int), 0) into v_max
    from reserves where factura like v_pre || '%';
  v_num := v_pre || lpad((v_max + 1)::text, 4, '0');
  update reserves set factura = v_num, data_factura = p_data where id = p_id;
  return v_num;
end $$;
revoke execute on function emet_factura(uuid, date) from public, anon;
grant execute on function emet_factura(uuid, date) to authenticated;

-- 4. Canvis en directe entre usuaris -----------------------------------------
do $$
declare t text;
begin
  foreach t in array array['reserves','config','trimestres'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
