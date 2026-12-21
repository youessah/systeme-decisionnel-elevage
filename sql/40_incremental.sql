-- ============================================================================
-- PHASE 5B - CHARGEMENT INCREMENTAL : objets de l'entrepot
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/40_incremental.sql
-- Contenu :
--   1. staging.stg_vente_annulation : annulations de transactions (suppressions logiques)
--   2. dwh.appliquer_annulations_vente : marque les ventes annulees (est_supprime = vrai), sans jamais effacer de ligne
--   3. audit.lire_filigrane / audit.ecrire_filigrane : filigrane (derniere valeur traitee) par source
--   4. dwh.reinitialiser_demo_increments : remet l'entrepot dans l'etat « avant J0 » pour rejouer la demonstration
--   5. bi.v_dernier_chargement et bi.v_historique_chargements : suivi des chargements pour Power BI
-- ============================================================================
\encoding UTF8

-- ---------------------------------------------------------------------------
-- 1. Annulations de ventes (suppressions logiques) : table de staging
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS staging.stg_vente_annulation (
    id_transaction  TEXT,
    date_annulation TEXT,
    motif           TEXT,
    batch_id        BIGINT NOT NULL,
    charge_le       TIMESTAMP NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 2. Suppression logique : une vente annulee reste dans le fait mais n'est plus comptee (les vues et mesures filtrent
--    est_supprime = faux). Idempotent : une annulation deja appliquee n'est pas comptee de nouveau.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.appliquer_annulations_vente(p_batch BIGINT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n INT;
BEGIN
    UPDATE dwh.fact_vente_prix f
       SET est_supprime = TRUE, batch_id = p_batch
      FROM staging.stg_vente_annulation a
     WHERE f.id_transaction = btrim(a.id_transaction) AND NOT f.est_supprime;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- ---------------------------------------------------------------------------
-- 3. Filigrane : derniere valeur traitee pour une source (par defaut : debut des temps)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION audit.lire_filigrane(p_source TEXT) RETURNS TEXT LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT w.valeur FROM audit.etl_watermark w WHERE w.source = p_source), '1900-01-01 00:00:00')
$$;

CREATE OR REPLACE FUNCTION audit.ecrire_filigrane(p_source TEXT, p_valeur TEXT, p_batch BIGINT) RETURNS VOID LANGUAGE sql AS $$
    INSERT INTO audit.etl_watermark (source, type_filigrane, valeur, batch_id, maj_le)
    VALUES (p_source, 'updated_at', p_valeur, p_batch, now())
    ON CONFLICT (source) DO UPDATE SET valeur = EXCLUDED.valeur, batch_id = EXCLUDED.batch_id, maj_le = now()
$$;

-- ---------------------------------------------------------------------------
-- 4. Remise a zero pour rejouer la demonstration : vide les faits de ventes et de vaccinations, les filigranes, le staging
--    de ventes et d'annulations. Les dimensions et les autres faits ne sont pas touches.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION dwh.reinitialiser_demo_increments() RETURNS TEXT LANGUAGE plpgsql AS $$
DECLARE a INT; b INT;
BEGIN
    DELETE FROM dwh.fact_vente_prix;
    GET DIAGNOSTICS a = ROW_COUNT;
    DELETE FROM dwh.fact_vaccination;
    GET DIAGNOSTICS b = ROW_COUNT;
    DELETE FROM audit.etl_watermark WHERE source IN ('vente', 'vaccination');
    TRUNCATE staging.stg_vente;
    TRUNCATE staging.stg_vente_annulation;
    RETURN a || ' ventes et ' || b || ' vaccinations supprimees ; filigranes et staging de ventes remis a zero';
END $$;

-- ---------------------------------------------------------------------------
-- 5. Suivi des chargements (Power BI : indicateur « dernier chargement » et page de pilotage de l'ETL)
-- ---------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS bi;

CREATE OR REPLACE VIEW bi.v_dernier_chargement AS
SELECT max(fin) FILTER (WHERE statut IN ('SUCCES', 'PARTIEL'))                              AS dernier_chargement,
       (SELECT r.nom_job FROM audit.etl_run_log r WHERE r.statut IN ('SUCCES', 'PARTIEL')
         ORDER BY r.fin DESC NULLS LAST LIMIT 1)                                             AS dernier_job,
       count(*) FILTER (WHERE statut = 'ECHEC' AND debut > now() - INTERVAL '7 days')        AS echecs_7_jours
FROM audit.etl_run_log;

CREATE OR REPLACE VIEW bi.v_historique_chargements AS
SELECT r.run_id, r.batch_id, r.nom_job, r.source, r.declencheur, r.mode_chargement, r.debut, r.fin,
       round(extract(epoch FROM (r.fin - r.debut))::numeric, 1) AS duree_s,
       r.statut, r.lignes_lues, r.lignes_chargees, r.lignes_rejetees, r.message_erreur
FROM audit.etl_run_log r;

\echo === objets de lincremental crees
SELECT * FROM bi.v_dernier_chargement;
