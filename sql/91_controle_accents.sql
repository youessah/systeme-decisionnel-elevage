-- ============================================================================
-- CONTROLE DES ACCENTS : cherche, dans TOUTES les colonnes de texte du staging, les signes d'un double encodage
-- (un « é » relu a tort en Latin-1 devient « Ã© » : la lettre Ã ou Â apparait). Un texte francais correct ne contient pas Ã ni Â.
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/91_controle_accents.sql
-- Resultat attendu : « OK : aucun accent corrompu dans le staging ».
-- ============================================================================
\encoding UTF8

DO $$
DECLARE
    r     RECORD;
    n     BIGINT;
    total INT := 0;
BEGIN
    FOR r IN SELECT table_name, column_name
             FROM information_schema.columns
             WHERE table_schema = 'staging' AND data_type = 'text' AND table_name LIKE 'stg\_%'
             ORDER BY table_name, ordinal_position
    LOOP
        EXECUTE format('SELECT count(*) FROM staging.%I WHERE %I ~ %L', r.table_name, r.column_name, '[ÃÂ]') INTO n;
        IF n > 0 THEN
            total := total + 1;
            RAISE NOTICE '% . % : % ligne(s) avec accents corrompus', r.table_name, r.column_name, n;
        END IF;
    END LOOP;
    IF total = 0 THEN
        RAISE NOTICE 'OK : aucun accent corrompu dans le staging';
    ELSE
        RAISE NOTICE 'ATTENTION : % colonne(s) concernee(s)', total;
    END IF;
END $$;
