-- Cal Bassó · Reforç de seguretat: llista blanca de correus
-- Supabase > SQL Editor > New query > enganxa-ho tot > Run.
-- Encara que algú aconseguís crear-se un usuari, no veurà res si el seu correu no és en aquesta llista.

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
