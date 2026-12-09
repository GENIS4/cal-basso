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
