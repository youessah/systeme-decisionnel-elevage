-- ============================================================================
-- CHARGEMENT PLANIFIE : fonction appelee par le Planificateur de taches Windows (declencheur « horaire »)
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/41_planification.sql
-- Appel     :  psql -U postgres -h localhost -d dwh_elevage -c "SELECT dwh.chargement_planifie();"
-- La fonction ouvre un lot, journalise « EN_COURS », execute controle qualite + dimensions + 13 faits
-- (dwh.charger_tous_les_faits) a partir du staging courant, puis journalise « SUCCES » ou « ECHEC » (avec le message).
-- En cas d'echec, le travail du lot est annule mais le journal est conserve.
-- ============================================================================
\encoding UTF8

CREATE OR REPLACE FUNCTION dwh.chargement_planifie() RETURNS TEXT LANGUAGE plpgsql AS $$
DECLARE
    v_batch BIGINT;
    v_total BIGINT;
BEGIN
    v_batch := nextval('audit.seq_batch_id');
    INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut)
    VALUES (v_batch, 'chargement_planifie', 'entrepot', 'PLANIFICATION', 'COMPLET', 'EN_COURS');
    BEGIN
        SELECT sum(t.lignes) INTO v_total FROM dwh.charger_tous_les_faits(v_batch) t;
        UPDATE audit.etl_run_log
           SET fin = now(), statut = 'SUCCES', lignes_lues = v_total, lignes_chargees = v_total
         WHERE batch_id = v_batch AND nom_job = 'chargement_planifie';
        RETURN 'lot ' || v_batch || ' : SUCCES, ' || v_total || ' lignes ecrites dans les faits';
    EXCEPTION WHEN OTHERS THEN
        UPDATE audit.etl_run_log
           SET fin = now(), statut = 'ECHEC', message_erreur = left(SQLERRM, 900)
         WHERE batch_id = v_batch AND nom_job = 'chargement_planifie';
        RETURN 'lot ' || v_batch || ' : ECHEC, ' || left(SQLERRM, 200);
    END;
END $$;

\echo === fonction dwh.chargement_planifie creee
