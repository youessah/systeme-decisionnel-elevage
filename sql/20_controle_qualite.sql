-- ============================================================================
-- PHASE 5 - CONTROLE QUALITE DU STAGING
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/20_controle_qualite.sql
-- Cree : fonctions de lecture sure, table des regles, fonction audit.controler_qualite(batch).
-- Politique appliquee a chaque anomalie detectee (colonne audit.etl_reject.action) :
--   REJET    : la ligne est ecartee (donnee incoherente ou inutilisable)
--   CORRIGE  : la ligne est chargee APRES correction (la correction est decrite dans la regle)
--   AVERT    : la ligne est chargee telle quelle, l'anomalie est seulement signalee
-- Le staging n'est JAMAIS modifie : les corrections sont appliquees par les vues de la couche propre (fichier 22).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 0. Table des rejets : ajout de la colonne « action »
-- ---------------------------------------------------------------------------
ALTER TABLE audit.etl_reject ADD COLUMN IF NOT EXISTS action TEXT NOT NULL DEFAULT 'REJET';
CREATE INDEX IF NOT EXISTS ix_reject_source_cle ON audit.etl_reject (source, cle_naturelle, batch_id);

-- ---------------------------------------------------------------------------
-- 1. Fonctions de lecture « sure » : renvoient NULL au lieu de faire echouer la requete
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION audit.to_date_safe(t TEXT) RETURNS DATE LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF t IS NULL OR btrim(t) !~ '^\d{4}-\d{2}-\d{2}' THEN RETURN NULL; END IF;   -- format ISO uniquement
    RETURN left(btrim(t), 10)::date;
EXCEPTION WHEN others THEN RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION audit.to_date_flex(t TEXT) RETURNS DATE LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF t IS NULL THEN RETURN NULL; END IF;
    IF btrim(t) ~ '^\d{4}-\d{2}-\d{2}' THEN RETURN left(btrim(t), 10)::date; END IF;
    IF btrim(t) ~ '^\d{2}/\d{2}/\d{4}$' THEN RETURN to_date(btrim(t), 'DD/MM/YYYY'); END IF;
    RETURN NULL;
EXCEPTION WHEN others THEN RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION audit.to_ts_safe(t TEXT) RETURNS TIMESTAMP LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF t IS NULL OR btrim(t) !~ '^\d{4}-\d{2}-\d{2}' THEN RETURN NULL; END IF;
    RETURN replace(btrim(t), 'T', ' ')::timestamp;
EXCEPTION WHEN others THEN RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION audit.to_num_safe(t TEXT) RETURNS NUMERIC LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF t IS NULL OR btrim(t) !~ '^-?\d+([.,]\d+)?$' THEN RETURN NULL; END IF;     -- accepte la virgule decimale
    RETURN replace(btrim(t), ',', '.')::numeric;
EXCEPTION WHEN others THEN RETURN NULL;
END $$;

-- ---------------------------------------------------------------------------
-- 2. Catalogue des regles (documentation du controle, repris dans le dossier)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS audit.regle_qualite (
    source       TEXT NOT NULL,
    code_motif   TEXT NOT NULL,
    action       TEXT NOT NULL,
    description  TEXT NOT NULL,
    traitement   TEXT NOT NULL,
    PRIMARY KEY (source, code_motif)
);

INSERT INTO audit.regle_qualite (source, code_motif, action, description, traitement) VALUES
 ('animal',      'DATE_SORTIE_AVANT_ENTREE', 'REJET',   'date de sortie anterieure a la date d''entree', 'ligne ecartee'),
 ('animal',      'SEXE_MANQUANT',            'CORRIGE', 'sexe non renseigne',                             'sexe := Inconnu'),
 ('animal',      'ESPECE_MAL_ECRITE',        'CORRIGE', 'espece ecrite au singulier ou en minuscules',    'normalisee (Bovins, Ovins, Caprins)'),
 ('vaccination', 'DATE_FUTURE',              'REJET',   'date de vaccination apres la fin de la periode', 'ligne ecartee'),
 ('vaccination', 'VETERINAIRE_MANQUANT',     'CORRIGE', 'veterinaire non renseigne',                      'rattachee au veterinaire inconnu (-1)'),
 ('vaccination', 'DOUBLON',                  'REJET',   'ligne identique a une autre (hors identifiant)', 'seule la premiere est conservee'),
 ('abattage',    'POIDS_NEGATIF',            'REJET',   'poids vif negatif',                              'ligne ecartee'),
 ('abattage',    'DATE_ABSENTE',             'REJET',   'date d''abattage absente ou illisible',          'ligne ecartee'),
 ('abattage',    'CARCASSE_SUPERIEURE_AU_POIDS_VIF', 'REJET', 'poids de carcasse superieur au poids vif', 'ligne ecartee'),
 ('vente',       'PRIX_NEGATIF',             'REJET',   'prix total negatif',                             'ligne ecartee'),
 ('vente',       'POIDS_NUL',                'REJET',   'poids total nul',                                'ligne ecartee'),
 ('vente',       'DATE_FUTURE',              'REJET',   'date de transaction apres la fin de la periode', 'ligne ecartee'),
 ('vente',       'DOUBLON',                  'REJET',   'ligne identique a une autre (hors identifiant)', 'seule la premiere est conservee'),
 ('alimentation','QUANTITE_NEGATIVE',        'REJET',   'quantite negative',                              'ligne ecartee'),
 ('alimentation','UNITE_EN_TONNES',          'CORRIGE', 'cout total plus de 50 fois superieur a quantite x prix unitaire (quantite saisie en tonnes)', 'quantite := quantite x 1000'),
 ('alimentation','PRIX_MANQUANT',            'CORRIGE', 'prix unitaire absent',                           'prix := mediane du meme aliment et de la meme devise'),
 ('production',  'DATE_EN_TEXTE',            'CORRIGE', 'date saisie en jj/mm/aaaa',                      'convertie en date'),
 ('production',  'DECIMALE_VIRGULE',         'CORRIGE', 'litres saisis avec une virgule decimale',        'virgule remplacee par un point'),
 ('production',  'LITRES_NEGATIFS',          'REJET',   'litres negatifs',                                'ligne ecartee'),
 ('production',  'VALEUR_ABERRANTE',         'REJET',   'litres superieurs a 4 fois la mediane de l''exploitation', 'ligne ecartee'),
 ('mouvement',   'ARRIVEE_AVANT_DEPART',     'REJET',   'date d''arrivee anterieure a la date de depart', 'ligne ecartee'),
 ('mouvement',   'COORDONNEES_INVERSEES',    'CORRIGE', 'latitude et longitude hors du Cameroun (inversees)', 'latitude et longitude echangees'),
 ('mouvement',   'DISTANCE_NEGATIVE',        'CORRIGE', 'distance negative',                              'valeur absolue'),
 ('mouvement',   'DOUBLON',                  'REJET',   'ligne identique a une autre (hors identifiant)', 'seule la premiere est conservee'),
 ('intervention','COMPTE_RENDU_VIDE',        'AVERT',   'compte rendu absent',                            'charge sans texte (NLP impossible)'),
 ('intervention','COUT_NEGATIF',             'REJET',   'cout des medicaments negatif',                   'ligne ecartee'),
 ('intervention','DATE_INTERVENTION_ABSENTE','AVERT',   'date d''intervention absente',                   'chargee, delai d''intervention inconnu'),
 ('intervention','INTERVENTION_AVANT_SIGNALEMENT','REJET','intervention anterieure au signalement',       'ligne ecartee'),
 ('intervention','DOUBLON',                  'REJET',   'ligne identique a une autre (hors identifiant)', 'seule la premiere est conservee')
ON CONFLICT (source, code_motif) DO UPDATE
   SET action = EXCLUDED.action, description = EXCLUDED.description, traitement = EXCLUDED.traitement;

-- ---------------------------------------------------------------------------
-- 3. Fonction de controle : ecrit les anomalies dans audit.etl_reject, puis renvoie le decompte par regle
--    Idempotente : relancer le meme lot remplace ses propres anomalies.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION audit.controler_qualite(
        p_batch BIGINT,
        p_fin   DATE DEFAULT DATE '2025-12-31')
RETURNS TABLE (src TEXT, motif TEXT, act TEXT, nombre INT)
LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM audit.etl_reject
     WHERE batch_id = p_batch
       AND source IN ('animal','vaccination','abattage','vente','alimentation','production','mouvement','intervention');

    -- ------------------------------------------------------------------ animal
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'animal', a.id_animal, 'DATE_SORTIE_AVANT_ENTREE', 'REJET',
           'date_sortie ' || a.date_sortie || ' < date_entree ' || a.date_entree, to_jsonb(a) - 'batch_id' - 'charge_le'
    FROM staging.stg_animal a
    WHERE audit.to_date_safe(a.date_sortie) < audit.to_date_safe(a.date_entree);

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'animal', a.id_animal, 'SEXE_MANQUANT', 'CORRIGE', 'sexe := Inconnu', to_jsonb(a) - 'batch_id' - 'charge_le'
    FROM staging.stg_animal a
    WHERE NULLIF(btrim(a.sexe), '') IS NULL;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'animal', a.id_animal, 'ESPECE_MAL_ECRITE', 'CORRIGE', 'espece « ' || a.espece || ' » normalisee', to_jsonb(a) - 'batch_id' - 'charge_le'
    FROM staging.stg_animal a
    WHERE a.espece NOT IN ('Bovins', 'Ovins', 'Caprins')
      AND lower(rtrim(btrim(a.espece), 's')) IN ('bovin', 'ovin', 'caprin');

    -- ------------------------------------------------------------------ vaccination
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'vaccination', v.id_vaccination, 'DATE_FUTURE', 'REJET',
           'date_vaccination ' || v.date_vaccination || ' > ' || p_fin, to_jsonb(v) - 'batch_id' - 'charge_le'
    FROM staging.stg_vaccination v
    WHERE audit.to_date_safe(v.date_vaccination) > p_fin;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'vaccination', v.id_vaccination, 'VETERINAIRE_MANQUANT', 'CORRIGE', 'veterinaire := inconnu',
           to_jsonb(v) - 'batch_id' - 'charge_le'
    FROM staging.stg_vaccination v
    WHERE NULLIF(btrim(v.id_veterinaire), '') IS NULL;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'vaccination', x.id_vaccination, 'DOUBLON', 'REJET', 'identique a une ligne d''identifiant plus petit',
           to_jsonb(x) - 'rn' - 'batch_id' - 'charge_le'
    FROM (SELECT v.*, row_number() OVER (
                PARTITION BY v.id_exploitation, v.id_animal, v.id_lot, v.espece, v.code_vaccin, v.vaccin, v.maladie_ciblee,
                             v.numero_dose, v.date_vaccination, v.date_rappel_prevue, v.date_rappel_realisee,
                             v.id_veterinaire, v.nb_animaux_vaccines
                ORDER BY v.id_vaccination) AS rn
          FROM staging.stg_vaccination v) x
    WHERE x.rn > 1;

    -- ------------------------------------------------------------------ abattage
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'abattage', b.id_abattage, 'POIDS_NEGATIF', 'REJET', 'poids_vif_kg = ' || b.poids_vif_kg, to_jsonb(b) - 'batch_id' - 'charge_le'
    FROM staging.stg_abattage b
    WHERE audit.to_num_safe(b.poids_vif_kg) < 0;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'abattage', b.id_abattage, 'DATE_ABSENTE', 'REJET', 'date_abattage = « ' || COALESCE(b.date_abattage, 'NULL') || ' »',
           to_jsonb(b) - 'batch_id' - 'charge_le'
    FROM staging.stg_abattage b
    WHERE audit.to_date_safe(b.date_abattage) IS NULL;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'abattage', b.id_abattage, 'CARCASSE_SUPERIEURE_AU_POIDS_VIF', 'REJET',
           'carcasse ' || b.poids_carcasse_kg || ' > vif ' || b.poids_vif_kg, to_jsonb(b) - 'batch_id' - 'charge_le'
    FROM staging.stg_abattage b
    WHERE audit.to_num_safe(b.poids_vif_kg) > 0
      AND audit.to_num_safe(b.poids_carcasse_kg) > audit.to_num_safe(b.poids_vif_kg);

    -- ------------------------------------------------------------------ vente
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'vente', s.id_transaction, 'PRIX_NEGATIF', 'REJET', 'prix_total = ' || s.prix_total, to_jsonb(s) - 'batch_id' - 'charge_le'
    FROM staging.stg_vente s
    WHERE audit.to_num_safe(s.prix_total) < 0;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'vente', s.id_transaction, 'POIDS_NUL', 'REJET', 'poids_total_kg = ' || s.poids_total_kg, to_jsonb(s) - 'batch_id' - 'charge_le'
    FROM staging.stg_vente s
    WHERE audit.to_num_safe(s.poids_total_kg) = 0;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'vente', s.id_transaction, 'DATE_FUTURE', 'REJET', 'date_transaction ' || s.date_transaction || ' > ' || p_fin,
           to_jsonb(s) - 'batch_id' - 'charge_le'
    FROM staging.stg_vente s
    WHERE audit.to_date_safe(s.date_transaction) > p_fin;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'vente', x.id_transaction, 'DOUBLON', 'REJET', 'identique a une ligne d''identifiant plus petit',
           to_jsonb(x) - 'rn' - 'batch_id' - 'charge_le'
    FROM (SELECT s.*, row_number() OVER (
                PARTITION BY s.date_transaction, s.id_marche, s.marche, s.region, s.id_exploitation, s.id_animal, s.id_lot,
                             s.espece, s.nb_tetes, s.poids_total_kg, s.prix_total, s.devise, s.destination_categorie, s.destination
                ORDER BY s.id_transaction) AS rn
          FROM staging.stg_vente s) x
    WHERE x.rn > 1;

    -- ------------------------------------------------------------------ alimentation
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'alimentation', f.id_alimentation, 'QUANTITE_NEGATIVE', 'REJET', 'quantite_kg = ' || f.quantite_kg, to_jsonb(f) - 'batch_id' - 'charge_le'
    FROM staging.stg_alimentation f
    WHERE audit.to_num_safe(f.quantite_kg) < 0;

    -- UNITE_EN_TONNES : le cout total est calcule sur la quantite d'origine ; si la quantite a ete saisie en tonnes
    -- (donc 1000 fois trop petite), le cout devient environ 1000 fois superieur a |quantite| x prix unitaire.
    -- La valeur absolue traite aussi la ligne qui cumule les deux defauts (tonnes et quantite negative).
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'alimentation', f.id_alimentation, 'UNITE_EN_TONNES', 'CORRIGE',
           'cout_total ' || f.cout_total || ' > 50 x quantite ' || f.quantite_kg || ' x prix ' || f.prix_unitaire || ' : quantite x 1000',
           to_jsonb(f) - 'batch_id' - 'charge_le'
    FROM staging.stg_alimentation f
    WHERE audit.to_num_safe(f.quantite_kg) <> 0
      AND audit.to_num_safe(f.prix_unitaire) > 0
      AND audit.to_num_safe(f.cout_total) > 50 * abs(audit.to_num_safe(f.quantite_kg)) * audit.to_num_safe(f.prix_unitaire);

    -- Repli : quantite en tonnes ET prix absent sur la meme ligne -> comparaison au prix median du meme aliment et de la meme devise
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'alimentation', f.id_alimentation, 'UNITE_EN_TONNES', 'CORRIGE',
           'prix absent : cout_total ' || f.cout_total || ' > 50 x quantite ' || f.quantite_kg || ' x prix median ' || round(r.prix::numeric, 2) || ' : quantite x 1000',
           to_jsonb(f) - 'batch_id' - 'charge_le'
    FROM staging.stg_alimentation f
    JOIN (SELECT g.type_aliment, upper(btrim(g.devise)) AS devise,
                 percentile_cont(0.5) WITHIN GROUP (ORDER BY audit.to_num_safe(g.prix_unitaire)) AS prix
          FROM staging.stg_alimentation g
          WHERE audit.to_num_safe(g.prix_unitaire) > 0
          GROUP BY g.type_aliment, upper(btrim(g.devise))) r
      ON r.type_aliment = f.type_aliment AND r.devise = upper(btrim(f.devise))
    WHERE audit.to_num_safe(f.quantite_kg) <> 0
      AND NULLIF(btrim(f.prix_unitaire), '') IS NULL
      AND audit.to_num_safe(f.cout_total) > 50 * abs(audit.to_num_safe(f.quantite_kg)) * r.prix;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'alimentation', f.id_alimentation, 'PRIX_MANQUANT', 'CORRIGE', 'prix := mediane de l''aliment et de la devise',
           to_jsonb(f) - 'batch_id' - 'charge_le'
    FROM staging.stg_alimentation f
    WHERE NULLIF(btrim(f.prix_unitaire), '') IS NULL;

    -- ------------------------------------------------------------------ production (Excel)
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'production', to_char(audit.to_date_flex(p.date), 'YYYY-MM-DD') || '|' || p.id_exploitation,
           'DATE_EN_TEXTE', 'CORRIGE', 'date « ' || p.date || ' » convertie', to_jsonb(p) - 'batch_id' - 'charge_le'
    FROM staging.stg_production p
    WHERE p.date !~ '^\d{4}-\d{2}-\d{2}' AND audit.to_date_flex(p.date) IS NOT NULL;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'production', to_char(audit.to_date_flex(p.date), 'YYYY-MM-DD') || '|' || p.id_exploitation,
           'DECIMALE_VIRGULE', 'CORRIGE', 'litres_lait « ' || p.litres_lait || ' » : virgule remplacee', to_jsonb(p) - 'batch_id' - 'charge_le'
    FROM staging.stg_production p
    WHERE p.litres_lait LIKE '%,%';

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'production', to_char(audit.to_date_flex(p.date), 'YYYY-MM-DD') || '|' || p.id_exploitation,
           'LITRES_NEGATIFS', 'REJET', 'litres_lait = ' || p.litres_lait, to_jsonb(p) - 'batch_id' - 'charge_le'
    FROM staging.stg_production p
    WHERE audit.to_num_safe(p.litres_lait) < 0;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'production', to_char(audit.to_date_flex(p.date), 'YYYY-MM-DD') || '|' || p.id_exploitation,
           'VALEUR_ABERRANTE', 'REJET', 'litres_lait ' || p.litres_lait || ' > 4 x mediane ' || round(m.mediane::numeric, 1), to_jsonb(p) - 'batch_id' - 'charge_le'
    FROM staging.stg_production p
    JOIN (SELECT q.id_exploitation, percentile_cont(0.5) WITHIN GROUP (ORDER BY audit.to_num_safe(q.litres_lait)) AS mediane
          FROM staging.stg_production q
          WHERE audit.to_num_safe(q.litres_lait) > 0
          GROUP BY q.id_exploitation) m ON m.id_exploitation = p.id_exploitation
    WHERE audit.to_num_safe(p.litres_lait) > 4 * m.mediane;

    -- ------------------------------------------------------------------ mouvement
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'mouvement', m.id_mouvement, 'ARRIVEE_AVANT_DEPART', 'REJET',
           'date_arrivee ' || m.date_arrivee || ' < date_depart ' || m.date_depart, to_jsonb(m) - 'batch_id' - 'charge_le'
    FROM staging.stg_mouvement m
    WHERE audit.to_date_safe(m.date_arrivee) < audit.to_date_safe(m.date_depart);

    -- COORDONNEES_INVERSEES : l'origine est toujours au Cameroun ; la destination n'est controlee que si elle n'est pas
    -- un pays d'export (ces destinations etrangeres sont legitimement hors du Cameroun).
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'mouvement', m.id_mouvement, 'COORDONNEES_INVERSEES', 'CORRIGE',
           'coordonnees (' || m.origine_latitude || ', ' || m.origine_longitude || ') / (' || m.destination_latitude || ', ' || m.destination_longitude
           || ') hors du Cameroun : latitude et longitude echangees',
           to_jsonb(m) - 'batch_id' - 'charge_le'
    FROM staging.stg_mouvement m
    WHERE (audit.to_num_safe(m.origine_latitude) IS NOT NULL
           AND NOT (audit.to_num_safe(m.origine_latitude) BETWEEN 1.5 AND 13.5 AND audit.to_num_safe(m.origine_longitude) BETWEEN 8.0 AND 16.5))
       OR (audit.to_num_safe(m.destination_latitude) IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM staging.stg_ref_destinations d WHERE d.destination = m.destination_lieu AND d.categorie = 'export')
           AND NOT (audit.to_num_safe(m.destination_latitude) BETWEEN 1.5 AND 13.5 AND audit.to_num_safe(m.destination_longitude) BETWEEN 8.0 AND 16.5));

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'mouvement', m.id_mouvement, 'DISTANCE_NEGATIVE', 'CORRIGE', 'distance_km = ' || m.distance_km || ' : valeur absolue',
           to_jsonb(m) - 'batch_id' - 'charge_le'
    FROM staging.stg_mouvement m
    WHERE audit.to_num_safe(m.distance_km) < 0;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'mouvement', x.id_mouvement, 'DOUBLON', 'REJET', 'identique a une ligne d''identifiant plus petit',
           to_jsonb(x) - 'rn' - 'batch_id' - 'charge_le'
    FROM (SELECT m.*, row_number() OVER (
                PARTITION BY m.id_exploitation, m.espece, m.nb_tetes, m.type_mouvement, m.date_depart, m.date_arrivee,
                             m.origine_lieu, m.origine_latitude, m.origine_longitude,
                             m.destination_lieu, m.destination_latitude, m.destination_longitude, m.distance_km, m.id_transaction
                ORDER BY m.id_mouvement) AS rn
          FROM staging.stg_mouvement m) x
    WHERE x.rn > 1;

    -- ------------------------------------------------------------------ intervention veterinaire
    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'intervention', i.id_intervention, 'COMPTE_RENDU_VIDE', 'AVERT', 'compte rendu absent', to_jsonb(i) - 'batch_id' - 'charge_le'
    FROM staging.stg_intervention i
    WHERE NULLIF(btrim(i.compte_rendu), '') IS NULL;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'intervention', i.id_intervention, 'COUT_NEGATIF', 'REJET', 'cout_medicaments = ' || i.cout_medicaments, to_jsonb(i) - 'batch_id' - 'charge_le'
    FROM staging.stg_intervention i
    WHERE audit.to_num_safe(i.cout_medicaments) < 0;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'intervention', i.id_intervention, 'DATE_INTERVENTION_ABSENTE', 'AVERT', 'date_intervention absente', to_jsonb(i) - 'batch_id' - 'charge_le'
    FROM staging.stg_intervention i
    WHERE NULLIF(btrim(i.date_intervention), '') IS NULL;

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'intervention', i.id_intervention, 'INTERVENTION_AVANT_SIGNALEMENT', 'REJET',
           'intervention ' || i.date_intervention || ' < signalement ' || i.date_signalement, to_jsonb(i) - 'batch_id' - 'charge_le'
    FROM staging.stg_intervention i
    WHERE audit.to_ts_safe(i.date_intervention) < audit.to_ts_safe(i.date_signalement);

    INSERT INTO audit.etl_reject (batch_id, source, cle_naturelle, code_motif, action, detail_motif, ligne_brute)
    SELECT p_batch, 'intervention', x.id_intervention, 'DOUBLON', 'REJET', 'identique a une ligne d''identifiant plus petit',
           to_jsonb(x) - 'rn' - 'batch_id' - 'charge_le'
    FROM (SELECT i.*, row_number() OVER (
                PARTITION BY i.id_exploitation, i.id_veterinaire, i.espece, i.code_maladie, i.maladie, i.date_signalement,
                             i.date_intervention, i.nb_animaux_malades, i.nb_animaux_traites, i.nb_deces,
                             i.cout_medicaments, i.honoraires, i.devise, i.compte_rendu
                ORDER BY i.id_intervention) AS rn
          FROM staging.stg_intervention i) x
    WHERE x.rn > 1;

    RETURN QUERY
    SELECT r.source::text, r.code_motif::text, r.action::text, count(*)::int
    FROM audit.etl_reject r
    WHERE r.batch_id = p_batch
      AND r.source IN ('animal','vaccination','abattage','vente','alimentation','production','mouvement','intervention')
    GROUP BY r.source, r.code_motif, r.action
    ORDER BY r.source, r.code_motif;
END $$;

\echo === Fonctions et catalogue crees. Lancer :  SELECT * FROM audit.controler_qualite(<batch_id>);
SELECT count(*) AS regles_catalogue FROM audit.regle_qualite;
