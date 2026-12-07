-- Cal Bassó · Registre de viatgers i menors
-- Supabase > SQL Editor > New query > enganxa-ho tot > Run.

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
