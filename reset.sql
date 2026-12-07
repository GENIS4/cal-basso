-- Cal Bassó · POSADA EN MARXA: esborra totes les dades de prova i comprova que tot estigui a punt.
-- Supabase > SQL Editor > New query > enganxa-ho tot > Run.
-- ATENCIÓ: esborra per sempre reserves, factures, viatgers, despeses, rectificatives i els trimestres.
-- NO toca: les dades de qui factura (config) ni la llista de correus autoritzats (acces).
-- Després, la primera factura que facis serà la F2026-0001 i la primera rectificativa, la R2026-0001.

-- 1. Protecció: no es pot esborrar una reserva amb factura (s'ha d'anul·lar amb rectificativa)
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

-- 2. Buidar les dades de prova (la numeració surt de les factures que hi ha: en quedar buit, torna a 0001)
truncate table viatgers, rectificatives, despeses, trimestres, reserves restart identity;
notify pgrst, 'reload schema';

-- 3. Comprovació final: totes les files han de sortir amb ✅
with c(ordre, comprovacio, ok, detall) as (
  select 1, 'Taules creades', count(*) = 7, count(*) || ' de 7'
    from information_schema.tables where table_schema = 'public'
     and table_name in ('reserves','config','trimestres','acces','viatgers','despeses','rectificatives')
  union all
  select 2, 'Columnes noves (impost, viatgers, extres, justificant)', count(*) = 8, count(*) || ' de 8'
    from information_schema.columns where table_schema = 'public' and (table_name, column_name) in
     (('reserves','taxa_pn'),('reserves','menors'),('reserves','pagament'),('reserves','extres'),
      ('config','taxa_turistica'),('viatgers','paga'),('despeses','justificant'),('rectificatives','dades'))
  union all
  select 3, 'Funcions (accés, factura, rectificativa)', count(distinct proname) = 3, count(distinct proname) || ' de 3'
    from pg_proc where pronamespace = 'public'::regnamespace and proname in ('es_autoritzat','emet_factura','emet_rectificativa')
  union all
  select 4, 'Seguretat activada a totes les taules (RLS)', count(*) = 7, count(*) || ' de 7'
    from pg_class where relnamespace = 'public'::regnamespace and relrowsecurity
     and relname in ('reserves','config','trimestres','acces','viatgers','despeses','rectificatives')
  union all
  select 5, 'Les regles demanen estar a la llista de correus', count(*) = 5, count(*) || ' de 5'
    from pg_policies where schemaname = 'public' and qual like '%es_autoritzat%'
     and tablename in ('reserves','config','trimestres','viatgers','despeses')
  union all
  select 6, 'Correus autoritzats', count(*) > 0, coalesce(string_agg(email, ', '), 'cap!') from acces
  union all
  select 7, 'Usuaris creats que també són a la llista', not exists (select 1 from auth.users u where u.email is not null and lower(u.email) not in (select email from acces)),
    coalesce((select string_agg(email, ', ') from auth.users u where u.email is not null and lower(u.email) not in (select email from acces)), 'tots hi són')
  union all
  select 8, 'Dades de qui factura (nom, NIF, adreça)', coalesce(nullif(trim(nom),'') is not null and nullif(trim(nif),'') is not null and nullif(trim(adreca),'') is not null, false),
    coalesce(nom,'') || ' · ' || coalesce(nif,'') || ' · ' || coalesce(adreca,'') from config right join (select 1) x on config.id = 1
  union all
  select 9, 'Registres turístics de les dues cases', coalesce(nullif(trim(reg_pitxo),'') is not null and nullif(trim(reg_miquel),'') is not null, false),
    'Cal Pitxo: ' || coalesce(nullif(reg_pitxo,''),'—') || ' · Cal Miquel: ' || coalesce(nullif(reg_miquel,''),'—') from config right join (select 1) x on config.id = 1
  union all
  select 10, 'Impost turístic automàtic (tarifa oficial)', coalesce(taxa_turistica, 0) = 0,
    case when coalesce(taxa_turistica,0) = 0 then 'oficial (1,75 € i 2,50 € des de l''1/04/2027)' else 'manual: ' || taxa_turistica || ' € (buida-ho si vols l''oficial)' end
    from config right join (select 1) x on config.id = 1
  union all
  select 11, 'Dades de prova esborrades', (select count(*) from reserves) + (select count(*) from viatgers) + (select count(*) from despeses) + (select count(*) from rectificatives) + (select count(*) from trimestres) = 0, 'tot a 0'
  union all
  select 12, 'Protecció de factures emeses', exists (select 1 from pg_trigger where tgname = 'reserves_no_esborrar_facturada'), 'no es poden esborrar'
)
select case when ok then '✅' else '❌' end as "Estat", comprovacio as "Comprovació", detall as "Detall" from c order by ordre;
