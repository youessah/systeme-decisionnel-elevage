-- ============================================================================
-- PHASE 5 - CHARGEMENT DES FAITS, BLOC 3 : SANTE ANIMALE (vaccinations, interventions, foyers de maladies)
-- Prerequis : 22_couche_propre.sql, controler_qualite(<lot>) execute, dwh.charger_dim_exploitation(<lot>) et
--             dwh.charger_dim_veterinaire(<lot>) executes.
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/33_faits_sante.sql
-- Chaque fonction est idempotente (INSERT ... ON CONFLICT DO UPDATE) et renvoie le nombre de lignes ecrites.
-- ============================================================================
\encoding UTF8

-- ---------------------------------------------------------------------------
-- fact_vaccination : une ligne par dose (animal ou lot)
--   rappel_du       = un rappel est prevu ET encore du : il ne l'est plus si l'animal a quitte l'exploitation (vente, abattage,
--                     deces) avant la date prevue sans que le rappel ait ete realise
--   rappel_a_temps  = rappel realise au plus tard 30 jours apres la date prevue ; FAUX s'il n'est pas realise alors que
--                     l'echeance (tolerance comprise) est passee a la fin de la periode ; NULL si l'echeance n'est pas passee
--                     ou si le rappel n'est plus du. Indicateur 15 = rappels a temps / rappels dont rappel_a_temps n'est pas NULL.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_vaccination(p_batch BIGINT, p_fin DATE DEFAULT DATE '2025-12-31')
RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_vaccination (
        id_vaccination, id_animal, id_lot, numero_dose, date_sk, exploitation_sk, espece_race_sk, lieu_sk, maladie_sk,
        vaccin_sk, veterinaire_sk, nb_animaux_vaccines, est_rappel, rappel_du, date_rappel_prevue_sk,
        date_rappel_realisee_sk, rappel_a_temps, batch_id)
    SELECT v.id_vaccination, v.id_animal, v.id_lot, v.numero_dose, dwh.sk_date(v.date_vaccination), z.exploitation_sk,
           dwh.sk_espece_race(v.espece), dwh.sk_lieu_exploitation(z.exploitation_sk),
           COALESCE(vc.maladie_sk, -1), COALESCE(vc.vaccin_sk, -1),
           dwh.sk_veterinaire(v.id_veterinaire, v.date_vaccination),
           v.nb_animaux_vaccines,
           COALESCE(v.numero_dose > 1, FALSE),
           (v.date_rappel_prevue IS NOT NULL
            AND NOT (a.date_sortie IS NOT NULL AND a.date_sortie < v.date_rappel_prevue AND v.date_rappel_realisee IS NULL)),
           NULLIF(dwh.sk_date(v.date_rappel_prevue), -1),
           NULLIF(dwh.sk_date(v.date_rappel_realisee), -1),
           CASE WHEN v.date_rappel_prevue IS NULL THEN NULL
                WHEN v.date_rappel_realisee IS NOT NULL THEN v.date_rappel_realisee <= v.date_rappel_prevue + 30
                WHEN a.date_sortie IS NOT NULL AND a.date_sortie < v.date_rappel_prevue THEN NULL
                WHEN v.date_rappel_prevue + 30 < p_fin THEN FALSE
                ELSE NULL END,
           p_batch
    FROM staging.v_vaccination_propre v
    LEFT JOIN dwh.dim_vaccin vc ON vc.code_vaccin = v.code_vaccin
    LEFT JOIN staging.v_animal_propre a ON a.id_animal = v.id_animal
    CROSS JOIN LATERAL (SELECT dwh.sk_exploitation(v.id_exploitation, v.date_vaccination) AS exploitation_sk) z
    WHERE dwh.sk_date(v.date_vaccination) > 0
    ON CONFLICT (id_vaccination) DO UPDATE SET
        id_animal = EXCLUDED.id_animal, id_lot = EXCLUDED.id_lot, numero_dose = EXCLUDED.numero_dose,
        date_sk = EXCLUDED.date_sk, exploitation_sk = EXCLUDED.exploitation_sk, espece_race_sk = EXCLUDED.espece_race_sk,
        lieu_sk = EXCLUDED.lieu_sk, maladie_sk = EXCLUDED.maladie_sk, vaccin_sk = EXCLUDED.vaccin_sk,
        veterinaire_sk = EXCLUDED.veterinaire_sk, nb_animaux_vaccines = EXCLUDED.nb_animaux_vaccines,
        est_rappel = EXCLUDED.est_rappel, rappel_du = EXCLUDED.rappel_du,
        date_rappel_prevue_sk = EXCLUDED.date_rappel_prevue_sk, date_rappel_realisee_sk = EXCLUDED.date_rappel_realisee_sk,
        rappel_a_temps = EXCLUDED.rappel_a_temps, est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_intervention_veto : une ligne par intervention ; delai en heures entre signalement et intervention (NULL si
-- la date d'intervention est absente) ; cout total (medicaments + honoraires) converti en francs CFA
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_intervention(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_intervention_veto (
        id_intervention, date_signalement_sk, date_intervention_sk, exploitation_sk, espece_race_sk, lieu_sk, maladie_sk,
        veterinaire_sk, devise_sk, ts_signalement, ts_intervention, delai_h, nb_malades, nb_traites, nb_deces,
        cout_medicaments, honoraires, cout_total_xaf, compte_rendu, batch_id)
    SELECT i.id_intervention, dwh.sk_date(i.ts_signalement::date), NULLIF(dwh.sk_date(i.ts_intervention::date), -1),
           z.exploitation_sk, dwh.sk_espece_race(i.espece), dwh.sk_lieu_exploitation(z.exploitation_sk),
           COALESCE((SELECT m.maladie_sk FROM dwh.dim_maladie m WHERE m.code_maladie = i.code_maladie), -1),
           dwh.sk_veterinaire(i.id_veterinaire, i.ts_signalement::date),
           COALESCE((SELECT d.devise_sk FROM dwh.dim_devise d WHERE d.code_iso = i.devise), -1),
           i.ts_signalement, i.ts_intervention,
           round(extract(epoch FROM (i.ts_intervention - i.ts_signalement)) / 3600.0, 2),
           i.nb_malades, i.nb_traites, i.nb_deces, i.cout_medicaments, i.honoraires,
           round((COALESCE(i.cout_medicaments, 0) + COALESCE(i.honoraires, 0)) * z.taux, 2),
           i.compte_rendu, p_batch
    FROM staging.v_intervention_propre i
    CROSS JOIN LATERAL (SELECT dwh.sk_exploitation(i.id_exploitation, i.ts_signalement::date) AS exploitation_sk,
                               dwh.taux_xaf(i.devise, i.ts_signalement::date) AS taux) z
    WHERE i.ts_signalement IS NOT NULL AND dwh.sk_date(i.ts_signalement::date) > 0
    ON CONFLICT (id_intervention) DO UPDATE SET
        date_signalement_sk = EXCLUDED.date_signalement_sk, date_intervention_sk = EXCLUDED.date_intervention_sk,
        exploitation_sk = EXCLUDED.exploitation_sk, espece_race_sk = EXCLUDED.espece_race_sk, lieu_sk = EXCLUDED.lieu_sk,
        maladie_sk = EXCLUDED.maladie_sk, veterinaire_sk = EXCLUDED.veterinaire_sk, devise_sk = EXCLUDED.devise_sk,
        ts_signalement = EXCLUDED.ts_signalement, ts_intervention = EXCLUDED.ts_intervention, delai_h = EXCLUDED.delai_h,
        nb_malades = EXCLUDED.nb_malades, nb_traites = EXCLUDED.nb_traites, nb_deces = EXCLUDED.nb_deces,
        cout_medicaments = EXCLUDED.cout_medicaments, honoraires = EXCLUDED.honoraires,
        cout_total_xaf = EXCLUDED.cout_total_xaf, compte_rendu = EXCLUDED.compte_rendu,
        est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_foyer_maladie : region x maladie x espece x semestre (WAHIS reel + simule)
--   Les trois exports sont fusionnes et dedoublonnes (DISTINCT) ; seules les 3 regions du perimetre et les annees >= 2020
--   (debut du calendrier) sont chargees ; origine = SIMULE si le nom du fichier contient « simule », sinon WAHIS ;
--   les lignes sans espece (nouveaux foyers) et les especes hors perimetre sont rattachees a l'espece inconnue (-1).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_foyer(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_foyer_maladie (
        date_sk, annee, semestre, lieu_sk, maladie_sk, espece_race_sk, origine, nouveaux_foyers, nb_cas, nb_deces, batch_id)
    SELECT dwh.sk_date(make_date(r.annee, CASE r.semestre WHEN 1 THEN 1 ELSE 7 END, 1)), r.annee::smallint, r.semestre::smallint,
           r.lieu_sk, r.maladie_sk, r.espece_race_sk, r.origine,
           COALESCE(sum(r.foyers), 0)::int, COALESCE(sum(r.cas), 0)::int, COALESCE(sum(r.morts), 0)::int, p_batch
    FROM (
        SELECT w.annee, w.semestre, l.lieu_sk, COALESCE(mal.maladie_sk, -1) AS maladie_sk,
               CASE w.espece WHEN 'Bovins'  THEN dwh.sk_espece_race('Bovins')
                             WHEN 'Ovins'   THEN dwh.sk_espece_race('Ovins')
                             WHEN 'Caprins' THEN dwh.sk_espece_race('Caprins')
                             WHEN 'Oiseaux' THEN dwh.sk_espece_race('Volailles')
                             ELSE -1 END AS espece_race_sk,
               w.origine, w.foyers, w.cas, w.morts
        FROM (
            SELECT DISTINCT audit.to_num_safe(annee)::int AS annee,
                   CASE WHEN btrim(semestre) ILIKE 'Jan%' THEN 1 ELSE 2 END AS semestre,
                   btrim(division_administrative) AS region, btrim(maladie) AS maladie, NULLIF(btrim(espece), '') AS espece,
                   NULLIF(btrim(event_id), '') AS event_id, NULLIF(btrim(outbreak_id), '') AS outbreak_id,
                   audit.to_num_safe(nouveaux_foyers) AS foyers, audit.to_num_safe(cas) AS cas, audit.to_num_safe(morts) AS morts,
                   CASE WHEN fichier_source ILIKE '%simule%' THEN 'SIMULE' ELSE 'WAHIS' END AS origine
            FROM staging.stg_wahis
            WHERE btrim(division_administrative) IN ('Adamaoua', 'Extrême-Nord', 'Ouest')
              AND audit.to_num_safe(annee) >= 2020
        ) w
        JOIN dwh.dim_lieu l ON l.niveau = 'region' AND l.region = w.region
        LEFT JOIN LATERAL (
            SELECT m.maladie_sk FROM dwh.dim_maladie m
            WHERE m.maladie_sk > 0 AND m.mot_cle_wahis IS NOT NULL AND lower(w.maladie) LIKE '%' || lower(m.mot_cle_wahis) || '%'
            ORDER BY length(m.mot_cle_wahis) DESC LIMIT 1) mal ON TRUE
    ) r
    GROUP BY r.annee, r.semestre, r.lieu_sk, r.maladie_sk, r.espece_race_sk, r.origine
    ON CONFLICT (date_sk, lieu_sk, maladie_sk, espece_race_sk, origine) DO UPDATE SET
        annee = EXCLUDED.annee, semestre = EXCLUDED.semestre, nouveaux_foyers = EXCLUDED.nouveaux_foyers,
        nb_cas = EXCLUDED.nb_cas, nb_deces = EXCLUDED.nb_deces, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

\echo === fonctions creees. Lancer, dans cet ordre (remplacer 13 par le numero de lot) :
\echo    SELECT * FROM audit.controler_qualite(13);
\echo    SELECT * FROM dwh.charger_dim_veterinaire(13);
\echo    SELECT dwh.charger_fait_vaccination(13), dwh.charger_fait_intervention(13), dwh.charger_fait_foyer(13);
