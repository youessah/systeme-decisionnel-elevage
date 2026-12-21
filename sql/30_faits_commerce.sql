-- ============================================================================
-- PHASE 5 - CHARGEMENT DES FAITS, BLOC 1 : COMMERCE (ventes, abattages, alimentation)
-- Prerequis : 10_charger_dimensions.sql, 20_controle_qualite.sql, 22_couche_propre.sql executes,
--             SELECT * FROM audit.controler_qualite(<lot>) execute, dwh.charger_dim_exploitation(<lot>) execute.
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/30_faits_commerce.sql
-- Chaque fonction est idempotente (INSERT ... ON CONFLICT DO UPDATE) et renvoie le nombre de lignes ecrites.
-- Les lignes dont la date est hors du calendrier (2020-2030) sont ecartees : le calendrier n'a pas de membre « inconnu ».
-- ============================================================================
\encoding UTF8

-- ---------------------------------------------------------------------------
-- fact_vente_prix : une ligne par transaction, montants convertis en francs CFA
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_vente(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_vente_prix (
        id_transaction, id_animal, id_lot, date_sk, exploitation_sk, espece_race_sk, lieu_sk, produit_sk, marche_sk,
        devise_sk, destination, destination_categorie, est_export, nb_tetes, poids_total_kg, prix_total_devise,
        prix_kg_xaf, montant_xaf, batch_id)
    SELECT v.id_transaction, v.id_animal, v.id_lot, dwh.sk_date(v.date_transaction), z.exploitation_sk,
           dwh.sk_espece_race(v.espece), dwh.sk_lieu_exploitation(z.exploitation_sk),
           (SELECT p.produit_sk FROM dwh.dim_produit p WHERE p.code_produit = 'VIF'),
           COALESCE((SELECT m.marche_sk FROM dwh.dim_marche m WHERE m.id_marche = v.id_marche), -1),
           COALESCE((SELECT d.devise_sk FROM dwh.dim_devise d WHERE d.code_iso = v.devise), -1),
           v.destination, v.destination_categorie, COALESCE(v.destination_categorie = 'export', FALSE),
           v.nb_tetes, v.poids_total_kg, v.prix_total,
           round(v.prix_total * z.taux / NULLIF(v.poids_total_kg, 0), 2),
           round(v.prix_total * z.taux, 2),
           p_batch
    FROM staging.v_vente_propre v
    CROSS JOIN LATERAL (SELECT dwh.sk_exploitation(v.id_exploitation, v.date_transaction) AS exploitation_sk,
                               dwh.taux_xaf(v.devise, v.date_transaction) AS taux) z
    WHERE dwh.sk_date(v.date_transaction) > 0
    ON CONFLICT (id_transaction) DO UPDATE SET
        id_animal = EXCLUDED.id_animal, id_lot = EXCLUDED.id_lot, date_sk = EXCLUDED.date_sk,
        exploitation_sk = EXCLUDED.exploitation_sk, espece_race_sk = EXCLUDED.espece_race_sk, lieu_sk = EXCLUDED.lieu_sk,
        produit_sk = EXCLUDED.produit_sk, marche_sk = EXCLUDED.marche_sk, devise_sk = EXCLUDED.devise_sk,
        destination = EXCLUDED.destination, destination_categorie = EXCLUDED.destination_categorie,
        est_export = EXCLUDED.est_export, nb_tetes = EXCLUDED.nb_tetes, poids_total_kg = EXCLUDED.poids_total_kg,
        prix_total_devise = EXCLUDED.prix_total_devise, prix_kg_xaf = EXCLUDED.prix_kg_xaf,
        montant_xaf = EXCLUDED.montant_xaf, est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_abattage : une ligne par animal ou par lot abattu (poids = TOTAL de la ligne ; moyenne = somme poids / somme animaux)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_abattage(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_abattage (
        id_abattage, id_animal, id_lot, date_sk, exploitation_sk, espece_race_sk, lieu_sk, abattoir, statut_inspection,
        nb_animaux, poids_vif_kg, poids_carcasse_kg, batch_id)
    SELECT b.id_abattage, b.id_animal, b.id_lot, dwh.sk_date(b.date_abattage), z.exploitation_sk,
           dwh.sk_espece_race(b.espece), dwh.sk_lieu_exploitation(z.exploitation_sk),
           b.abattoir, b.statut_inspection, COALESCE(b.nb_animaux, 1), b.poids_vif_kg, b.poids_carcasse_kg, p_batch
    FROM staging.v_abattage_propre b
    CROSS JOIN LATERAL (SELECT dwh.sk_exploitation(b.id_exploitation, b.date_abattage) AS exploitation_sk) z
    WHERE dwh.sk_date(b.date_abattage) > 0
    ON CONFLICT (id_abattage) DO UPDATE SET
        id_animal = EXCLUDED.id_animal, id_lot = EXCLUDED.id_lot, date_sk = EXCLUDED.date_sk,
        exploitation_sk = EXCLUDED.exploitation_sk, espece_race_sk = EXCLUDED.espece_race_sk, lieu_sk = EXCLUDED.lieu_sk,
        abattoir = EXCLUDED.abattoir, statut_inspection = EXCLUDED.statut_inspection, nb_animaux = EXCLUDED.nb_animaux,
        poids_vif_kg = EXCLUDED.poids_vif_kg, poids_carcasse_kg = EXCLUDED.poids_carcasse_kg,
        est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- fact_alimentation : une ligne par semaine, exploitation, espece (ou lot) et aliment ; cout converti en francs CFA
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.charger_fait_alimentation(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    INSERT INTO dwh.fact_alimentation (
        id_alimentation, id_lot, date_sk, exploitation_sk, espece_race_sk, aliment_sk, devise_sk, quantite_kg,
        prix_unitaire_devise, cout_devise, cout_xaf, batch_id)
    SELECT f.id_alimentation, f.id_lot, dwh.sk_date(f.date_semaine), z.exploitation_sk, dwh.sk_espece_race(f.espece),
           COALESCE((SELECT a.aliment_sk FROM dwh.dim_aliment a WHERE a.code_aliment = f.type_aliment), -1),
           COALESCE((SELECT d.devise_sk FROM dwh.dim_devise d WHERE d.code_iso = f.devise), -1),
           f.quantite_kg, round(f.prix_unitaire, 2), round(f.cout_total, 2), round(f.cout_total * z.taux, 2), p_batch
    FROM staging.v_alimentation_propre f
    CROSS JOIN LATERAL (SELECT dwh.sk_exploitation(f.id_exploitation, f.date_semaine) AS exploitation_sk,
                               dwh.taux_xaf(f.devise, f.date_semaine) AS taux) z
    WHERE dwh.sk_date(f.date_semaine) > 0 AND f.quantite_kg IS NOT NULL
    ON CONFLICT (id_alimentation) DO UPDATE SET
        id_lot = EXCLUDED.id_lot, date_sk = EXCLUDED.date_sk, exploitation_sk = EXCLUDED.exploitation_sk,
        espece_race_sk = EXCLUDED.espece_race_sk, aliment_sk = EXCLUDED.aliment_sk, devise_sk = EXCLUDED.devise_sk,
        quantite_kg = EXCLUDED.quantite_kg, prix_unitaire_devise = EXCLUDED.prix_unitaire_devise,
        cout_devise = EXCLUDED.cout_devise, cout_xaf = EXCLUDED.cout_xaf, est_supprime = FALSE, batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

\echo === fonctions creees. Lancer, dans cet ordre (remplacer 11 par le numero de lot) :
\echo    SELECT * FROM dwh.charger_dim_exploitation(11);
\echo    SELECT dwh.charger_fait_vente(11), dwh.charger_fait_abattage(11), dwh.charger_fait_alimentation(11);
