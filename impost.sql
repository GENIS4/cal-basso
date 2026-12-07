-- Cal Bassó · Impost turístic
-- Supabase > SQL Editor > New query > enganxa-ho tot > Run.
alter table config   add column if not exists taxa_turistica numeric(6,2) default 0; -- € per persona i nit
alter table reserves add column if not exists taxa_pn        numeric(6,2) default 0; -- import aplicat a cada reserva
notify pgrst, 'reload schema';
