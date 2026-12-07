# Cal Bassó

Web privada per portar les reserves i les factures de Cal Pitxo i Cal Miquel (IVA del 10% per a estades fins a 30 nits, resum trimestral del model 303).

- `index.html`: la web. S'allotja a GitHub Pages.
- `supabase.sql`: crea les taules i les regles d'accés a Supabase. S'executa una vegada a l'SQL Editor.

Les dades i l'inici de sessió són a Supabase (UE). Al codi només hi ha la clau pública: sense iniciar sessió no es veu cap dada. Els usuaris es creen a Supabase, a Authentication > Users.
