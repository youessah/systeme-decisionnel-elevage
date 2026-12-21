-- ============================================================================
-- CONTROLE DU STAGING : nombre de lignes par table, compare aux volumes attendus
-- A lancer apres j_master_staging :  psql -U postgres -d dwh_elevage -f sql/90_controle_staging.sql
-- Les volumes attendus sont ceux des fichiers sources (defauts volontaires inclus : le staging est brut).
-- ============================================================================
WITH attendu(table_stg, n) AS (VALUES
    ('stg_faostat_elevage', 40),
    ('stg_faostat_prix', 4561),
    ('stg_taux_change', 755),
    ('stg_ndvi', 59296),
    ('stg_meteo_horaire', 157824),
    ('stg_abattage', 2809),
    ('stg_vente', 6662),
    ('stg_releve_prix', 3768),
    ('stg_alimentation', 110437),
    ('stg_ref_especes', 4),
    ('stg_ref_races', 11),
    ('stg_ref_maladies', 9),
    ('stg_ref_vaccins', 7),
    ('stg_ref_lieux', 6),
    ('stg_ref_marches', 6),
    ('stg_ref_destinations', 7),
    ('stg_exploitation', 200),
    ('stg_animal', 35292),
    ('stg_lot_volaille', 725),
    ('stg_suivi_lot_semaine', 11683),
    ('stg_vaccin', 7),
    ('stg_vaccination', 151413),
    ('stg_production', 136258),
    ('stg_mouvement', 8152),
    ('stg_collier', 300),
    ('stg_gps', 395947),
    ('stg_veterinaire', 24),
    ('stg_intervention', 2390),
    ('stg_wahis', 537)
),
reel AS (
    SELECT 'stg_faostat_elevage' AS table_stg, count(*) AS n FROM staging.stg_faostat_elevage
    UNION ALL SELECT 'stg_faostat_prix' AS table_stg, count(*) AS n FROM staging.stg_faostat_prix
    UNION ALL SELECT 'stg_taux_change' AS table_stg, count(*) AS n FROM staging.stg_taux_change
    UNION ALL SELECT 'stg_ndvi' AS table_stg, count(*) AS n FROM staging.stg_ndvi
    UNION ALL SELECT 'stg_meteo_horaire' AS table_stg, count(*) AS n FROM staging.stg_meteo_horaire
    UNION ALL SELECT 'stg_abattage' AS table_stg, count(*) AS n FROM staging.stg_abattage
    UNION ALL SELECT 'stg_vente' AS table_stg, count(*) AS n FROM staging.stg_vente
    UNION ALL SELECT 'stg_releve_prix' AS table_stg, count(*) AS n FROM staging.stg_releve_prix
    UNION ALL SELECT 'stg_alimentation' AS table_stg, count(*) AS n FROM staging.stg_alimentation
    UNION ALL SELECT 'stg_ref_especes' AS table_stg, count(*) AS n FROM staging.stg_ref_especes
    UNION ALL SELECT 'stg_ref_races' AS table_stg, count(*) AS n FROM staging.stg_ref_races
    UNION ALL SELECT 'stg_ref_maladies' AS table_stg, count(*) AS n FROM staging.stg_ref_maladies
    UNION ALL SELECT 'stg_ref_vaccins' AS table_stg, count(*) AS n FROM staging.stg_ref_vaccins
    UNION ALL SELECT 'stg_ref_lieux' AS table_stg, count(*) AS n FROM staging.stg_ref_lieux
    UNION ALL SELECT 'stg_ref_marches' AS table_stg, count(*) AS n FROM staging.stg_ref_marches
    UNION ALL SELECT 'stg_ref_destinations' AS table_stg, count(*) AS n FROM staging.stg_ref_destinations
    UNION ALL SELECT 'stg_exploitation' AS table_stg, count(*) AS n FROM staging.stg_exploitation
    UNION ALL SELECT 'stg_animal' AS table_stg, count(*) AS n FROM staging.stg_animal
    UNION ALL SELECT 'stg_lot_volaille' AS table_stg, count(*) AS n FROM staging.stg_lot_volaille
    UNION ALL SELECT 'stg_suivi_lot_semaine' AS table_stg, count(*) AS n FROM staging.stg_suivi_lot_semaine
    UNION ALL SELECT 'stg_vaccin' AS table_stg, count(*) AS n FROM staging.stg_vaccin
    UNION ALL SELECT 'stg_vaccination' AS table_stg, count(*) AS n FROM staging.stg_vaccination
    UNION ALL SELECT 'stg_production' AS table_stg, count(*) AS n FROM staging.stg_production
    UNION ALL SELECT 'stg_mouvement' AS table_stg, count(*) AS n FROM staging.stg_mouvement
    UNION ALL SELECT 'stg_collier' AS table_stg, count(*) AS n FROM staging.stg_collier
    UNION ALL SELECT 'stg_gps' AS table_stg, count(*) AS n FROM staging.stg_gps
    UNION ALL SELECT 'stg_veterinaire' AS table_stg, count(*) AS n FROM staging.stg_veterinaire
    UNION ALL SELECT 'stg_intervention' AS table_stg, count(*) AS n FROM staging.stg_intervention
    UNION ALL SELECT 'stg_wahis' AS table_stg, count(*) AS n FROM staging.stg_wahis
)
SELECT a.table_stg,
       a.n AS attendu,
       r.n AS reel,
       CASE WHEN a.n = r.n THEN 'OK' ELSE 'ECART' END AS verdict
FROM attendu a
JOIN reel r ON r.table_stg = a.table_stg
ORDER BY (CASE WHEN a.n = r.n THEN 1 ELSE 0 END), a.table_stg;

-- ============================================================================
-- CONTROLE DU CONTENU : la premiere colonne de chaque table ne doit jamais etre vide.
-- Detecte les chargements « decales » ou entierement NULL (mauvais separateur, schema mal ordonne),
-- que le simple comptage de lignes ne voit pas.
-- ============================================================================
WITH controle AS (
    SELECT 'stg_faostat_elevage' AS table_stg, 'code_domaine' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE code_domaine IS NULL OR btrim(code_domaine) = '') AS cle_vide FROM staging.stg_faostat_elevage
    UNION ALL SELECT 'stg_faostat_prix' AS table_stg, 'iso3' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE iso3 IS NULL OR btrim(iso3) = '') AS cle_vide FROM staging.stg_faostat_prix
    UNION ALL SELECT 'stg_wahis' AS table_stg, 'annee' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE annee IS NULL OR btrim(annee) = '') AS cle_vide FROM staging.stg_wahis
    UNION ALL SELECT 'stg_animal' AS table_stg, 'id_animal' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_animal IS NULL OR btrim(id_animal) = '') AS cle_vide FROM staging.stg_animal
    UNION ALL SELECT 'stg_exploitation' AS table_stg, 'id_exploitation' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_exploitation IS NULL OR btrim(id_exploitation) = '') AS cle_vide FROM staging.stg_exploitation
    UNION ALL SELECT 'stg_lot_volaille' AS table_stg, 'id_lot' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_lot IS NULL OR btrim(id_lot) = '') AS cle_vide FROM staging.stg_lot_volaille
    UNION ALL SELECT 'stg_suivi_lot_semaine' AS table_stg, 'id_suivi' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_suivi IS NULL OR btrim(id_suivi) = '') AS cle_vide FROM staging.stg_suivi_lot_semaine
    UNION ALL SELECT 'stg_vaccination' AS table_stg, 'id_vaccination' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_vaccination IS NULL OR btrim(id_vaccination) = '') AS cle_vide FROM staging.stg_vaccination
    UNION ALL SELECT 'stg_vaccin' AS table_stg, 'code_vaccin' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE code_vaccin IS NULL OR btrim(code_vaccin) = '') AS cle_vide FROM staging.stg_vaccin
    UNION ALL SELECT 'stg_mouvement' AS table_stg, 'id_mouvement' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_mouvement IS NULL OR btrim(id_mouvement) = '') AS cle_vide FROM staging.stg_mouvement
    UNION ALL SELECT 'stg_abattage' AS table_stg, 'id_abattage' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_abattage IS NULL OR btrim(id_abattage) = '') AS cle_vide FROM staging.stg_abattage
    UNION ALL SELECT 'stg_production' AS table_stg, 'date' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE date IS NULL OR btrim(date) = '') AS cle_vide FROM staging.stg_production
    UNION ALL SELECT 'stg_alimentation' AS table_stg, 'id_alimentation' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_alimentation IS NULL OR btrim(id_alimentation) = '') AS cle_vide FROM staging.stg_alimentation
    UNION ALL SELECT 'stg_vente' AS table_stg, 'id_transaction' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_transaction IS NULL OR btrim(id_transaction) = '') AS cle_vide FROM staging.stg_vente
    UNION ALL SELECT 'stg_releve_prix' AS table_stg, 'id_releve' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_releve IS NULL OR btrim(id_releve) = '') AS cle_vide FROM staging.stg_releve_prix
    UNION ALL SELECT 'stg_ndvi' AS table_stg, 'date' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE date IS NULL OR btrim(date) = '') AS cle_vide FROM staging.stg_ndvi
    UNION ALL SELECT 'stg_meteo_horaire' AS table_stg, 'pcode_departement' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE pcode_departement IS NULL OR btrim(pcode_departement) = '') AS cle_vide FROM staging.stg_meteo_horaire
    UNION ALL SELECT 'stg_veterinaire' AS table_stg, 'id_veterinaire' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_veterinaire IS NULL OR btrim(id_veterinaire) = '') AS cle_vide FROM staging.stg_veterinaire
    UNION ALL SELECT 'stg_intervention' AS table_stg, 'id_intervention' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_intervention IS NULL OR btrim(id_intervention) = '') AS cle_vide FROM staging.stg_intervention
    UNION ALL SELECT 'stg_collier' AS table_stg, 'id_collier' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_collier IS NULL OR btrim(id_collier) = '') AS cle_vide FROM staging.stg_collier
    UNION ALL SELECT 'stg_gps' AS table_stg, 'id_collier' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_collier IS NULL OR btrim(id_collier) = '') AS cle_vide FROM staging.stg_gps
    UNION ALL SELECT 'stg_taux_change' AS table_stg, 'iso3' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE iso3 IS NULL OR btrim(iso3) = '') AS cle_vide FROM staging.stg_taux_change
    UNION ALL SELECT 'stg_ref_especes' AS table_stg, 'code_espece' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE code_espece IS NULL OR btrim(code_espece) = '') AS cle_vide FROM staging.stg_ref_especes
    UNION ALL SELECT 'stg_ref_races' AS table_stg, 'code_race' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE code_race IS NULL OR btrim(code_race) = '') AS cle_vide FROM staging.stg_ref_races
    UNION ALL SELECT 'stg_ref_maladies' AS table_stg, 'code_maladie' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE code_maladie IS NULL OR btrim(code_maladie) = '') AS cle_vide FROM staging.stg_ref_maladies
    UNION ALL SELECT 'stg_ref_vaccins' AS table_stg, 'code_vaccin' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE code_vaccin IS NULL OR btrim(code_vaccin) = '') AS cle_vide FROM staging.stg_ref_vaccins
    UNION ALL SELECT 'stg_ref_lieux' AS table_stg, 'id_lieu' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_lieu IS NULL OR btrim(id_lieu) = '') AS cle_vide FROM staging.stg_ref_lieux
    UNION ALL SELECT 'stg_ref_marches' AS table_stg, 'id_marche' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_marche IS NULL OR btrim(id_marche) = '') AS cle_vide FROM staging.stg_ref_marches
    UNION ALL SELECT 'stg_ref_destinations' AS table_stg, 'id_destination' AS colonne_cle, count(*) AS lignes, count(*) FILTER (WHERE id_destination IS NULL OR btrim(id_destination) = '') AS cle_vide FROM staging.stg_ref_destinations
)
SELECT table_stg, colonne_cle, lignes, cle_vide,
       CASE WHEN cle_vide = 0 THEN 'OK' ELSE 'CONTENU VIDE OU DECALE' END AS verdict
FROM controle
ORDER BY (CASE WHEN cle_vide = 0 THEN 1 ELSE 0 END), table_stg;
