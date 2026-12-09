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


-- =====================================================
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

-- =====================================================
-- Protecció: una reserva amb factura emesa no es pot esborrar
-- (primer s'ha d'anul·lar amb una factura rectificativa). Així la numeració no es trenca mai.
create or replace function no_esborrar_facturada() returns trigger
language plpgsql as $$
begin
  if old.factura is not null then
    raise exception 'La reserva té la factura % emesa: primer anul·la-la amb una factura rectificativa', old.factura;
  end if;
  return old;
end $$;
drop trigger if exists reserves_no_esborrar_facturada on reserves;
create trigger reserves_no_esborrar_facturada before delete on reserves
  for each row execute function no_esborrar_facturada();
notify pgrst, 'reload schema';


-- =====================================================
-- Cal Bassó · Còpia de seguretat cada nit a Google Drive
-- Supabase > SQL Editor > New query > enganxa-ho tot > Run.
-- Al final surt la CLAU: copia-la a l'Apps Script (Propietats de l'script > CLAU_COPIA).
-- Es pot tornar a executar: la clau no canvia.

-- 1. Clau secreta que només coneixen Supabase i el teu Apps Script (ningú la pot llegir des de la web)
create table if not exists copia_clau(
  id    int primary key default 1 check (id = 1),
  clau  text not null
);
alter table copia_clau enable row level security;
revoke all on copia_clau from anon, authenticated;
insert into copia_clau(id, clau) values (1, replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')) on conflict (id) do nothing;

-- 2. La funció que torna totes les dades, només si li donen la clau correcta
create or replace function copia_seguretat(p_clau text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if p_clau is null or not exists (select 1 from copia_clau where clau = p_clau) then
    raise exception 'Clau incorrecta';
  end if;
  return jsonb_build_object(
    'data',           now(),
    'config',         (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from config t),
    'reserves',       (select coalesce(jsonb_agg(to_jsonb(t) order by t.entrada), '[]') from reserves t),
    'viatgers',       (select coalesce(jsonb_agg(to_jsonb(t) order by t.reserva, t.ordre), '[]') from viatgers t),
    'despeses',       (select coalesce(jsonb_agg(to_jsonb(t) order by t.data), '[]') from despeses t),
    'rectificatives', (select coalesce(jsonb_agg(to_jsonb(t) order by t.numero), '[]') from rectificatives t),
    'trimestres',     (select coalesce(jsonb_agg(to_jsonb(t) order by t.clau), '[]') from trimestres t),
    'acces',          (select coalesce(jsonb_agg(email order by email), '[]') from acces)
  );
end $$;
revoke execute on function copia_seguretat(text) from public, authenticated;
grant execute on function copia_seguretat(text) to anon;
notify pgrst, 'reload schema';



-- =====================================================
-- Cal Bassó · Formulari per als hostes (enllaç públic per WhatsApp, correu o el xat d'Airbnb)
-- Supabase > SQL Editor > New query > enganxa-ho tot > Run. Es pot tornar a executar.

-- 1. Cada reserva té un enllaç secret propi, i sabem si l'han creat o omplert des del formulari
alter table reserves add column if not exists form_token      uuid default gen_random_uuid();
update reserves set form_token = gen_random_uuid() where form_token is null;
create unique index if not exists reserves_form_token on reserves(form_token);
alter table reserves add column if not exists formulari_rebut timestamptz;
alter table reserves add column if not exists origen          text default 'web';
alter table reserves add column if not exists form_enviat     timestamptz; -- quan Genis va enviar l'enllaç al client

-- 2. Informació que pot veure el formulari: el nom de qui factura i, amb l'enllaç d'una reserva, la casa i les dates
create or replace function formulari_info(p_token uuid default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'responsable', (select nom from config where id = 1),
    'reserva', (select jsonb_build_object('apt', apt, 'entrada', entrada, 'sortida', sortida, 'hostes', hostes, 'enviat', formulari_rebut is not null,
                  -- Un cop enviat, el client pot tornar a veure les dades (només lectura) amb el mateix enllaç
                  'viatgers', case when formulari_rebut is not null then
                     (select coalesce(jsonb_agg(jsonb_build_object('nom', v.nom, 'c1', v.cognom1, 'c2', v.cognom2, 'tdoc', v.tipus_doc, 'doc', v.doc,
                        'sexe', v.sexe, 'naix', v.naixement, 'nac', v.nacionalitat, 'email', v.email, 'tel', v.tel, 'par', v.parentiu,
                        'adr', v.adreca, 'cp', v.cp, 'loc', v.localitat, 'pais', v.pais) order by v.ordre), '[]'::jsonb)
                        from viatgers v where v.reserva = reserves.id) end)
                from reserves where p_token is not null and form_token = p_token));
$$;
revoke execute on function formulari_info(uuid) from public;
grant execute on function formulari_info(uuid) to anon, authenticated;

-- 3. Enviar el formulari: crea la reserva (o omple la que ja hi ha amb les mateixes dates) i hi desa els viatgers
create or replace function formulari_enviar(p_apt text, p_entrada date, p_sortida date, p_viatgers jsonb, p_token uuid default null)
returns text language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_fac text; v_ent date; v_n int; v_t jsonb;
begin
  if jsonb_typeof(p_viatgers) <> 'array' or jsonb_array_length(p_viatgers) < 1 or jsonb_array_length(p_viatgers) > 12 then
    raise exception 'FORM: viatgers';
  end if;
  v_t := p_viatgers -> 0;
  if coalesce(trim(v_t ->> 'nom'), '') = '' or coalesce(trim(v_t ->> 'c1'), '') = '' or coalesce(trim(v_t ->> 'doc'), '') = ''
     or coalesce(trim(v_t ->> 'email'), '') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]{2,}$' then
    raise exception 'FORM: falten dades';
  end if;
  perform pg_advisory_xact_lock(4243);
  -- Cada client té l'enllaç de la seva reserva: sense enllaç vàlid no es desa res
  if p_token is null then raise exception 'FORM: enllaç'; end if;
  if p_token is not null then
    select id, factura, entrada into v_id, v_fac, v_ent from reserves where form_token = p_token for update;
    if not found then raise exception 'FORM: enllaç'; end if;
    -- Enllaç d'un sol ús: un cop enviat ja no es pot tornar a enviar (Genis el pot reobrir des de la web)
    if exists (select 1 from reserves where id = v_id and formulari_rebut is not null) then raise exception 'FORM: ja enviat'; end if;
    -- El formulari ha de portar exactament les persones de la reserva
    if jsonb_array_length(p_viatgers) <> coalesce((select hostes from reserves where id = v_id), jsonb_array_length(p_viatgers)) then
      raise exception 'FORM: persones';
    end if;
  else
    if p_apt not in ('pitxo', 'miquel') or p_entrada is null or p_sortida is null or p_sortida <= p_entrada
       or p_entrada < current_date - 1 or p_entrada > current_date + 730 or p_sortida - p_entrada > 90 then
      raise exception 'FORM: dates';
    end if;
    -- Si ja hi ha una reserva amb aquestes dates (p. ex. entrada des d'Airbnb) i encara no té formulari, s'omple aquesta
    select id, factura, entrada into v_id, v_fac, v_ent from reserves
      where apt = p_apt and entrada = p_entrada and sortida = p_sortida and formulari_rebut is null limit 1 for update;
    if not found then
      if exists (select 1 from reserves where apt = p_apt and entrada < p_sortida and sortida > p_entrada) then
        raise exception 'FORM: ocupat';
      end if;
      if (select count(*) from reserves where origen = 'formulari' and creat > now() - interval '1 day') >= 20 then
        raise exception 'FORM: massa';
      end if;
      insert into reserves(apt, entrada, sortida, hostes, total, origen)
        values (p_apt, p_entrada, p_sortida, jsonb_array_length(p_viatgers), 0, 'formulari')
        returning id, factura, entrada into v_id, v_fac, v_ent;
    end if;
  end if;

  delete from viatgers where reserva = v_id;
  insert into viatgers(reserva, ordre, paga, tipus_doc, doc, nom, cognom1, cognom2, sexe, naixement, nacionalitat,
                       email, tel, parentiu, adreca, pais, provincia, municipi, localitat, cp)
  select v_id, (o - 1)::int, o = 1, left(x ->> 'tdoc', 40), left(upper(trim(x ->> 'doc')), 40), left(trim(x ->> 'nom'), 80),
         left(trim(x ->> 'c1'), 80), left(trim(x ->> 'c2'), 80), left(x ->> 'sexe', 20), nullif(x ->> 'naix', '')::date,
         left(trim(x ->> 'nac'), 60), left(trim(x ->> 'email'), 120), left(trim(x ->> 'tel'), 40), left(x ->> 'par', 40),
         left(trim(x ->> 'adr'), 200), left(trim(x ->> 'pais'), 60), left(trim(x ->> 'prov'), 60), left(trim(x ->> 'loc'), 80),
         left(trim(x ->> 'loc'), 80), left(trim(x ->> 'cp'), 12)
    from jsonb_array_elements(p_viatgers) with ordinality as e(x, o);

  select count(*) into v_n from viatgers where reserva = v_id;
  if v_fac is null then
    update reserves set
      nom     = concat_ws(' ', trim(v_t ->> 'nom'), nullif(trim(v_t ->> 'c1'), ''), nullif(trim(v_t ->> 'c2'), '')),
      doc     = upper(trim(v_t ->> 'doc')),
      pais    = nullif(trim(v_t ->> 'nac'), ''),
      adreca  = nullif(concat_ws(', ', nullif(trim(v_t ->> 'adr'), ''),
                  nullif(concat_ws(' ', nullif(trim(v_t ->> 'cp'), ''), nullif(trim(v_t ->> 'loc'), '')), ''),
                  case when lower(coalesce(trim(v_t ->> 'pais'), '')) not in ('', 'espanya', 'españa', 'spain', 'espagne') then trim(v_t ->> 'pais') end), ''),
      email   = nullif(trim(v_t ->> 'email'), ''),
      tel     = nullif(trim(v_t ->> 'tel'), ''),
      hostes  = v_n,
      menors  = (select count(*) from viatgers where reserva = v_id and naixement > v_ent - interval '17 years'),
      formulari_rebut = now()
    where id = v_id;
  else
    update reserves set formulari_rebut = now() where id = v_id;
  end if;
  return 'ok';
end $$;
revoke execute on function formulari_enviar(text, date, date, jsonb, uuid) from public;
grant execute on function formulari_enviar(text, date, date, jsonb, uuid) to anon, authenticated;
notify pgrst, 'reload schema';
