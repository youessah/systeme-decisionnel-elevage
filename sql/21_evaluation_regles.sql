-- ============================================================================
-- EVALUATION DES REGLES DE QUALITE : defauts injectes (verite) contre defauts detectes par l'ETL
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/21_evaluation_regles.sql
-- A lancer APRES  SELECT * FROM audit.controler_qualite(<batch>);
-- La table de verite (fichiers data/generated/pilotes/defauts_*.csv) ne sert QU'A MESURER la detection :
-- elle n'intervient jamais dans les decisions de l'ETL.
-- ============================================================================
\set ON_ERROR_STOP on
\encoding UTF8

CREATE TABLE IF NOT EXISTS audit.verite_defauts (
    source      TEXT NOT NULL,
    identifiant TEXT NOT NULL,
    code_motif  TEXT NOT NULL
);
TRUNCATE audit.verite_defauts;

CREATE TEMP TABLE _v (table_src TEXT, identifiant TEXT, type_defaut TEXT);

\echo === chargement de la verite : cheptel
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_cheptel.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'animal', identifiant, upper(type_defaut) FROM _v;
TRUNCATE _v;

\echo === vaccinations
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_vaccinations.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'vaccination', identifiant, upper(type_defaut) FROM _v;
TRUNCATE _v;

\echo === abattages
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_abattages.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'abattage', identifiant, upper(type_defaut) FROM _v;
TRUNCATE _v;

\echo === marche
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_marche.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'vente', identifiant, upper(type_defaut) FROM _v;
TRUNCATE _v;

\echo === alimentation
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_alimentation.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'alimentation', identifiant, upper(type_defaut) FROM _v;
TRUNCATE _v;

\echo === production
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_production.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'production', identifiant, upper(type_defaut) FROM _v;
TRUNCATE _v;

\echo === mouvements
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_mouvements.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'mouvement', identifiant, upper(type_defaut) FROM _v;
TRUNCATE _v;

\echo === interventions veterinaires
\copy _v FROM 'C:/projet11/data/generated/pilotes/defauts_veterinaires.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
INSERT INTO audit.verite_defauts SELECT 'intervention', identifiant, upper(type_defaut) FROM _v;
DROP TABLE _v;

-- ---------------------------------------------------------------------------
-- Vue d'evaluation : par regle, defauts injectes, detectes, vrais positifs, precision et rappel
-- (sur le dernier lot controle de audit.etl_reject)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW audit.v_evaluation_regles AS
WITH dernier AS (
    SELECT max(batch_id) AS b FROM audit.etl_reject
),
det AS (
    SELECT r.source, r.code_motif, r.cle_naturelle
    FROM audit.etl_reject r JOIN dernier d ON r.batch_id = d.b
),
regles AS (
    SELECT source, code_motif FROM audit.verite_defauts
    UNION
    SELECT source, code_motif FROM det
),
stats AS (
    SELECT g.source, g.code_motif,
           (SELECT count(*) FROM audit.verite_defauts v
             WHERE v.source = g.source AND v.code_motif = g.code_motif)                      AS injectes,
           (SELECT count(*) FROM det d
             WHERE d.source = g.source AND d.code_motif = g.code_motif)                      AS detectes,
           (SELECT count(*) FROM det d
              JOIN audit.verite_defauts v
                ON v.source = d.source AND v.code_motif = d.code_motif AND v.identifiant = d.cle_naturelle
             WHERE d.source = g.source AND d.code_motif = g.code_motif)                      AS vrais_positifs
    FROM regles g
)
SELECT s.source, s.code_motif, COALESCE(q.action, '?') AS action,
       s.injectes, s.detectes, s.vrais_positifs,
       s.detectes - s.vrais_positifs AS faux_positifs,
       s.injectes - s.vrais_positifs AS faux_negatifs,
       ROUND(100.0 * s.vrais_positifs / NULLIF(s.detectes, 0), 1) AS precision_pct,
       ROUND(100.0 * s.vrais_positifs / NULLIF(s.injectes, 0), 1) AS rappel_pct
FROM stats s
LEFT JOIN audit.regle_qualite q ON q.source = s.source AND q.code_motif = s.code_motif
ORDER BY s.source, s.code_motif;

\echo === EVALUATION PAR REGLE
SELECT * FROM audit.v_evaluation_regles;

\echo === BILAN GLOBAL
SELECT sum(injectes) AS injectes, sum(detectes) AS detectes, sum(vrais_positifs) AS vrais_positifs,
       sum(faux_positifs) AS faux_positifs, sum(faux_negatifs) AS faux_negatifs,
       ROUND(100.0 * sum(vrais_positifs) / NULLIF(sum(detectes), 0), 1) AS precision_pct,
       ROUND(100.0 * sum(vrais_positifs) / NULLIF(sum(injectes), 0), 1) AS rappel_pct
FROM audit.v_evaluation_regles;
