-- ============================================================================
-- NETTOYAGE : supprime les lignes ecrites avec des accents corrompus (session sans PGCLIENTENCODING=UTF8).
-- A executer UNE FOIS, avec $env:PGCLIENTENCODING = "UTF8", AVANT de relancer 10_charger_dimensions.sql.
-- Seules les lignes « Indeterminee » de dim_espece_race (code_race NULL) sont concernees ; aucun fait n'existe encore.
-- ============================================================================
\echo --- lignes corrompues avant nettoyage (deux caracteres non ASCII consecutifs)
SELECT espece_race_sk, espece, race FROM dwh.dim_espece_race WHERE race ~ '[^ -~][^ -~]';
SELECT aliment_sk, code_aliment, type_aliment FROM dwh.dim_aliment WHERE type_aliment ~ '[^ -~][^ -~]';

DELETE FROM dwh.dim_espece_race WHERE race ~ '[^ -~][^ -~]' AND espece_race_sk > 0;
UPDATE dwh.dim_aliment SET type_aliment = NULL WHERE type_aliment ~ '[^ -~][^ -~]';
\echo --- apres nettoyage : doit afficher 0 ligne ci-dessus ; relancer maintenant 10_charger_dimensions.sql
