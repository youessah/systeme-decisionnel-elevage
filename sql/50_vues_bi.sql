-- ============================================================================
-- PHASE 6 - COUCHE DE RESTITUTION (schema bi) : les 25 indicateurs, definis une fois dans la base
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/50_vues_bi.sql
--
-- PRINCIPE : chaque vue a un grain clair (mois, region, espece...) et des colonnes ADDITIVES (sommes, comptes). Un ratio se calcule
-- dans Power BI par DIVIDE(SUM(numerateur), SUM(denominateur)) : il reste exact quel que soit le filtre (region, espece, periode).
-- Une colonne de ratio est aussi fournie quand elle a un sens au grain de la vue (pour verification par requete SQL).
-- Numerotation des indicateurs = ordre des pages du cahier des charges (page 1 : 1 a 5 ... page 5 : 21 a 25).
-- ============================================================================
\encoding UTF8

CREATE SCHEMA IF NOT EXISTS bi;

-- ---------------------------------------------------------------------------
-- 0. Dimensions de lecture (relations du modele Power BI)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_exploitation_lieu AS
SELECT x.exploitation_sk, x.id_exploitation, x.nom_exploitation, x.systeme_elevage, x.taille, x.est_courant,
       l.lieu_sk, l.region, l.zone AS departement
FROM dwh.dim_exploitation x
JOIN dwh.dim_lieu l ON l.pcode = x.pcode_departement AND l.niveau = 'departement'
WHERE x.exploitation_sk > 0;

CREATE OR REPLACE VIEW bi.d_mois AS
SELECT DISTINCT date_trunc('month', d.date_jour)::date AS mois, d.annee, d.trimestre, d.mois AS numero_mois, d.nom_mois,
       CASE WHEN d.mois <= 6 THEN 1 ELSE 2 END AS semestre
FROM dwh.dim_date d;

CREATE OR REPLACE VIEW bi.d_region AS
SELECT DISTINCT l.region FROM dwh.dim_lieu l WHERE l.region IS NOT NULL AND l.niveau = 'departement';

-- Toutes les especes, y compris le membre « inconnu » (-1) : sans lui, les faits d'espece inconnue n'ont pas de ligne de dimension
-- et Power BI ajoute une case « (Vide) » aux segments.
CREATE OR REPLACE VIEW bi.d_espece AS
SELECT DISTINCT e.espece, e.groupe FROM dwh.dim_espece_race e;

-- ---------------------------------------------------------------------------
-- PAGE 1 / 2 - CHEPTEL  (indicateurs 1, 2, 6, 7, 8, 9)
-- Grain : mois x region x espece. Un fait de cheptel est un instantane mensuel par exploitation et par espece.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_cheptel_mensuel AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, l.region, e.espece, e.groupe,
       sum(f.effectif_debut) AS effectif_debut, sum(f.effectif_fin) AS effectif_fin, sum(f.nb_naissances) AS nb_naissances,
       sum(f.nb_deces) AS nb_deces, sum(f.nb_entrees) AS nb_entrees, sum(f.nb_sorties) AS nb_sorties,
       sum(f.nb_femelles_reproductrices) AS nb_femelles_reproductrices
FROM dwh.fact_cheptel f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
GROUP BY 1, 2, 3, 4, 5;

-- Grain annuel : annee x region x espece.
--   1  Effectif du cheptel            = effectif_fin_annee (effectif du dernier mois de l'annee)
--   2  Taux de mortalite (%)          = deces / effectif_moyen x 100   (effectif_moyen = moyenne des 12 effectifs de fin de mois)
--   6  Cheptel par espece             = effectif_fin_annee par espece
--   7  Taux de croissance (%)         = (effectif_fin_annee - effectif_fin_annee_precedente) / effectif_fin_annee_precedente x 100
--   8  Naissances par an              = naissances
--   9  Taux de reproduction (%)       = naissances / femelles_reproductrices_moyennes x 100
CREATE OR REPLACE VIEW bi.v_cheptel_annuel AS
WITH a AS (
    SELECT annee, region, espece, groupe,
           (array_agg(effectif_fin ORDER BY mois DESC))[1] AS effectif_fin_annee, avg(effectif_fin) AS effectif_moyen,
           sum(nb_naissances) AS naissances, sum(nb_deces) AS deces, sum(nb_entrees) AS entrees, sum(nb_sorties) AS sorties,
           avg(nb_femelles_reproductrices) AS femelles_reproductrices_moyennes, count(*) AS nb_mois
    FROM bi.v_cheptel_mensuel GROUP BY annee, region, espece, groupe)
SELECT a.annee, a.region, a.espece, a.groupe, a.effectif_fin_annee, p.effectif_fin_annee AS effectif_fin_annee_precedente,
       a.effectif_moyen, a.naissances, a.deces, a.entrees, a.sorties, a.femelles_reproductrices_moyennes, a.nb_mois,
       round(100.0 * a.deces / NULLIF(a.effectif_moyen, 0), 2) AS taux_mortalite_pct,
       round(100.0 * (a.effectif_fin_annee - p.effectif_fin_annee) / NULLIF(p.effectif_fin_annee, 0), 2) AS taux_croissance_pct,
       round(100.0 * a.naissances / NULLIF(a.femelles_reproductrices_moyennes, 0), 2) AS taux_reproduction_pct
FROM a LEFT JOIN a p ON p.region = a.region AND p.espece = a.espece AND p.annee = a.annee - 1;

-- ---------------------------------------------------------------------------
-- PAGE 1 - COUVERTURE VACCINALE (indicateur 3) : la vue par exploitation existe deja (08_vues_bi.sql)
--   3  Couverture vaccinale (%) = animaux_a_jour / animaux_eligibles x 100 ; un animal est « a jour » si sa derniere dose reste valide.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_couverture_vaccinale_region AS
SELECT c.mois_debut AS mois, x.region, c.vaccin, sum(c.animaux_eligibles) AS animaux_eligibles, sum(c.animaux_a_jour) AS animaux_a_jour,
       round(100.0 * sum(c.animaux_a_jour) / NULLIF(sum(c.animaux_eligibles), 0), 2) AS couverture_pct
FROM bi.v_couverture_vaccinale c
JOIN (SELECT DISTINCT id_exploitation, region FROM bi.v_exploitation_lieu WHERE est_courant) x ON x.id_exploitation = c.id_exploitation
GROUP BY 1, 2, 3;

-- ---------------------------------------------------------------------------
-- PAGE 1 - PRODUCTION (indicateur 4)
--   4  Production laitiere (litres) = quantite pour le produit LAIT ; rendement = litres / animaux_jours (litres par vache et par jour)
-- ---------------------------------------------------------------------------
-- (DROP : la vue gagne une colonne « espece » qui s'insere au milieu ; CREATE OR REPLACE ne le permet pas. Aucune autre vue ne depend de celle-ci.)
DROP VIEW IF EXISTS bi.v_production_mensuelle;
CREATE VIEW bi.v_production_mensuelle AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, x.region, e.espece, p.code_produit, p.libelle AS produit,
       sum(f.quantite) AS quantite, sum(f.nb_animaux_producteurs) AS animaux_jours, count(*) AS exploitation_jours,
       round(sum(f.quantite) / NULLIF(sum(f.nb_animaux_producteurs), 0), 3) AS rendement_par_animal_jour
FROM dwh.fact_production f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN bi.v_exploitation_lieu x ON x.exploitation_sk = f.exploitation_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
JOIN dwh.dim_produit p ON p.produit_sk = f.produit_sk
WHERE NOT f.est_supprime
GROUP BY 1, 2, 3, 4, 5, 6;

-- ---------------------------------------------------------------------------
-- PAGE 1 / 4 - VENTES  (indicateurs 5, 17, 18 (ventes), 20)
--   5  Prix moyen au kilo (XAF/kg) = montant_xaf / poids_kg (prix REALISE, pondere par le poids vendu)
--   17 Volume vendu                = poids_kg (et nb_tetes)
--   20 Part des ventes exportees   = montant_export_xaf / montant_xaf (en valeur) ; poids_export_kg / poids_kg (en volume)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_vente_mensuelle AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, l.region, e.espece,
       count(*) AS nb_transactions, sum(f.nb_tetes) AS nb_tetes, sum(f.poids_total_kg) AS poids_kg, sum(f.montant_xaf) AS montant_xaf,
       COALESCE(sum(f.montant_xaf) FILTER (WHERE f.est_export), 0) AS montant_export_xaf,
       COALESCE(sum(f.poids_total_kg) FILTER (WHERE f.est_export), 0) AS poids_export_kg,
       round(sum(f.montant_xaf) / NULLIF(sum(f.poids_total_kg), 0), 2) AS prix_moyen_kg_xaf,
       round(100.0 * COALESCE(sum(f.montant_xaf) FILTER (WHERE f.est_export), 0) / NULLIF(sum(f.montant_xaf), 0), 2) AS part_export_valeur_pct
FROM dwh.fact_vente_prix f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
WHERE NOT f.est_supprime
GROUP BY 1, 2, 3, 4;

-- ---------------------------------------------------------------------------
-- PAGE 4 - PRIX RELEVES AUX MARCHES (indicateur 16, et base du modele de prevision)
--   16 Prix par espece (XAF/kg) = prix_x_tetes / nb_presentes (prix releve, pondere par le nombre de tetes presentees)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_releve_prix_mensuel AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, m.nom_marche AS marche, l.region, e.espece,
       sum(f.prix_moyen_kg_xaf * f.nb_presentes) AS prix_x_tetes, sum(f.nb_presentes) AS nb_presentes,
       round(sum(f.prix_moyen_kg_xaf * f.nb_presentes) / NULLIF(sum(f.nb_presentes), 0), 2) AS prix_moyen_kg_xaf
FROM dwh.fact_releve_prix f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN dwh.dim_marche m ON m.marche_sk = f.marche_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
GROUP BY 1, 2, 3, 4, 5;

-- ---------------------------------------------------------------------------
-- PAGE 2 / 4 - ABATTAGES  (indicateurs 10 et 19)
--   10 Poids moyen a l'abattage (kg) = poids_vif_kg / nb_animaux  (les poids du fait sont des TOTAUX du lot abattu)
--   19 Abattages par mois            = nb_animaux
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_abattage_mensuel AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, l.region, e.espece,
       sum(f.nb_animaux) AS nb_animaux, sum(f.poids_vif_kg) AS poids_vif_kg, sum(f.poids_carcasse_kg) AS poids_carcasse_kg,
       round(sum(f.poids_vif_kg) / NULLIF(sum(f.nb_animaux), 0), 1) AS poids_vif_moyen_kg,
       round(100.0 * sum(f.poids_carcasse_kg) / NULLIF(sum(f.poids_vif_kg), 0), 1) AS rendement_carcasse_pct
FROM dwh.fact_abattage f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
WHERE NOT f.est_supprime
GROUP BY 1, 2, 3, 4;

-- ---------------------------------------------------------------------------
-- PAGE 3 - SANTE ANIMALE  (indicateurs 11, 12, 13, 14, 15)
--   11 Foyers de maladies          = nouveaux_foyers (WAHIS + simule, par semestre, region, maladie)
--   12 Taux de morbidite (%)       = nb_malades signales / effectif_fin du mois x 100 (grain mois x region x espece)
--   13 Delai d'intervention (h)    = somme_delai_h / nb_avec_delai
--   14 Cout des traitements (XAF)  = cout_total_xaf (medicaments + honoraires, converti en XAF) ; par malade = cout_total_xaf / nb_malades
--   15 Taux de rappel vaccinal (%) = rappels_a_temps / rappels_echus x 100 ; un rappel est « echu » s'il etait du (animal encore present)
--                                    et que son echeance + 30 jours de tolerance est passee
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_foyers_semestre AS
SELECT f.annee, f.semestre, l.region, COALESCE(m.maladie, 'Non précisée') AS maladie, e.espece, f.origine,
       sum(f.nouveaux_foyers) AS nouveaux_foyers, sum(f.nb_cas) AS nb_cas, sum(f.nb_deces) AS nb_deces
FROM dwh.fact_foyer_maladie f
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
LEFT JOIN dwh.dim_maladie m ON m.maladie_sk = f.maladie_sk AND m.maladie_sk > 0
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
GROUP BY 1, 2, 3, 4, 5, 6;

CREATE OR REPLACE VIEW bi.v_interventions_mensuelles AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, l.region, e.espece, COALESCE(m.maladie, 'Non précisée') AS maladie,
       count(*) AS nb_interventions, COALESCE(sum(f.nb_malades), 0) AS nb_malades, COALESCE(sum(f.nb_traites), 0) AS nb_traites,
       COALESCE(sum(f.nb_deces), 0) AS nb_deces, COALESCE(sum(f.delai_h), 0) AS somme_delai_h, count(f.delai_h) AS nb_avec_delai,
       COALESCE(sum(f.cout_total_xaf), 0) AS cout_total_xaf,
       round(sum(f.delai_h) / NULLIF(count(f.delai_h), 0), 1) AS delai_moyen_h
FROM dwh.fact_intervention_veto f
JOIN dwh.dim_date d ON d.date_sk = f.date_signalement_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
LEFT JOIN dwh.dim_maladie m ON m.maladie_sk = f.maladie_sk AND m.maladie_sk > 0
WHERE NOT f.est_supprime
GROUP BY 1, 2, 3, 4, 5;

CREATE OR REPLACE VIEW bi.v_morbidite_mensuelle AS
SELECT c.mois, c.annee, c.region, c.espece, c.effectif_fin, COALESCE(i.nb_malades, 0) AS nb_malades,
       COALESCE(i.nb_interventions, 0) AS nb_interventions,
       round(100.0 * COALESCE(i.nb_malades, 0) / NULLIF(c.effectif_fin, 0), 3) AS taux_morbidite_pct
FROM bi.v_cheptel_mensuel c
LEFT JOIN (SELECT mois, region, espece, sum(nb_malades) AS nb_malades, sum(nb_interventions) AS nb_interventions
           FROM bi.v_interventions_mensuelles GROUP BY 1, 2, 3) i
       ON i.mois = c.mois AND i.region = c.region AND i.espece = c.espece;

CREATE OR REPLACE VIEW bi.v_rappels_vaccinaux_mensuels AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, l.region, v.libelle AS vaccin,
       count(*) FILTER (WHERE f.rappel_a_temps IS NOT NULL) AS rappels_echus, count(*) FILTER (WHERE f.rappel_a_temps) AS rappels_a_temps,
       round(100.0 * count(*) FILTER (WHERE f.rappel_a_temps) / NULLIF(count(*) FILTER (WHERE f.rappel_a_temps IS NOT NULL), 0), 1) AS taux_rappel_pct
FROM dwh.fact_vaccination f
JOIN dwh.dim_date d ON d.date_sk = f.date_rappel_prevue_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
JOIN dwh.dim_vaccin v ON v.vaccin_sk = f.vaccin_sk
WHERE NOT f.est_supprime AND f.rappel_du
GROUP BY 1, 2, 3, 4;

-- ---------------------------------------------------------------------------
-- PAGE 5 - ALIMENTATION  (indicateurs 21, 22) et MARGE (indicateur 18)
--   21 Consommation de fourrage (kg)     = quantite_kg pour les aliments dont est_fourrage est vrai
--   22 Cout d'alimentation par animal    = cout_alimentation_xaf / effectif_fin (grain mois x region x espece)
--   18 Marge de l'eleveur (XAF)          = ventes_xaf - alimentation_xaf, sur la meme region, espece et periode.
--      HYPOTHESE SIMPLIFICATRICE : seul le cout d'alimentation est deduit (aucune donnee sur la main-d'oeuvre, les soins, le loyer).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_alimentation_mensuelle AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, x.region, x.departement, e.espece, a.type_aliment, a.libelle AS aliment,
       a.est_fourrage, sum(f.quantite_kg) AS quantite_kg, sum(f.cout_xaf) AS cout_xaf
FROM dwh.fact_alimentation f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN bi.v_exploitation_lieu x ON x.exploitation_sk = f.exploitation_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
JOIN dwh.dim_aliment a ON a.aliment_sk = f.aliment_sk
WHERE NOT f.est_supprime
GROUP BY 1, 2, 3, 4, 5, 6, 7, 8;

CREATE OR REPLACE VIEW bi.v_cout_alimentation_animal AS
SELECT c.mois, c.annee, c.region, c.espece, c.effectif_fin, COALESCE(a.cout_xaf, 0) AS cout_alimentation_xaf,
       COALESCE(a.quantite_kg, 0) AS quantite_kg,
       round(COALESCE(a.cout_xaf, 0) / NULLIF(c.effectif_fin, 0), 2) AS cout_par_animal_xaf
FROM bi.v_cheptel_mensuel c
LEFT JOIN (SELECT mois, region, espece, sum(cout_xaf) AS cout_xaf, sum(quantite_kg) AS quantite_kg
           FROM bi.v_alimentation_mensuelle GROUP BY 1, 2, 3) a
       ON a.mois = c.mois AND a.region = c.region AND a.espece = c.espece;

CREATE OR REPLACE VIEW bi.v_marge_mensuelle AS
WITH v AS (SELECT mois, region, espece, sum(montant_xaf) AS ventes_xaf FROM bi.v_vente_mensuelle GROUP BY 1, 2, 3),
     a AS (SELECT mois, region, espece, sum(cout_xaf) AS alimentation_xaf FROM bi.v_alimentation_mensuelle GROUP BY 1, 2, 3)
SELECT COALESCE(v.mois, a.mois) AS mois, COALESCE(v.region, a.region) AS region, COALESCE(v.espece, a.espece) AS espece,
       COALESCE(v.ventes_xaf, 0) AS ventes_xaf, COALESCE(a.alimentation_xaf, 0) AS alimentation_xaf,
       COALESCE(v.ventes_xaf, 0) - COALESCE(a.alimentation_xaf, 0) AS marge_xaf
FROM v FULL JOIN a ON a.mois = v.mois AND a.region = v.region AND a.espece = v.espece;

-- ---------------------------------------------------------------------------
-- PAGE 5 - ENVIRONNEMENT ET TRANSHUMANCE  (indicateurs 23, 24, 25)
--   23 Indice de paturage (NDVI)       = ndvi_moyen (derniere valeur decadaire connue, moyenne sur le mois)
--   25 Jours de stress thermique       = jours_stress_thermique (THI maximal du jour superieur a 78)
--   24 Distances de transhumance (km)  = distance_km_totale / nb_mouvements (distance moyenne) ; mouvements de type transhumance
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_environnement_mensuel AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, l.region, l.zone AS departement,
       avg(f.ndvi) AS ndvi_moyen, avg(f.temp_moy_c) AS temperature_moyenne_c, avg(f.humidite_moy_pct) AS humidite_moyenne_pct,
       avg(f.indice_thi_max) AS thi_max_moyen, count(*) FILTER (WHERE f.stress_thermique) AS jours_stress_thermique, count(*) AS nb_jours
FROM dwh.fact_environnement f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
GROUP BY 1, 2, 3, 4;

CREATE OR REPLACE VIEW bi.v_transhumance_mensuelle AS
SELECT date_trunc('month', d.date_jour)::date AS mois, d.annee, x.region AS region_origine, e.espece, f.libelle_destination AS destination,
       count(*) AS nb_mouvements, sum(f.nb_tetes) AS nb_tetes, sum(f.distance_km) AS distance_km_totale, max(f.distance_km) AS distance_km_max,
       round(sum(f.distance_km) / NULLIF(count(*), 0), 1) AS distance_moyenne_km
FROM dwh.fact_mouvement f
JOIN dwh.dim_date d ON d.date_sk = f.date_sk
JOIN bi.v_exploitation_lieu x ON x.exploitation_sk = f.exploitation_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = f.espece_race_sk
WHERE NOT f.est_supprime AND f.type_mouvement ILIKE '%transhum%'
GROUP BY 1, 2, 3, 4, 5;

-- ---------------------------------------------------------------------------
-- MACHINE LEARNING ET NLP : vues de lecture (les resultats vivent dans le schema ml)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_ml_risque_sanitaire AS
SELECT r.exploitation_sk, x.id_exploitation, x.nom_exploitation, x.region, x.departement, d.date_jour AS mois,
       r.proba_risque, r.classe_risque, r.facteurs_cles, r.version_modele
FROM ml.ml_risque_sanitaire r
JOIN dwh.dim_date d ON d.date_sk = r.date_sk
JOIN bi.v_exploitation_lieu x ON x.exploitation_sk = r.exploitation_sk;

CREATE OR REPLACE VIEW bi.v_prix_reel_et_prevu AS
WITH vol AS (SELECT mois, espece, sum(poids_kg) AS poids_kg FROM bi.v_vente_mensuelle GROUP BY 1, 2),
     rel AS (SELECT mois, espece, sum(prix_x_tetes) / NULLIF(sum(nb_presentes), 0) AS prix FROM bi.v_releve_prix_mensuel GROUP BY 1, 2)
SELECT rel.mois, rel.espece, round(rel.prix, 2) AS prix_kg_xaf, NULL::numeric AS borne_basse, NULL::numeric AS borne_haute,
       vol.poids_kg AS volume_kg, 'réel'::text AS nature
FROM rel LEFT JOIN vol ON vol.mois = rel.mois AND vol.espece = rel.espece
UNION ALL
SELECT d.date_jour, e.espece, p.prix_kg_prevu_xaf, p.prix_kg_borne_basse, p.prix_kg_borne_haute, p.volume_prevu_kg, 'prévu'::text
FROM ml.ml_prevision_prix p
JOIN dwh.dim_date d ON d.date_sk = p.date_sk
JOIN dwh.dim_espece_race e ON e.espece_race_sk = p.espece_race_sk
WHERE p.version_modele = 'prix_v1';

CREATE OR REPLACE VIEW bi.v_ml_anomalies_gps AS
SELECT a.id_collier, d.date_jour AS jour, a.exploitation_sk, x.id_exploitation, x.region, a.score_anomalie, a.type_suppose, a.version_modele
FROM ml.ml_anomalies_gps a
JOIN dwh.dim_date d ON d.date_sk = a.date_sk
LEFT JOIN bi.v_exploitation_lieu x ON x.exploitation_sk = a.exploitation_sk;

CREATE OR REPLACE VIEW bi.v_nlp_symptomes AS
SELECT date_trunc('month', d.date_jour)::date AS mois, l.region, e.entite AS symptome,
       count(*) FILTER (WHERE NOT e.est_nie) AS mentions_presentes, count(*) FILTER (WHERE e.est_nie) AS mentions_niees
FROM ml.nlp_extractions_veto e
JOIN dwh.fact_intervention_veto f ON f.id_intervention = e.id_intervention
JOIN dwh.dim_date d ON d.date_sk = f.date_signalement_sk
JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
WHERE e.type_entite = 'symptome' AND e.version_modele = 'nlp_v1' AND NOT f.est_supprime
GROUP BY 1, 2, 3;

CREATE OR REPLACE VIEW bi.v_nlp_resume_foyers AS
SELECT r.region, r.periode_debut, r.periode_fin, r.resume, r.nb_documents
FROM ml.nlp_resume_foyers r WHERE r.version_modele = 'resume_v1';

CREATE OR REPLACE VIEW bi.v_ml_metriques AS
SELECT m.modele, m.version_modele, m.metrique, m.valeur, m.jeu_evaluation
FROM ml.ml_metrique m
WHERE m.calcule_le = (SELECT max(x.calcule_le) FROM ml.ml_metrique x WHERE x.modele = m.modele AND x.version_modele = m.version_modele);

-- ---------------------------------------------------------------------------
-- PILOTAGE DE L'ETL (page supplementaire) : dernier chargement et historique (40_incremental.sql), qualite et rejets
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW bi.v_qualite_rejets AS
SELECT r.source, r.code_motif AS motif, r.action, count(*) AS nb_lignes
FROM audit.v_rejets_actifs r GROUP BY 1, 2, 3;

CREATE OR REPLACE VIEW bi.v_evaluation_qualite AS
SELECT * FROM audit.v_evaluation_regles;

\echo === 25 indicateurs, vues de lecture ML et NLP et vues de pilotage crees dans le schema bi
SELECT count(*) AS vues_bi FROM information_schema.views WHERE table_schema = 'bi';
