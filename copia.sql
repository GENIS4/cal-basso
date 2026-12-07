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

-- 3. Aquesta és la clau que has de copiar a l'Apps Script
select clau as "Copia aquesta clau a l'Apps Script (CLAU_COPIA)" from copia_clau;
