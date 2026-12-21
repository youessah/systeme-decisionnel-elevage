-- ============================================================================
-- PHASE 5 - CHARGEMENT DES DIMENSIONS (a partir du staging)
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/10_charger_dimensions.sql
-- Idempotent : peut etre relance sans creer de doublon (INSERT ... ON CONFLICT).
-- Contenu :
--   A. dimensions de reference, alimentees par les tables stg_ref_* et stg_alimentation (executees ici)
--   B. taux de change (ref_taux_change) depuis stg_taux_change
--   C. dimensions a historique (SCD2) : dim_exploitation et dim_veterinaire, sous forme de FONCTIONS
--      appelees par l'ETL apres le chargement de stg_exploitation et de stg_veterinaire.
-- ============================================================================

\echo === A1. dim_lieu : regions puis departements
INSERT INTO dwh.dim_lieu (pcode, niveau, pcode_region, region, zone)
SELECT DISTINCT btrim(pcode_region), 'region', btrim(pcode_region), btrim(region), 'Toutes zones'
FROM staging.stg_ref_lieux
WHERE NULLIF(btrim(pcode_region), '') IS NOT NULL
ON CONFLICT (pcode) DO UPDATE SET region = EXCLUDED.region;

INSERT INTO dwh.dim_lieu (pcode, niveau, pcode_region, region, zone, chef_lieu, latitude, longitude)
SELECT btrim(pcode_departement), 'departement', btrim(pcode_region), btrim(region), btrim(departement), btrim(chef_lieu),
       NULLIF(btrim(latitude), '')::numeric, NULLIF(btrim(longitude), '')::numeric
FROM staging.stg_ref_lieux
WHERE NULLIF(btrim(pcode_departement), '') IS NOT NULL
ON CONFLICT (pcode) DO UPDATE
   SET pcode_region = EXCLUDED.pcode_region, region = EXCLUDED.region, zone = EXCLUDED.zone,
       chef_lieu = EXCLUDED.chef_lieu, latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude;

\echo === A2. dim_espece_race : une ligne « Indeterminee » par espece, puis une ligne par race
INSERT INTO dwh.dim_espece_race (code_espece, espece, code_race, race, groupe, production_principale)
SELECT btrim(code_espece), btrim(espece), NULL, 'Indéterminée', btrim(groupe), btrim(production_principale)
FROM staging.stg_ref_especes
WHERE NULLIF(btrim(espece), '') IS NOT NULL
ON CONFLICT (espece, race) DO UPDATE
   SET code_espece = EXCLUDED.code_espece, groupe = EXCLUDED.groupe, production_principale = EXCLUDED.production_principale;

INSERT INTO dwh.dim_espece_race (code_espece, espece, code_race, race, groupe, production_principale)
SELECT btrim(e.code_espece), btrim(r.espece), btrim(r.code_race), btrim(r.race), btrim(e.groupe), btrim(e.production_principale)
FROM staging.stg_ref_races r
JOIN staging.stg_ref_especes e ON btrim(e.espece) = btrim(r.espece)
WHERE NULLIF(btrim(r.race), '') IS NOT NULL
ON CONFLICT (espece, race) DO UPDATE
   SET code_espece = EXCLUDED.code_espece, code_race = EXCLUDED.code_race,
       groupe = EXCLUDED.groupe, production_principale = EXCLUDED.production_principale;

\echo === A3. dim_maladie
INSERT INTO dwh.dim_maladie (code_maladie, sigle, maladie, categorie, especes_concernees, mot_cle_wahis)
SELECT btrim(code_maladie), btrim(sigle), btrim(maladie), btrim(categorie), btrim(especes_concernees), btrim(mot_cle_wahis)
FROM staging.stg_ref_maladies
WHERE NULLIF(btrim(code_maladie), '') IS NOT NULL
ON CONFLICT (code_maladie) DO UPDATE
   SET sigle = EXCLUDED.sigle, maladie = EXCLUDED.maladie, categorie = EXCLUDED.categorie,
       especes_concernees = EXCLUDED.especes_concernees, mot_cle_wahis = EXCLUDED.mot_cle_wahis;

\echo === A4. dim_vaccin (intervalle de rappel converti via numeric)
INSERT INTO dwh.dim_vaccin (code_vaccin, libelle, maladie_sk, especes_cibles, rappel_jours)
SELECT btrim(v.code_vaccin), btrim(v.vaccin),
       COALESCE((SELECT m.maladie_sk FROM dwh.dim_maladie m WHERE m.code_maladie = btrim(v.code_maladie)), -1),
       btrim(v.especes_cibles),
       NULLIF(btrim(v.rappel_jours), '')::numeric::int
FROM staging.stg_ref_vaccins v
WHERE NULLIF(btrim(v.code_vaccin), '') IS NOT NULL
ON CONFLICT (code_vaccin) DO UPDATE
   SET libelle = EXCLUDED.libelle, maladie_sk = EXCLUDED.maladie_sk,
       especes_cibles = EXCLUDED.especes_cibles, rappel_jours = EXCLUDED.rappel_jours;

\echo === A5. dim_marche
INSERT INTO dwh.dim_marche (id_marche, nom_marche, ville, lieu_sk, latitude, longitude)
SELECT btrim(m.id_marche), btrim(m.nom_marche), btrim(m.ville),
       COALESCE((SELECT l.lieu_sk FROM dwh.dim_lieu l WHERE l.pcode = btrim(m.pcode_departement)), -1),
       NULLIF(btrim(m.latitude), '')::numeric, NULLIF(btrim(m.longitude), '')::numeric
FROM staging.stg_ref_marches m
WHERE NULLIF(btrim(m.id_marche), '') IS NOT NULL
ON CONFLICT (id_marche) DO UPDATE
   SET nom_marche = EXCLUDED.nom_marche, ville = EXCLUDED.ville, lieu_sk = EXCLUDED.lieu_sk,
       latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude;

\echo === A6. dim_aliment : valeurs distinctes de stg_alimentation (est_fourrage par regle de gestion)
INSERT INTO dwh.dim_aliment (code_aliment, libelle, type_aliment, est_fourrage)
SELECT DISTINCT btrim(type_aliment), btrim(type_aliment),
       CASE WHEN type_aliment ILIKE 'Fourrage%' THEN 'Fourrage'
            WHEN type_aliment ILIKE 'Concentr%' THEN 'Concentré'
            WHEN type_aliment ILIKE 'Sel%'      THEN 'Minéral'
            ELSE 'Volaille' END,
       type_aliment ILIKE 'Fourrage%'
FROM staging.stg_alimentation
WHERE NULLIF(btrim(type_aliment), '') IS NOT NULL
ON CONFLICT (code_aliment) DO UPDATE
   SET type_aliment = EXCLUDED.type_aliment, est_fourrage = EXCLUDED.est_fourrage;

\echo === B. ref_taux_change : dollar americain, un taux par mois (lignes mensuelles de FAOSTAT)
-- Lignes mensuelles : months <> 'Annual value' (et moins de 32 jours entre start_date et end_date) ; les lignes annuelles sont ignorees.
-- Le franc CFA vaut 1 : aucune ligne necessaire. Une seule ligne par mois (DISTINCT ON).
INSERT INTO dwh.ref_taux_change (date_sk, devise_sk, taux_vers_xaf, batch_id)
SELECT DISTINCT ON (d.date_sk) d.date_sk,
       (SELECT devise_sk FROM dwh.dim_devise WHERE code_iso = 'USD'),
       NULLIF(btrim(s.value), '')::numeric,
       s.batch_id
FROM staging.stg_taux_change s
JOIN dwh.dim_date d ON d.date_jour = NULLIF(btrim(s.start_date), '')::date
WHERE s.element = 'Local currency units per USD'      -- (et non « Standard ... » qui est annuel)
  AND s.months <> 'Annual value'
  AND NULLIF(btrim(s.value), '') IS NOT NULL
  AND NULLIF(btrim(s.end_date), '')::date - NULLIF(btrim(s.start_date), '')::date < 32
ORDER BY d.date_sk, s.element
ON CONFLICT (date_sk, devise_sk) DO UPDATE
   SET taux_vers_xaf = EXCLUDED.taux_vers_xaf, batch_id = EXCLUDED.batch_id;

-- ============================================================================
-- C. DIMENSIONS A HISTORIQUE (SCD2)
-- Regle : un changement d'un attribut SUIVI ferme la version courante (date_fin = veille de la date d'effet,
-- est_courant = faux) et en cree une nouvelle. Un changement d'un attribut NON SUIVI corrige la version courante
-- sur place (type 1). L'empreinte hash_diff (md5 des attributs suivis) detecte les changements.
-- ============================================================================

\echo === C1. fonction dwh.charger_dim_exploitation
-- Attributs suivis : proprietaire, pcode_departement, espece_principale, systeme_elevage, taille, statut.
CREATE OR REPLACE FUNCTION dwh.charger_dim_exploitation(p_batch BIGINT, p_date_effet DATE DEFAULT CURRENT_DATE)
RETURNS TABLE (nouvelles INT, versions_fermees INT, versions_creees INT, inchangees INT)
LANGUAGE plpgsql AS $$
DECLARE v_nouv INT := 0; v_ferm INT := 0; v_cree INT := 0; v_total INT := 0;
BEGIN
    DROP TABLE IF EXISTS _src_expl;
    CREATE TEMP TABLE _src_expl AS
    SELECT DISTINCT ON (btrim(id_exploitation))
           btrim(id_exploitation) AS id_exploitation,
           nom_exploitation, proprietaire,
           NULLIF(btrim(pcode_departement), '') AS pcode_departement,
           NULLIF(btrim(region), '') AS region,
           espece_principale, systeme_elevage, taille, statut,
           NULLIF(btrim(date_creation), '')::date AS date_creation,
           NULLIF(btrim(latitude), '')::numeric   AS latitude,
           NULLIF(btrim(longitude), '')::numeric  AS longitude,
           md5(concat_ws('|', proprietaire, pcode_departement, espece_principale, systeme_elevage, taille, statut)) AS hash_diff
    FROM staging.stg_exploitation
    WHERE NULLIF(btrim(id_exploitation), '') IS NOT NULL
    ORDER BY btrim(id_exploitation), updated_at DESC;
    SELECT count(*) INTO v_total FROM _src_expl;

    -- 1. exploitations jamais vues : premiere version, valable depuis la creation de l'exploitation
    INSERT INTO dwh.dim_exploitation (id_exploitation, nom_exploitation, espece_principale, date_creation, latitude, longitude,
                                      systeme_elevage, taille, proprietaire, region, pcode_departement, statut, date_debut, hash_diff, batch_id)
    SELECT s.id_exploitation, s.nom_exploitation, s.espece_principale, s.date_creation, s.latitude, s.longitude,
           s.systeme_elevage, s.taille, s.proprietaire, s.region, s.pcode_departement, s.statut,
           COALESCE(s.date_creation, DATE '2000-01-01'), s.hash_diff, p_batch
    FROM _src_expl s
    WHERE NOT EXISTS (SELECT 1 FROM dwh.dim_exploitation d WHERE d.id_exploitation = s.id_exploitation);
    GET DIAGNOSTICS v_nouv = ROW_COUNT;

    -- 2. attribut suivi modifie : fermer la version courante
    UPDATE dwh.dim_exploitation d
       SET est_courant = FALSE, date_fin = p_date_effet - 1
      FROM _src_expl s
     WHERE d.id_exploitation = s.id_exploitation AND d.est_courant AND d.hash_diff <> s.hash_diff;
    GET DIAGNOSTICS v_ferm = ROW_COUNT;

    -- 3. ouvrir la nouvelle version pour les exploitations restees sans version courante
    INSERT INTO dwh.dim_exploitation (id_exploitation, nom_exploitation, espece_principale, date_creation, latitude, longitude,
                                      systeme_elevage, taille, proprietaire, region, pcode_departement, statut, date_debut, hash_diff, batch_id)
    SELECT s.id_exploitation, s.nom_exploitation, s.espece_principale, s.date_creation, s.latitude, s.longitude,
           s.systeme_elevage, s.taille, s.proprietaire, s.region, s.pcode_departement, s.statut,
           p_date_effet, s.hash_diff, p_batch
    FROM _src_expl s
    WHERE NOT EXISTS (SELECT 1 FROM dwh.dim_exploitation d WHERE d.id_exploitation = s.id_exploitation AND d.est_courant);
    GET DIAGNOSTICS v_cree = ROW_COUNT;

    -- 4. attributs non suivis : correction sur place de la version courante
    UPDATE dwh.dim_exploitation d
       SET nom_exploitation = s.nom_exploitation, region = s.region, latitude = s.latitude,
           longitude = s.longitude, date_creation = s.date_creation
      FROM _src_expl s
     WHERE d.id_exploitation = s.id_exploitation AND d.est_courant
       AND (d.nom_exploitation, d.region, d.latitude, d.longitude, d.date_creation)
           IS DISTINCT FROM (s.nom_exploitation, s.region, s.latitude, s.longitude, s.date_creation);

    RETURN QUERY SELECT v_nouv, v_ferm, v_cree, v_total - v_nouv - v_ferm;
END $$;

\echo === C2. fonction dwh.charger_dim_veterinaire
-- Attributs suivis : statut (public ou prive), specialite, pcode_departement (zone d'exercice).
CREATE OR REPLACE FUNCTION dwh.charger_dim_veterinaire(p_batch BIGINT, p_date_effet DATE DEFAULT CURRENT_DATE)
RETURNS TABLE (nouveaux INT, versions_fermees INT, versions_creees INT, inchanges INT)
LANGUAGE plpgsql AS $$
DECLARE v_nouv INT := 0; v_ferm INT := 0; v_cree INT := 0; v_total INT := 0;
BEGIN
    DROP TABLE IF EXISTS _src_vet;
    CREATE TEMP TABLE _src_vet AS
    SELECT DISTINCT ON (btrim(id_veterinaire))
           btrim(id_veterinaire) AS id_veterinaire, nom, prenom, statut, specialite,
           NULLIF(btrim(pcode_departement), '') AS pcode_departement,
           NULLIF(btrim(date_prise_poste), '')::date AS date_prise_poste,
           md5(concat_ws('|', statut, specialite, pcode_departement)) AS hash_diff
    FROM staging.stg_veterinaire
    WHERE NULLIF(btrim(id_veterinaire), '') IS NOT NULL
    ORDER BY btrim(id_veterinaire);
    SELECT count(*) INTO v_total FROM _src_vet;

    INSERT INTO dwh.dim_veterinaire (id_veterinaire, nom, prenom, statut, specialite, pcode_departement, date_prise_poste, date_debut, hash_diff, batch_id)
    SELECT s.id_veterinaire, s.nom, s.prenom, s.statut, s.specialite, s.pcode_departement, s.date_prise_poste,
           COALESCE(s.date_prise_poste, DATE '2000-01-01'), s.hash_diff, p_batch
    FROM _src_vet s
    WHERE NOT EXISTS (SELECT 1 FROM dwh.dim_veterinaire d WHERE d.id_veterinaire = s.id_veterinaire);
    GET DIAGNOSTICS v_nouv = ROW_COUNT;

    UPDATE dwh.dim_veterinaire d
       SET est_courant = FALSE, date_fin = p_date_effet - 1
      FROM _src_vet s
     WHERE d.id_veterinaire = s.id_veterinaire AND d.est_courant AND d.hash_diff <> s.hash_diff;
    GET DIAGNOSTICS v_ferm = ROW_COUNT;

    INSERT INTO dwh.dim_veterinaire (id_veterinaire, nom, prenom, statut, specialite, pcode_departement, date_prise_poste, date_debut, hash_diff, batch_id)
    SELECT s.id_veterinaire, s.nom, s.prenom, s.statut, s.specialite, s.pcode_departement, s.date_prise_poste,
           p_date_effet, s.hash_diff, p_batch
    FROM _src_vet s
    WHERE NOT EXISTS (SELECT 1 FROM dwh.dim_veterinaire d WHERE d.id_veterinaire = s.id_veterinaire AND d.est_courant);
    GET DIAGNOSTICS v_cree = ROW_COUNT;

    UPDATE dwh.dim_veterinaire d
       SET nom = s.nom, prenom = s.prenom, date_prise_poste = s.date_prise_poste
      FROM _src_vet s
     WHERE d.id_veterinaire = s.id_veterinaire AND d.est_courant
       AND (d.nom, d.prenom, d.date_prise_poste) IS DISTINCT FROM (s.nom, s.prenom, s.date_prise_poste);

    RETURN QUERY SELECT v_nouv, v_ferm, v_cree, v_total - v_nouv - v_ferm;
END $$;

-- ============================================================================
-- VERIFICATION : nombre de lignes par dimension (membre « inconnu » compris)
-- Attendu apres ce script : lieu 10, espece_race 16, maladie 10, vaccin 8, marche 7, aliment 9, devise 3,
-- ref_taux_change : un taux par mois (de l'ordre de 60 a 72), exploitation 1 et veterinaire 1 (inconnus) tant que
-- stg_exploitation et stg_veterinaire ne sont pas chargees.
-- ============================================================================
\echo === VERIFICATION
SELECT 'dim_lieu' AS dimension, count(*) AS lignes FROM dwh.dim_lieu
UNION ALL SELECT 'dim_espece_race', count(*) FROM dwh.dim_espece_race
UNION ALL SELECT 'dim_maladie',     count(*) FROM dwh.dim_maladie
UNION ALL SELECT 'dim_vaccin',      count(*) FROM dwh.dim_vaccin
UNION ALL SELECT 'dim_marche',      count(*) FROM dwh.dim_marche
UNION ALL SELECT 'dim_aliment',     count(*) FROM dwh.dim_aliment
UNION ALL SELECT 'dim_devise',      count(*) FROM dwh.dim_devise
UNION ALL SELECT 'dim_produit',     count(*) FROM dwh.dim_produit
UNION ALL SELECT 'ref_taux_change', count(*) FROM dwh.ref_taux_change
UNION ALL SELECT 'dim_exploitation', count(*) FROM dwh.dim_exploitation
UNION ALL SELECT 'dim_veterinaire',  count(*) FROM dwh.dim_veterinaire
ORDER BY 1;

\echo --- echantillon de taux de change (dollar, XAF pour 1 USD)
SELECT d.date_jour, t.taux_vers_xaf FROM dwh.ref_taux_change t JOIN dwh.dim_date d USING (date_sk) ORDER BY d.date_jour DESC LIMIT 3;
\echo --- marches et leur departement
SELECT m.id_marche, m.nom_marche, l.zone AS departement, l.region FROM dwh.dim_marche m JOIN dwh.dim_lieu l USING (lieu_sk) ORDER BY 1;
\echo --- types aliment
SELECT code_aliment, type_aliment, est_fourrage FROM dwh.dim_aliment ORDER BY 1;
