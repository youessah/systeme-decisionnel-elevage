-- ============================================================================
-- PHASE 5 - CHARGEMENT DES FAITS, BLOC 4 : ACTIVITE (production, mouvements, GPS, environnement, prix releves, FAO)
-- et fonction d'orchestration dwh.charger_tous_les_faits(lot) qui enchaine controle qualite, dimensions et faits.
-- Prerequis : 22_couche_propre.sql, 30_faits_commerce.sql, 32_faits_cheptel.sql, 33_faits_sante.sql executes.
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/34_faits_activite.sql
-- ============================================================================
\encoding UTF8

-- espece de reference FAO / prix a partir du libelle du produit (« Bovins » avant « Ovins » : « bovin » contient « ovin »)
CREATE OR REPLACE FUNCTION dwh.sk_espece_libelle(p TEXT) RETURNS INT LANGUAGE sql STABLE AS $$
    SELECT CASE
        WHEN p ILIKE '%bovin%' OR p ILIKE '%cattle%' OR p ILIKE '%cow%'    THEN dwh.sk_espece_race('Bovins')
        WHEN p ILIKE '%ovin%'  OR p ILIKE '%sheep%'                         THEN dwh.sk_espece_race('Ovins')
        WHEN p ILIKE '%caprin%' OR p ILIKE '%goat%' OR p ILIKE '%chèvre%'   THEN dwh.sk_espece_race('Caprins')
        WHEN p ILIKE '%poul%' OR p ILIKE '%chicken%' OR p ILIKE '%poultry%' OR p ILIKE '%volaille%' THEN dwh.sk_espece_race('Volailles')
        ELSE -1 END
$$;

-- ---------------------------------------------------------------------------
-- fact_production : lait (litres, vaches en lactation) et oeufs (nombre, pondeuses) ; une ligne par jour, exploitation et produit
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_production(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n1 INT := 0; n2 INT := 0;
BEGIN
    -- Purge par cle NATURELLE (exploitation, jour) des lignes qui vont etre rechargees : la cle du fait contient
    -- exploitation_sk, qui change quand l'exploitation change de version (SCD2) ; sans purge, doublon logique.
    WITH k AS (SELECT DISTINCT p.id_exploitation, dwh.sk_date(p.date_production) AS d FROM staging.v_production_propre p)
    DELETE FROM dwh.fact_production f
    USING dwh.dim_exploitation x, k
    WHERE x.exploitation_sk = f.exploitation_sk AND k.id_exploitation = x.id_exploitation AND k.d = f.date_sk;

    INSERT INTO dwh.fact_production (date_sk, exploitation_sk, espece_race_sk, produit_sk, quantite, nb_animaux_producteurs, batch_id)
    SELECT dwh.sk_date(p.date_production), dwh.sk_exploitation(p.id_exploitation, p.date_production),
           dwh.sk_espece_race('Bovins'), (SELECT d.produit_sk FROM dwh.dim_produit d WHERE d.code_produit = 'LAIT'),
           sum(p.litres_lait), max(p.nb_vaches_lactation), p_batch
    FROM staging.v_production_propre p
    WHERE p.litres_lait IS NOT NULL AND dwh.sk_date(p.date_production) > 0
    GROUP BY dwh.sk_date(p.date_production), dwh.sk_exploitation(p.id_exploitation, p.date_production)
    ON CONFLICT (date_sk, exploitation_sk, espece_race_sk, produit_sk) DO UPDATE SET
        quantite = EXCLUDED.quantite, nb_animaux_producteurs = EXCLUDED.nb_animaux_producteurs,
        est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n1 = ROW_COUNT;

    INSERT INTO dwh.fact_production (date_sk, exploitation_sk, espece_race_sk, produit_sk, quantite, nb_animaux_producteurs, batch_id)
    SELECT dwh.sk_date(p.date_production), dwh.sk_exploitation(p.id_exploitation, p.date_production),
           dwh.sk_espece_race('Volailles'), (SELECT d.produit_sk FROM dwh.dim_produit d WHERE d.code_produit = 'OEUFS'),
           sum(p.nb_oeufs), max(p.nb_pondeuses), p_batch
    FROM staging.v_production_propre p
    WHERE p.nb_oeufs IS NOT NULL AND dwh.sk_date(p.date_production) > 0
    GROUP BY dwh.sk_date(p.date_production), dwh.sk_exploitation(p.id_exploitation, p.date_production)
    ON CONFLICT (date_sk, exploitation_sk, espece_race_sk, produit_sk) DO UPDATE SET
        quantite = EXCLUDED.quantite, nb_animaux_producteurs = EXCLUDED.nb_animaux_producteurs,
        est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n2 = ROW_COUNT;
    RETURN n1 + n2;
END $$;

-- ---------------------------------------------------------------------------
-- fact_mouvement : un mouvement ; les lieux sont rattaches au departement quand le libelle est un marche ou une exploitation,
-- sinon a « inconnu » (-1) avec le libelle conserve
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_mouvement(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_mouvement (
        id_mouvement, id_transaction, date_sk, date_arrivee_sk, exploitation_sk, espece_race_sk, lieu_origine_sk,
        lieu_destination_sk, libelle_origine, libelle_destination, type_mouvement, nb_tetes, distance_km, batch_id)
    SELECT m.id_mouvement, m.id_transaction, dwh.sk_date(m.date_depart), NULLIF(dwh.sk_date(m.date_arrivee), -1),
           z.exploitation_sk, dwh.sk_espece_race(m.espece), dwh.sk_lieu_libelle(m.origine_lieu),
           dwh.sk_lieu_libelle(m.destination_lieu), m.origine_lieu, m.destination_lieu, m.type_mouvement, m.nb_tetes,
           round(m.distance_km, 1), p_batch
    FROM staging.v_mouvement_propre m
    CROSS JOIN LATERAL (SELECT dwh.sk_exploitation(m.id_exploitation, m.date_depart) AS exploitation_sk) z
    WHERE dwh.sk_date(m.date_depart) > 0
    ON CONFLICT (id_mouvement) DO UPDATE SET
        id_transaction = EXCLUDED.id_transaction, date_sk = EXCLUDED.date_sk, date_arrivee_sk = EXCLUDED.date_arrivee_sk,
        exploitation_sk = EXCLUDED.exploitation_sk, espece_race_sk = EXCLUDED.espece_race_sk,
        lieu_origine_sk = EXCLUDED.lieu_origine_sk, lieu_destination_sk = EXCLUDED.lieu_destination_sk,
        libelle_origine = EXCLUDED.libelle_origine, libelle_destination = EXCLUDED.libelle_destination,
        type_mouvement = EXCLUDED.type_mouvement, nb_tetes = EXCLUDED.nb_tetes, distance_km = EXCLUDED.distance_km,
        est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_gps_position : une position de collier ; distance au kraal = distance (haversine, en km) entre la position et
-- l'exploitation. Une position deja presente n'est mise a jour que pour ses cles (exploitation, lieu) et sa distance.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_gps(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_gps_position (
        id_collier, horodatage, id_animal, date_sk, exploitation_sk, espece_race_sk, lieu_sk, latitude, longitude,
        vitesse_kmh, batterie_pct, distance_kraal_km, batch_id)
    SELECT g.id_collier, g.ts, g.id_animal, dwh.sk_date(g.ts::date), x.exploitation_sk, dwh.sk_espece_race(c.espece),
           dwh.sk_lieu_exploitation(x.exploitation_sk), g.lat, g.lon, g.vitesse, g.batterie,
           round((6371 * 2 * asin(sqrt(power(sin(radians((g.lat::float8 - e.latitude::float8) / 2)), 2)
                  + cos(radians(e.latitude::float8)) * cos(radians(g.lat::float8))
                    * power(sin(radians((g.lon::float8 - e.longitude::float8) / 2)), 2))))::numeric, 2),
           p_batch
    FROM (SELECT btrim(s.id_collier) AS id_collier, audit.to_ts_safe(s.horodatage) AS ts, NULLIF(btrim(s.id_animal), '') AS id_animal,
                 btrim(s.id_exploitation) AS id_exploitation, audit.to_num_safe(s.latitude) AS lat,
                 audit.to_num_safe(s.longitude) AS lon, audit.to_num_safe(s.vitesse_kmh) AS vitesse,
                 audit.to_num_safe(s.batterie_pct) AS batterie
          FROM staging.stg_gps s) g
    LEFT JOIN staging.stg_collier c ON c.id_collier = g.id_collier
    CROSS JOIN LATERAL (SELECT dwh.sk_exploitation(g.id_exploitation, g.ts::date) AS exploitation_sk) x
    LEFT JOIN dwh.dim_exploitation e ON e.exploitation_sk = x.exploitation_sk
    WHERE g.ts IS NOT NULL AND g.lat IS NOT NULL AND g.lon IS NOT NULL AND dwh.sk_date(g.ts::date) > 0
    ON CONFLICT (id_collier, horodatage) DO UPDATE SET
        exploitation_sk = EXCLUDED.exploitation_sk, lieu_sk = EXCLUDED.lieu_sk,
        distance_kraal_km = EXCLUDED.distance_kraal_km, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_environnement : une ligne par departement et par jour. Temperature et humidite : moyenne du jour ; THI maximal du
-- jour = (1,8 T + 32) - (0,55 - 0,0055 HR)(1,8 T - 26) ; stress thermique si THI maximal > seuil (78 par defaut) ;
-- NDVI : derniere valeur decadaire connue a la date ; pluie : aucune source (colonne vide).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_environnement(p_batch BIGINT, p_seuil NUMERIC DEFAULT 78) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_environnement (
        date_sk, lieu_sk, temp_moy_c, temp_max_c, humidite_moy_pct, pluie_mm, ndvi, indice_thi_max, stress_thermique, batch_id)
    WITH ndvi_t AS MATERIALIZED (
        SELECT s.pcode, audit.to_date_safe(s."date") AS d, audit.to_num_safe(s.vim) AS v
        FROM staging.stg_ndvi s
        WHERE s.pcode IN (SELECT l.pcode FROM dwh.dim_lieu l WHERE l.niveau = 'departement')
          AND audit.to_date_safe(s."date") >= DATE '2022-06-01' AND audit.to_num_safe(s.vim) IS NOT NULL
    ),
    mesure AS (
        SELECT m.pcode_departement AS pcode, audit.to_ts_safe(m.horodatage)::date AS jour,
               audit.to_num_safe(m.temperature_c)::float8 AS t, audit.to_num_safe(m.humidite_pct)::float8 AS h
        FROM staging.stg_meteo_horaire m
        WHERE audit.to_ts_safe(m.horodatage) IS NOT NULL
          AND audit.to_num_safe(m.temperature_c) IS NOT NULL AND audit.to_num_safe(m.humidite_pct) IS NOT NULL
    ),
    jour AS (
        SELECT pcode, jour, avg(t) AS t_moy, max(t) AS t_max, avg(h) AS h_moy,
               max((1.8 * t + 32) - (0.55 - 0.0055 * h) * (1.8 * t - 26)) AS thi_max
        FROM mesure GROUP BY pcode, jour
    )
    SELECT dwh.sk_date(j.jour), l.lieu_sk, round(j.t_moy::numeric, 2), round(j.t_max::numeric, 2), round(j.h_moy::numeric, 2),
           NULL,
           (SELECT nt.v FROM ndvi_t nt WHERE nt.pcode = j.pcode AND nt.d <= j.jour ORDER BY nt.d DESC LIMIT 1),
           round(j.thi_max::numeric, 2), j.thi_max > p_seuil, p_batch
    FROM jour j
    JOIN dwh.dim_lieu l ON l.pcode = j.pcode AND l.niveau = 'departement'
    WHERE dwh.sk_date(j.jour) > 0
    ON CONFLICT (date_sk, lieu_sk) DO UPDATE SET
        temp_moy_c = EXCLUDED.temp_moy_c, temp_max_c = EXCLUDED.temp_max_c, humidite_moy_pct = EXCLUDED.humidite_moy_pct,
        ndvi = EXCLUDED.ndvi, indice_thi_max = EXCLUDED.indice_thi_max, stress_thermique = EXCLUDED.stress_thermique,
        batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_releve_prix : releve hebdomadaire des prix par marche et par espece, converti en francs CFA
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_releve_prix(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_releve_prix (
        id_releve, date_sk, marche_sk, espece_race_sk, lieu_sk, devise_sk, prix_moyen_kg_vif, prix_min_kg_vif,
        prix_max_kg_vif, prix_moyen_kg_xaf, nb_presentes, batch_id)
    SELECT r.id_releve, dwh.sk_date(r.d), COALESCE(m.marche_sk, -1), dwh.sk_espece_race(r.espece), COALESCE(m.lieu_sk, -1),
           COALESCE((SELECT dv.devise_sk FROM dwh.dim_devise dv WHERE dv.code_iso = r.devise), -1),
           r.pmoy, r.pmin, r.pmax, round(r.pmoy * dwh.taux_xaf(r.devise, r.d), 2), r.nb, p_batch
    FROM (SELECT btrim(s.id_releve) AS id_releve, audit.to_date_flex(s.semaine) AS d, btrim(s.id_marche) AS id_marche,
                 btrim(s.espece) AS espece, audit.to_num_safe(s.prix_moyen_kg_vif) AS pmoy,
                 audit.to_num_safe(s.prix_min_kg_vif) AS pmin, audit.to_num_safe(s.prix_max_kg_vif) AS pmax,
                 audit.to_num_safe(s.nb_presentes)::int AS nb, upper(btrim(s.devise)) AS devise
          FROM staging.stg_releve_prix s) r
    LEFT JOIN dwh.dim_marche m ON m.id_marche = r.id_marche
    WHERE r.d IS NOT NULL AND dwh.sk_date(r.d) > 0
    ON CONFLICT (id_releve) DO UPDATE SET
        date_sk = EXCLUDED.date_sk, marche_sk = EXCLUDED.marche_sk, espece_race_sk = EXCLUDED.espece_race_sk,
        lieu_sk = EXCLUDED.lieu_sk, devise_sk = EXCLUDED.devise_sk, prix_moyen_kg_vif = EXCLUDED.prix_moyen_kg_vif,
        prix_min_kg_vif = EXCLUDED.prix_min_kg_vif, prix_max_kg_vif = EXCLUDED.prix_max_kg_vif,
        prix_moyen_kg_xaf = EXCLUDED.prix_moyen_kg_xaf, nb_presentes = EXCLUDED.nb_presentes, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_reference_fao : reperes nationaux (effectifs et prix producteurs annuels) a partir de 2020 (debut du calendrier)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_reference_fao(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n1 INT := 0; n2 INT := 0;
BEGIN
    INSERT INTO dwh.fact_reference_fao (date_sk, domaine, element, produit, espece_race_sk, unite, valeur, flag, batch_id)
    SELECT DISTINCT ON (dwh.sk_date(make_date(audit.to_num_safe(e.annee)::int, 1, 1)), btrim(e.element), btrim(e.produit))
           dwh.sk_date(make_date(audit.to_num_safe(e.annee)::int, 1, 1)), 'elevage', btrim(e.element), btrim(e.produit),
           dwh.sk_espece_libelle(e.produit), NULLIF(btrim(e.unite), ''), audit.to_num_safe(e.valeur), NULLIF(btrim(e.symbole), ''), p_batch
    FROM staging.stg_faostat_elevage e
    WHERE audit.to_num_safe(e.annee) BETWEEN 2020 AND 2030
    ON CONFLICT (date_sk, domaine, element, produit) DO UPDATE SET
        espece_race_sk = EXCLUDED.espece_race_sk, unite = EXCLUDED.unite, valeur = EXCLUDED.valeur,
        flag = EXCLUDED.flag, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n1 = ROW_COUNT;

    INSERT INTO dwh.fact_reference_fao (date_sk, domaine, element, produit, espece_race_sk, unite, valeur, flag, batch_id)
    SELECT DISTINCT ON (dwh.sk_date(audit.to_date_safe(p.start_date)), btrim(p.element), btrim(p.item))
           dwh.sk_date(audit.to_date_safe(p.start_date)), 'prix', btrim(p.element), btrim(p.item),
           dwh.sk_espece_libelle(p.item), NULLIF(btrim(p.unit), ''), audit.to_num_safe(p.value), NULLIF(btrim(p.flag), ''), p_batch
    FROM staging.stg_faostat_prix p
    WHERE p.months ILIKE 'Annual%' AND audit.to_num_safe(p.year) BETWEEN 2020 AND 2030
      AND dwh.sk_date(audit.to_date_safe(p.start_date)) > 0
    ON CONFLICT (date_sk, domaine, element, produit) DO UPDATE SET
        espece_race_sk = EXCLUDED.espece_race_sk, unite = EXCLUDED.unite, valeur = EXCLUDED.valeur,
        flag = EXCLUDED.flag, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n2 = ROW_COUNT;
    RETURN n1 + n2;
END $$;

-- ---------------------------------------------------------------------------
-- ORCHESTRATION : controle qualite, dimensions a historique, puis tous les faits, dans le bon ordre.
-- C'est la fonction appelee par le job maitre apres le chargement du staging :  SELECT * FROM dwh.charger_tous_les_faits(<lot>);
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_tous_les_faits(p_batch BIGINT) RETURNS TABLE (fait TEXT, lignes INT)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM audit.controler_qualite(p_batch);
    PERFORM dwh.charger_dim_exploitation(p_batch);
    PERFORM dwh.charger_dim_veterinaire(p_batch);
    RETURN QUERY SELECT 'fact_cheptel'::text,           dwh.charger_fait_cheptel(p_batch);
    RETURN QUERY SELECT 'fact_vaccination'::text,       dwh.charger_fait_vaccination(p_batch);
    RETURN QUERY SELECT 'fact_intervention_veto'::text, dwh.charger_fait_intervention(p_batch);
    RETURN QUERY SELECT 'fact_foyer_maladie'::text,     dwh.charger_fait_foyer(p_batch);
    RETURN QUERY SELECT 'fact_production'::text,        dwh.charger_fait_production(p_batch);
    RETURN QUERY SELECT 'fact_abattage'::text,          dwh.charger_fait_abattage(p_batch);
    RETURN QUERY SELECT 'fact_vente_prix'::text,        dwh.charger_fait_vente(p_batch);
    RETURN QUERY SELECT 'fact_releve_prix'::text,       dwh.charger_fait_releve_prix(p_batch);
    RETURN QUERY SELECT 'fact_alimentation'::text,      dwh.charger_fait_alimentation(p_batch);
    RETURN QUERY SELECT 'fact_mouvement'::text,         dwh.charger_fait_mouvement(p_batch);
    RETURN QUERY SELECT 'fact_gps_position'::text,      dwh.charger_fait_gps(p_batch);
    RETURN QUERY SELECT 'fact_environnement'::text,     dwh.charger_fait_environnement(p_batch);
    RETURN QUERY SELECT 'fact_reference_fao'::text,     dwh.charger_fait_reference_fao(p_batch);
END $$;

\echo === fonctions creees. Lancer, une par une (remplacer 17 par le numero de lot) :
\echo    SELECT dwh.charger_fait_production(17), dwh.charger_fait_mouvement(17), dwh.charger_fait_releve_prix(17);
\echo    SELECT dwh.charger_fait_environnement(17), dwh.charger_fait_reference_fao(17);
\echo    SELECT dwh.charger_fait_gps(17);
