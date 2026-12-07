-- Cal Bassó · Despeses, línies extra i factures rectificatives
-- Supabase > SQL Editor > New query > enganxa-ho tot > Run.

-- 1. Línies extra de cada reserva (neteja, altres serveis), amb l'IVA inclòs
alter table reserves add column if not exists extres jsonb default '[]'::jsonb;

-- 2. Registre de despeses (factures que reps: comissions, neteja, subministraments…)
create table if not exists despeses(
  id        uuid primary key default gen_random_uuid(),
  data      date not null,
  proveidor text,
  concepte  text,
  apt       text,                         -- pitxo, miquel o comu
  base      numeric(10,2) not null default 0,
  tipus_iva numeric(5,2)  not null default 21,
  iva       numeric(10,2) not null default 0,
  inversio  boolean default false,        -- inversió del subjecte passiu (l'IVA l'autoliquides tu)
  creat     timestamptz default now()
);
-- Enllaç al justificant (PDF o foto) desat a Google Drive
alter table despeses add column if not exists justificant text;
alter table despeses enable row level security;
revoke all on despeses from anon;
grant select, insert, update, delete on despeses to authenticated;
drop policy if exists despeses_usuaris on despeses;
create policy despeses_usuaris on despeses for all to authenticated using (es_autoritzat()) with check (es_autoritzat());

-- 3. Factures rectificatives (anul·len una factura emesa; la reserva es pot tornar a facturar)
create table if not exists rectificatives(
  id               uuid primary key default gen_random_uuid(),
  numero           text unique not null,   -- R2026-0001
  data             date not null,
  reserva          uuid references reserves(id) on delete set null,
  factura_original text not null,
  data_original    date not null,
  motiu            text,
  dades            jsonb not null,          -- còpia de la factura original (client, imports…)
  creat            timestamptz default now()
);
alter table rectificatives enable row level security;
revoke all on rectificatives from anon;
grant select on rectificatives to authenticated;
drop policy if exists rectificatives_llegir on rectificatives;
create policy rectificatives_llegir on rectificatives for select to authenticated using (es_autoritzat());

-- 4. La numeració de factures no reutilitza mai un número anul·lat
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
  select coalesce(max(n), 0) into v_max from (
    select substring(factura from length(v_pre) + 1)::int as n from reserves where factura like v_pre || '%'
    union all
    select substring(factura_original from length(v_pre) + 1)::int from rectificatives where factura_original like v_pre || '%'
  ) t;
  v_num := v_pre || lpad((v_max + 1)::text, 4, '0');
  update reserves set factura = v_num, data_factura = p_data where id = p_id;
  return v_num;
end $$;
revoke execute on function emet_factura(uuid, date) from public, anon;
grant execute on function emet_factura(uuid, date) to authenticated;

-- 5. Emetre una rectificativa: numera R<any>-0001, guarda la còpia i desbloqueja la reserva
create or replace function emet_rectificativa(p_id uuid, p_data date, p_motiu text, p_dades jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare v_fac text; v_dfac date; v_pre text; v_max int; v_num text;
begin
  if not es_autoritzat() then raise exception 'Sense permís'; end if;
  perform pg_advisory_xact_lock(4242);
  select factura, data_factura into v_fac, v_dfac from reserves where id = p_id for update;
  if v_fac is null then raise exception 'La reserva no té factura'; end if;
  v_pre := 'R' || extract(year from p_data)::int || '-';
  select coalesce(max(substring(numero from length(v_pre) + 1)::int), 0) into v_max from rectificatives where numero like v_pre || '%';
  v_num := v_pre || lpad((v_max + 1)::text, 4, '0');
  insert into rectificatives(numero, data, reserva, factura_original, data_original, motiu, dades)
    values (v_num, p_data, p_id, v_fac, v_dfac, p_motiu, p_dades);
  update reserves set factura = null, data_factura = null where id = p_id;
  return v_num;
end $$;
revoke execute on function emet_rectificativa(uuid, date, text, jsonb) from public, anon;
grant execute on function emet_rectificativa(uuid, date, text, jsonb) to authenticated;

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and tablename='despeses') then
    alter publication supabase_realtime add table public.despeses;
  end if;
end $$;
notify pgrst, 'reload schema';
