-- ============================================================================
-- PHASE 5 - COUCHE PROPRE : fonctions de recherche de cles + vues « propres »
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/22_couche_propre.sql
-- A executer apres 10_charger_dimensions.sql et 20_controle_qualite.sql. Idempotent.
-- Principe : chaque vue staging.v_<source>_propre lit le staging BRUT, type les colonnes, applique les corrections
-- decidees par les regles (action CORRIGE) et ECARTE les lignes rejetees (action REJET) lors du DERNIER controle
-- qualite de la source. Le staging n'est jamais modifie.
-- ============================================================================
\encoding UTF8

-- ---------------------------------------------------------------------------
-- 1. Fonctions de recherche de cles (ordre important : une fonction SQL est verifiee a sa creation)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.sk_date(d DATE) RETURNS INT LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN d IS NULL THEN NULL
                WHEN d BETWEEN DATE '2020-01-01' AND DATE '2030-12-31' THEN to_char(d, 'YYYYMMDD')::int
                ELSE -1 END
$$;

CREATE OR REPLACE FUNCTION dwh.sk_espece_race(e TEXT, r TEXT DEFAULT NULL) RETURNS INT LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT espece_race_sk FROM dwh.dim_espece_race WHERE espece = e AND race = r AND espece_race_sk > 0 LIMIT 1),
        (SELECT espece_race_sk FROM dwh.dim_espece_race WHERE espece = e AND race = 'Indéterminée' AND espece_race_sk > 0 LIMIT 1),
        -1)
$$;

CREATE OR REPLACE FUNCTION dwh.sk_exploitation(p_id TEXT, p_date DATE) RETURNS INT LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT x.exploitation_sk FROM dwh.dim_exploitation x
          WHERE x.id_exploitation = p_id AND p_date BETWEEN x.date_debut AND x.date_fin
          ORDER BY x.date_debut DESC LIMIT 1),
        (SELECT x.exploitation_sk FROM dwh.dim_exploitation x WHERE x.id_exploitation = p_id AND x.est_courant LIMIT 1),
        -1)
$$;

CREATE OR REPLACE FUNCTION dwh.sk_lieu_exploitation(p_exploitation_sk INT) RETURNS INT LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT l.lieu_sk FROM dwh.dim_exploitation x
                       JOIN dwh.dim_lieu l ON l.pcode = x.pcode_departement
                      WHERE x.exploitation_sk = p_exploitation_sk), -1)
$$;

CREATE OR REPLACE FUNCTION dwh.sk_veterinaire(p_id TEXT, p_date DATE) RETURNS INT LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT v.veterinaire_sk FROM dwh.dim_veterinaire v
          WHERE v.id_veterinaire = p_id AND p_date BETWEEN v.date_debut AND v.date_fin
          ORDER BY v.date_debut DESC LIMIT 1),
        (SELECT v.veterinaire_sk FROM dwh.dim_veterinaire v WHERE v.id_veterinaire = p_id AND v.est_courant LIMIT 1),
        -1)
$$;

-- libelle de lieu d'un mouvement : marche -> departement du marche ; « Exploitation EXP-xxxx » -> departement de l'exploitation ;
-- sinon (pays, site de transhumance...) -> -1 (le libelle est conserve dans le fait)
CREATE OR REPLACE FUNCTION dwh.sk_lieu_libelle(p_libelle TEXT) RETURNS INT LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN p_libelle LIKE 'Exploitation EXP-%'
             THEN dwh.sk_lieu_exploitation(dwh.sk_exploitation(substring(p_libelle from 'EXP-[0-9]+'), DATE '2025-12-31'))
        ELSE COALESCE((SELECT m.lieu_sk FROM dwh.dim_marche m WHERE m.nom_marche = p_libelle LIMIT 1), -1)
    END
$$;

-- taux de conversion vers le franc CFA : XAF = 1 ; EUR = taux fixe ; USD = dernier taux mensuel connu a la date
CREATE OR REPLACE FUNCTION dwh.taux_xaf(p_devise TEXT, p_date DATE) RETURNS NUMERIC LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN p_devise IS NULL OR upper(btrim(p_devise)) = 'XAF' THEN 1::numeric
        WHEN upper(btrim(p_devise)) = 'EUR' THEN 655.957::numeric
        ELSE COALESCE(
            (SELECT t.taux_vers_xaf FROM dwh.ref_taux_change t JOIN dwh.dim_devise v ON v.devise_sk = t.devise_sk
              WHERE v.code_iso = upper(btrim(p_devise)) AND t.date_sk <= dwh.sk_date(date_trunc('month', p_date)::date)
              ORDER BY t.date_sk DESC LIMIT 1),
            (SELECT t.taux_vers_xaf FROM dwh.ref_taux_change t JOIN dwh.dim_devise v ON v.devise_sk = t.devise_sk
              WHERE v.code_iso = upper(btrim(p_devise)) ORDER BY t.date_sk DESC LIMIT 1))
    END
$$;

-- ---------------------------------------------------------------------------
-- 2. Rejets du dernier controle qualite de chaque source
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW audit.v_rejets_actifs AS
SELECT r.source, r.cle_naturelle, r.code_motif, r.action
FROM audit.etl_reject r
JOIN (SELECT source, max(batch_id) AS dernier FROM audit.etl_reject GROUP BY source) m
  ON m.source = r.source AND m.dernier = r.batch_id;

-- ---------------------------------------------------------------------------
-- 3. Vues propres
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW staging.v_animal_propre AS
SELECT a.id_animal, a.id_exploitation,
       CASE lower(rtrim(btrim(a.espece), 's')) WHEN 'bovin' THEN 'Bovins' WHEN 'ovin' THEN 'Ovins'
            WHEN 'caprin' THEN 'Caprins' ELSE btrim(a.espece) END                       AS espece,
       NULLIF(btrim(a.race), '')                                                         AS race,
       COALESCE(NULLIF(btrim(a.sexe), ''), 'Inconnu')                                    AS sexe,
       audit.to_date_safe(a.date_naissance)                                              AS date_naissance,
       NULLIF(btrim(a.type_entree), '')                                                  AS type_entree,
       audit.to_date_safe(a.date_entree)                                                 AS date_entree,
       audit.to_date_safe(a.date_sortie)                                                 AS date_sortie,
       NULLIF(btrim(a.motif_sortie), '')                                                 AS motif_sortie,
       NULLIF(btrim(a.cause_deces), '')                                                  AS cause_deces,
       NULLIF(btrim(a.statut_reproducteur), '')                                          AS statut_reproducteur,
       a.batch_id
FROM staging.stg_animal a
WHERE NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                   WHERE x.source = 'animal' AND x.cle_naturelle = a.id_animal AND x.action = 'REJET');

CREATE OR REPLACE VIEW staging.v_vaccination_propre AS
SELECT v.id_vaccination, v.id_exploitation, NULLIF(btrim(v.id_animal), '') AS id_animal, NULLIF(btrim(v.id_lot), '') AS id_lot,
       btrim(v.espece) AS espece, btrim(v.code_vaccin) AS code_vaccin,
       audit.to_num_safe(v.numero_dose)::int                  AS numero_dose,
       audit.to_date_safe(v.date_vaccination)                 AS date_vaccination,
       audit.to_date_safe(v.date_rappel_prevue)               AS date_rappel_prevue,
       audit.to_date_safe(v.date_rappel_realisee)             AS date_rappel_realisee,
       NULLIF(btrim(v.id_veterinaire), '')                    AS id_veterinaire,
       COALESCE(audit.to_num_safe(v.nb_animaux_vaccines)::int, 1) AS nb_animaux_vaccines,
       v.batch_id
FROM staging.stg_vaccination v
WHERE NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                   WHERE x.source = 'vaccination' AND x.cle_naturelle = v.id_vaccination AND x.action = 'REJET');

CREATE OR REPLACE VIEW staging.v_abattage_propre AS
SELECT b.id_abattage, b.id_exploitation, NULLIF(btrim(b.id_animal), '') AS id_animal, NULLIF(btrim(b.id_lot), '') AS id_lot,
       btrim(b.espece) AS espece,
       audit.to_num_safe(b.nb_animaux)::int          AS nb_animaux,
       audit.to_date_safe(b.date_abattage)           AS date_abattage,
       audit.to_num_safe(b.poids_vif_kg)             AS poids_vif_kg,
       audit.to_num_safe(b.poids_carcasse_kg)        AS poids_carcasse_kg,
       NULLIF(btrim(b.abattoir), '')                 AS abattoir,
       NULLIF(btrim(b.statut_inspection), '')        AS statut_inspection,
       b.batch_id
FROM staging.stg_abattage b
WHERE NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                   WHERE x.source = 'abattage' AND x.cle_naturelle = b.id_abattage AND x.action = 'REJET');

CREATE OR REPLACE VIEW staging.v_vente_propre AS
SELECT s.id_transaction, audit.to_date_safe(s.date_transaction) AS date_transaction, btrim(s.id_marche) AS id_marche,
       s.id_exploitation, NULLIF(btrim(s.id_animal), '') AS id_animal, NULLIF(btrim(s.id_lot), '') AS id_lot,
       btrim(s.espece) AS espece,
       audit.to_num_safe(s.nb_tetes)::int      AS nb_tetes,
       audit.to_num_safe(s.poids_total_kg)     AS poids_total_kg,
       audit.to_num_safe(s.prix_total)         AS prix_total,
       upper(btrim(s.devise))                  AS devise,
       NULLIF(btrim(s.destination_categorie), '') AS destination_categorie,
       NULLIF(btrim(s.destination), '')        AS destination,
       s.batch_id
FROM staging.stg_vente s
WHERE NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                   WHERE x.source = 'vente' AND x.cle_naturelle = s.id_transaction AND x.action = 'REJET');

-- alimentation : quantite x 1000 si saisie en tonnes ; prix manquant := mediane du meme aliment et de la meme devise
CREATE OR REPLACE VIEW staging.v_alimentation_propre AS
WITH prix_ref AS (
    SELECT type_aliment, upper(btrim(devise)) AS devise,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY audit.to_num_safe(prix_unitaire))::numeric AS prix
    FROM staging.stg_alimentation
    WHERE audit.to_num_safe(prix_unitaire) > 0
    GROUP BY 1, 2
),
base AS (
    SELECT f.id_alimentation, f.id_exploitation, NULLIF(btrim(f.id_lot), '') AS id_lot, btrim(f.espece) AS espece,
           audit.to_date_safe(f.date_semaine) AS date_semaine, f.type_aliment, upper(btrim(f.devise)) AS devise,
           CASE WHEN EXISTS (SELECT 1 FROM audit.v_rejets_actifs x WHERE x.source = 'alimentation'
                              AND x.cle_naturelle = f.id_alimentation AND x.code_motif = 'UNITE_EN_TONNES')
                THEN audit.to_num_safe(f.quantite_kg) * 1000 ELSE audit.to_num_safe(f.quantite_kg) END AS quantite_kg,
           audit.to_num_safe(f.prix_unitaire) AS prix_saisi,
           audit.to_num_safe(f.cout_total)    AS cout_saisi,
           f.batch_id
    FROM staging.stg_alimentation f
    WHERE NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                       WHERE x.source = 'alimentation' AND x.cle_naturelle = f.id_alimentation AND x.action = 'REJET')
)
SELECT b.id_alimentation, b.id_exploitation, b.id_lot, b.espece, b.date_semaine, b.type_aliment, b.devise, b.quantite_kg,
       COALESCE(b.prix_saisi, p.prix)                                       AS prix_unitaire,
       COALESCE(b.cout_saisi, b.quantite_kg * COALESCE(b.prix_saisi, p.prix)) AS cout_total,
       b.batch_id
FROM base b
LEFT JOIN prix_ref p ON p.type_aliment = b.type_aliment AND p.devise = b.devise;

-- production : date jj/mm/aaaa convertie, virgule decimale acceptee (to_num_safe), lignes rejetees ecartees
CREATE OR REPLACE VIEW staging.v_production_propre AS
SELECT audit.to_date_flex(p.date)                  AS date_production,
       p.id_exploitation,
       audit.to_num_safe(p.litres_lait)            AS litres_lait,
       audit.to_num_safe(p.nb_vaches_lactation)::int AS nb_vaches_lactation,
       audit.to_num_safe(p.nb_oeufs)::int          AS nb_oeufs,
       audit.to_num_safe(p.nb_pondeuses)::int      AS nb_pondeuses,
       p.batch_id
FROM staging.stg_production p
WHERE audit.to_date_flex(p.date) IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                   WHERE x.source = 'production'
                     AND x.cle_naturelle = to_char(audit.to_date_flex(p.date), 'YYYY-MM-DD') || '|' || p.id_exploitation
                     AND x.action = 'REJET');

-- mouvement : coordonnees hors du Cameroun echangees, distance en valeur absolue, id_transaction « NaN » -> NULL
CREATE OR REPLACE VIEW staging.v_mouvement_propre AS
WITH s AS (
    SELECT m.*, audit.to_num_safe(m.origine_latitude) AS olat, audit.to_num_safe(m.origine_longitude) AS olon,
           audit.to_num_safe(m.destination_latitude) AS dlat, audit.to_num_safe(m.destination_longitude) AS dlon,
           EXISTS (SELECT 1 FROM staging.stg_ref_destinations d
                    WHERE d.destination = m.destination_lieu AND d.categorie = 'export') AS dest_etrangere
    FROM staging.stg_mouvement m
    WHERE NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                       WHERE x.source = 'mouvement' AND x.cle_naturelle = m.id_mouvement AND x.action = 'REJET')
)
SELECT s.id_mouvement, s.id_exploitation, btrim(s.espece) AS espece, audit.to_num_safe(s.nb_tetes)::int AS nb_tetes,
       s.type_mouvement, audit.to_date_safe(s.date_depart) AS date_depart, audit.to_date_safe(s.date_arrivee) AS date_arrivee,
       s.origine_lieu,
       CASE WHEN s.olat BETWEEN 1.5 AND 13.5 AND s.olon BETWEEN 8.0 AND 16.5 THEN s.olat ELSE s.olon END AS origine_latitude,
       CASE WHEN s.olat BETWEEN 1.5 AND 13.5 AND s.olon BETWEEN 8.0 AND 16.5 THEN s.olon ELSE s.olat END AS origine_longitude,
       s.destination_lieu,
       CASE WHEN s.dest_etrangere OR (s.dlat BETWEEN 1.5 AND 13.5 AND s.dlon BETWEEN 8.0 AND 16.5) THEN s.dlat ELSE s.dlon END AS destination_latitude,
       CASE WHEN s.dest_etrangere OR (s.dlat BETWEEN 1.5 AND 13.5 AND s.dlon BETWEEN 8.0 AND 16.5) THEN s.dlon ELSE s.dlat END AS destination_longitude,
       abs(audit.to_num_safe(s.distance_km)) AS distance_km,
       NULLIF(NULLIF(btrim(s.id_transaction), ''), 'NaN') AS id_transaction,
       s.batch_id
FROM s;

CREATE OR REPLACE VIEW staging.v_intervention_propre AS
SELECT i.id_intervention, i.id_exploitation, NULLIF(btrim(i.id_veterinaire), '') AS id_veterinaire, btrim(i.espece) AS espece,
       NULLIF(btrim(i.code_maladie), '') AS code_maladie,
       audit.to_ts_safe(i.date_signalement)   AS ts_signalement,
       audit.to_ts_safe(i.date_intervention)  AS ts_intervention,
       audit.to_num_safe(i.nb_animaux_malades)::int AS nb_malades,
       audit.to_num_safe(i.nb_animaux_traites)::int AS nb_traites,
       audit.to_num_safe(i.nb_deces)::int           AS nb_deces,
       audit.to_num_safe(i.cout_medicaments)        AS cout_medicaments,
       audit.to_num_safe(i.honoraires)              AS honoraires,
       upper(btrim(i.devise))                       AS devise,
       NULLIF(btrim(i.compte_rendu), '')            AS compte_rendu,
       i.batch_id
FROM staging.stg_intervention i
WHERE NOT EXISTS (SELECT 1 FROM audit.v_rejets_actifs x
                   WHERE x.source = 'intervention' AND x.cle_naturelle = i.id_intervention AND x.action = 'REJET');

\echo === couche propre creee : fonctions de cles et 8 vues
SELECT 'staging.v_animal_propre' AS vue, count(*) AS lignes FROM staging.v_animal_propre
UNION ALL SELECT 'staging.v_vente_propre', count(*) FROM staging.v_vente_propre
UNION ALL SELECT 'staging.v_abattage_propre', count(*) FROM staging.v_abattage_propre
UNION ALL SELECT 'staging.v_alimentation_propre', count(*) FROM staging.v_alimentation_propre;
