-- ============================================================================
-- CHARGEMENT EN MASSE DES FICHIERS CSV SIMPLES DANS LE STAGING (15 tables, 18 fichiers)
-- Execute par le job Talend j_stg_csv_copy (composant tSystem) ou a la main :
--   psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -v batch_id=1 -f sql/16_charger_csv.sql
-- Principe : pour chaque table, journal « EN_COURS », vidage, \copy (client psql : lit les fichiers avec
-- les droits de l'utilisateur), batch_id fourni par une valeur par defaut temporaire, journal « SUCCES ».
-- Le staging reste brut : aucun filtre, aucun typage. Les colonnes du fichier sont associees PAR POSITION.
-- Prerequis : sql/09_ajustements_staging.sql execute (colonne fichier_source de stg_wahis).
-- ============================================================================
\set ON_ERROR_STOP on
\encoding UTF8
\if :{?batch_id}
\else
  \echo 'ERREUR : passer -v batch_id=NUMERO (ex. -v batch_id=1)'
  \quit 1
\endif


-- ---------------------------------------------------------------------------
-- stg_faostat_elevage  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_faostat_elevage
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'faostat_elevage', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_faostat_elevage;
ALTER TABLE staging.stg_faostat_elevage ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_faostat_elevage (code_domaine, domaine, code_zone_m49, zone, code_element, element, code_produit_cpc, produit, code_annee, annee, unite, valeur, symbole, description_symbole, note) FROM 'C:/projet11/data/raw/faostat_elevage_cameroun.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_faostat_elevage ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_faostat_elevage), lignes_chargees = (SELECT count(*) FROM staging.stg_faostat_elevage)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'faostat_elevage';

-- ---------------------------------------------------------------------------
-- stg_faostat_prix  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_faostat_prix
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'faostat_prix', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_faostat_prix;
ALTER TABLE staging.stg_faostat_prix ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_faostat_prix (iso3, start_date, end_date, area_code, area_code_m49, area, item_code, item_code_cpc, item, element_code, element, year_code, year, months_code, months, unit, value, flag) FROM 'C:/projet11/data/raw/faostat_prix_cameroun.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_faostat_prix ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_faostat_prix), lignes_chargees = (SELECT count(*) FROM staging.stg_faostat_prix)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'faostat_prix';

-- ---------------------------------------------------------------------------
-- stg_taux_change  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_taux_change
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'taux_change', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_taux_change;
ALTER TABLE staging.stg_taux_change ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_taux_change (iso3, start_date, end_date, area_code, area_code_m49, area, element_code, element, iso_currency_code, currency, year_code, year, months_code, months, unit, value, flag) FROM 'C:/projet11/data/raw/faostat_change_cameroun.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_taux_change ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_taux_change), lignes_chargees = (SELECT count(*) FROM staging.stg_taux_change)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'taux_change';

-- ---------------------------------------------------------------------------
-- stg_ndvi  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ndvi
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ndvi', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ndvi;
ALTER TABLE staging.stg_ndvi ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ndvi (date, adm_level, adm_id, pcode, n_pixels, vim, vim_avg, viq) FROM 'C:/projet11/data/raw/ndvi_cmr_full.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ndvi ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ndvi), lignes_chargees = (SELECT count(*) FROM staging.stg_ndvi)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ndvi';

-- ---------------------------------------------------------------------------
-- stg_meteo_horaire  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_meteo_horaire
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'meteo_horaire', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_meteo_horaire;
ALTER TABLE staging.stg_meteo_horaire ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_meteo_horaire (pcode_departement, departement, horodatage, temperature_c, humidite_pct) FROM 'C:/projet11/data/generated/meteo_horaire_reference.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_meteo_horaire ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_meteo_horaire), lignes_chargees = (SELECT count(*) FROM staging.stg_meteo_horaire)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'meteo_horaire';

-- ---------------------------------------------------------------------------
-- stg_releve_prix  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_releve_prix
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'releve_prix', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_releve_prix;
ALTER TABLE staging.stg_releve_prix ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_releve_prix (id_releve, semaine, id_marche, espece, prix_moyen_kg_vif, prix_min_kg_vif, prix_max_kg_vif, nb_presentes, devise) FROM 'C:/projet11/data/generated/marche/releve_prix.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_releve_prix ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_releve_prix), lignes_chargees = (SELECT count(*) FROM staging.stg_releve_prix)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'releve_prix';

-- ---------------------------------------------------------------------------
-- stg_alimentation  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_alimentation
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'alimentation', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_alimentation;
ALTER TABLE staging.stg_alimentation ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_alimentation (id_alimentation, date_semaine, id_exploitation, espece, id_lot, type_aliment, quantite_kg, prix_unitaire, devise, cout_total, updated_at) FROM 'C:/projet11/data/generated/alimentation/alimentation.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_alimentation ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_alimentation), lignes_chargees = (SELECT count(*) FROM staging.stg_alimentation)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'alimentation';

-- ---------------------------------------------------------------------------
-- stg_ref_especes  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ref_especes
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ref_especes', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ref_especes;
ALTER TABLE staging.stg_ref_especes ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ref_especes (code_espece, espece, groupe, production_principale) FROM 'C:/projet11/data/generated/referentiel/ref_especes.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ref_especes ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ref_especes), lignes_chargees = (SELECT count(*) FROM staging.stg_ref_especes)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ref_especes';

-- ---------------------------------------------------------------------------
-- stg_ref_races  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ref_races
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ref_races', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ref_races;
ALTER TABLE staging.stg_ref_races ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ref_races (code_race, espece, race) FROM 'C:/projet11/data/generated/referentiel/ref_races.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ref_races ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ref_races), lignes_chargees = (SELECT count(*) FROM staging.stg_ref_races)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ref_races';

-- ---------------------------------------------------------------------------
-- stg_ref_maladies  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ref_maladies
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ref_maladies', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ref_maladies;
ALTER TABLE staging.stg_ref_maladies ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ref_maladies (code_maladie, maladie, sigle, categorie, especes_concernees, mot_cle_wahis) FROM 'C:/projet11/data/generated/referentiel/ref_maladies.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ref_maladies ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ref_maladies), lignes_chargees = (SELECT count(*) FROM staging.stg_ref_maladies)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ref_maladies';

-- ---------------------------------------------------------------------------
-- stg_ref_vaccins  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ref_vaccins
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ref_vaccins', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ref_vaccins;
ALTER TABLE staging.stg_ref_vaccins ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ref_vaccins (code_vaccin, vaccin, code_maladie, especes_cibles, rappel_jours) FROM 'C:/projet11/data/generated/referentiel/ref_vaccins.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ref_vaccins ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ref_vaccins), lignes_chargees = (SELECT count(*) FROM staging.stg_ref_vaccins)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ref_vaccins';

-- ---------------------------------------------------------------------------
-- stg_ref_lieux  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ref_lieux
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ref_lieux', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ref_lieux;
ALTER TABLE staging.stg_ref_lieux ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ref_lieux (id_lieu, departement, pcode_departement, region, pcode_region, chef_lieu, latitude, longitude) FROM 'C:/projet11/data/generated/referentiel/ref_lieux.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ref_lieux ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ref_lieux), lignes_chargees = (SELECT count(*) FROM staging.stg_ref_lieux)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ref_lieux';

-- ---------------------------------------------------------------------------
-- stg_ref_marches  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ref_marches
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ref_marches', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ref_marches;
ALTER TABLE staging.stg_ref_marches ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ref_marches (id_marche, nom_marche, ville, pcode_departement, departement, region, latitude, longitude) FROM 'C:/projet11/data/generated/referentiel/ref_marches.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ref_marches ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ref_marches), lignes_chargees = (SELECT count(*) FROM staging.stg_ref_marches)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ref_marches';

-- ---------------------------------------------------------------------------
-- stg_ref_destinations  (1 fichier)
-- ---------------------------------------------------------------------------
\echo === stg_ref_destinations
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'ref_destinations', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_ref_destinations;
ALTER TABLE staging.stg_ref_destinations ALTER COLUMN batch_id SET DEFAULT :batch_id;
\copy staging.stg_ref_destinations (id_destination, destination, categorie) FROM 'C:/projet11/data/generated/referentiel/ref_destinations.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_ref_destinations ALTER COLUMN batch_id DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_ref_destinations), lignes_chargees = (SELECT count(*) FROM staging.stg_ref_destinations)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'ref_destinations';

-- ---------------------------------------------------------------------------
-- stg_wahis  (4 fichiers)
-- ---------------------------------------------------------------------------
\echo === stg_wahis
INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement)
VALUES (:batch_id, 'j_stg_csv_copy', 'wahis', 'MANUEL', 'COMPLET');
TRUNCATE staging.stg_wahis;
ALTER TABLE staging.stg_wahis ALTER COLUMN batch_id SET DEFAULT :batch_id;
ALTER TABLE staging.stg_wahis ALTER COLUMN fichier_source SET DEFAULT 'wahis_quantitatif_2026-10-05.csv';
\copy staging.stg_wahis (annee, semestre, region_mondiale, pays, division_administrative, maladie, genotype_serotype, categorie_animale, event_id, espece, outbreak_id, nouveaux_foyers, sensibles, unites_mesure, cas, mis_a_mort_elimines, abattus_commerciaux, morts, vaccines) FROM 'C:/projet11/data/raw/wahis_quantitatif_2026-10-05.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_wahis ALTER COLUMN fichier_source SET DEFAULT 'wahis_quantitatif_cameroun.csv';
\copy staging.stg_wahis (annee, semestre, region_mondiale, pays, division_administrative, maladie, genotype_serotype, categorie_animale, event_id, espece, outbreak_id, nouveaux_foyers, sensibles, unites_mesure, cas, mis_a_mort_elimines, abattus_commerciaux, morts, vaccines) FROM 'C:/projet11/data/raw/wahis_quantitatif_cameroun.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_wahis ALTER COLUMN fichier_source SET DEFAULT 'wahis_quantitatif_complet.csv';
\copy staging.stg_wahis (annee, semestre, region_mondiale, pays, division_administrative, maladie, genotype_serotype, categorie_animale, event_id, espece, outbreak_id, nouveaux_foyers, sensibles, unites_mesure, cas, mis_a_mort_elimines, abattus_commerciaux, morts, vaccines) FROM 'C:/projet11/data/raw/wahis_quantitatif_complet.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_wahis ALTER COLUMN fichier_source SET DEFAULT 'wahis_quantitatif_simule_2024_2025.csv';
\copy staging.stg_wahis (annee, semestre, region_mondiale, pays, division_administrative, maladie, genotype_serotype, categorie_animale, event_id, espece, outbreak_id, nouveaux_foyers, sensibles, unites_mesure, cas, mis_a_mort_elimines, abattus_commerciaux, morts, vaccines) FROM 'C:/projet11/data/generated/wahis/wahis_quantitatif_simule_2024_2025.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')
ALTER TABLE staging.stg_wahis ALTER COLUMN batch_id DROP DEFAULT;
ALTER TABLE staging.stg_wahis ALTER COLUMN fichier_source DROP DEFAULT;
UPDATE audit.etl_run_log
   SET fin = now(), statut = 'SUCCES',
       lignes_lues = (SELECT count(*) FROM staging.stg_wahis), lignes_chargees = (SELECT count(*) FROM staging.stg_wahis)
 WHERE batch_id = :batch_id AND nom_job = 'j_stg_csv_copy' AND source = 'wahis';

\echo === TERMINE : 15 tables chargees
