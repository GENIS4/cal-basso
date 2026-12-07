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

-- 5. Llista blanca de correus (mateix contingut que seguretat.sql)
-- 1. La llista de correus autoritzats (ningú la pot llegir des de la web)
create table if not exists acces(
  email text primary key,
  creat timestamptz default now()
);
alter table acces enable row level security;
revoke all on acces from anon, authenticated;

-- 2. Hi posem els usuaris que ja tens creats a Authentication > Users
insert into acces(email)
select lower(email) from auth.users where email is not null
on conflict do nothing;

-- 3. Comprovació: "és un correu de la llista?"
create or replace function es_autoritzat() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from acces where email = lower(auth.jwt() ->> 'email'))
$$;
revoke execute on function es_autoritzat() from public, anon;
grant execute on function es_autoritzat() to authenticated;

-- 4. Les regles d'accés ara demanen estar a la llista
drop policy if exists reserves_usuaris   on reserves;
drop policy if exists config_usuaris     on config;
drop policy if exists trimestres_usuaris on trimestres;
create policy reserves_usuaris   on reserves   for all to authenticated using (es_autoritzat()) with check (es_autoritzat());
create policy config_usuaris     on config     for all to authenticated using (es_autoritzat()) with check (es_autoritzat());
create policy trimestres_usuaris on trimestres for all to authenticated using (es_autoritzat()) with check (es_autoritzat());

-- 5. Emetre factures també ho demana
create or replace function emet_factura(p_id uuid, p_data date) returns text
language plpgsql security definer set search_path = public as $$
declare v_ser text; v_pre text; v_max int; v_num text; v_cur text;
begin
  if not es_autoritzat() then raise exception 'Sense permís per emetre factures'; end if;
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

-- 6. Mira el resultat: aquí han de sortir NOMÉS els teus correus
select email as correus_amb_acces from acces order by email;

-- Per donar accés a una persona nova (després de crear-la a Authentication > Users),
-- executa només aquesta línia canviant el correu:
--   insert into acces(email) values (lower('correu@exemple.com'));
-- Per treure-li l'accés:
--   delete from acces where email = lower('correu@exemple.com');

-- 6. Impost turístic (mateix contingut que impost.sql)
alter table config   add column if not exists taxa_turistica numeric(6,2) default 0; -- € per persona i nit
alter table reserves add column if not exists taxa_pn        numeric(6,2) default 0; -- import aplicat a cada reserva
notify pgrst, 'reload schema';

-- 7. Registre de viatgers (mateix contingut que viatgers.sql)

-- 1. Dades del contracte i menors a cada reserva
alter table reserves add column if not exists menors         int  default 0;
alter table reserves add column if not exists contracte      int;
alter table reserves add column if not exists data_contracte date;
alter table reserves add column if not exists hora_in        text;
alter table reserves add column if not exists hora_out       text;
alter table reserves add column if not exists pagament       text;
alter table reserves add column if not exists habitacions    int;
alter table reserves add column if not exists internet       boolean default false;

-- 2. Els viatgers de cada reserva (s'esborren sols si s'esborra la reserva)
create table if not exists viatgers(
  id           uuid primary key default gen_random_uuid(),
  reserva      uuid not null references reserves(id) on delete cascade,
  ordre        int  default 0,
  tipus_doc    text, doc text, suport text, data_exp date,
  nom          text, cognom1 text, cognom2 text, sexe text, naixement date,
  nacionalitat text, email text, parentiu text, tel text,
  adreca       text, pais text, provincia text, municipi text, localitat text, cp text,
  creat        timestamptz default now()
);
create index if not exists viatgers_reserva on viatgers(reserva);
alter table viatgers add column if not exists paga boolean default false; -- qui paga surt a la factura

-- 3. Només els correus autoritzats hi poden entrar
alter table viatgers enable row level security;
revoke all on viatgers from anon;
grant select, insert, update, delete on viatgers to authenticated;
drop policy if exists viatgers_usuaris on viatgers;
create policy viatgers_usuaris on viatgers for all to authenticated using (es_autoritzat()) with check (es_autoritzat());

notify pgrst, 'reload schema';
