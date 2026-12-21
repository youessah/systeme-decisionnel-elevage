-- ============================================================================
-- PHASE 5 - CHARGEMENT DES FAITS, BLOC 2 : CHEPTEL (instantane mensuel par exploitation et espece)
-- Prerequis : 22_couche_propre.sql, controler_qualite() execute, dwh.charger_dim_exploitation() execute.
-- Execution :  psql -U postgres -h localhost -d dwh_elevage -v ON_ERROR_STOP=1 -f sql/32_faits_cheptel.sql
-- Une ligne par (mois, exploitation, espece-race). Periode par defaut : janvier 2023 a decembre 2025.
--
-- RUMINANTS (bovins, ovins, caprins), a partir des animaux de la couche propre. Un animal est present le jour D si
-- date_entree <= D et (date_sortie est vide ou date_sortie > D).
--   effectif_debut = presents la veille du 1er du mois (entres avant le 1er, non sortis avant le 1er)
--   effectif_fin   = presents le dernier jour du mois
--   nb_naissances  = animaux nes dans le mois ; nb_entrees = animaux entres dans le mois autrement que par naissance
--   nb_sorties     = animaux sortis dans le mois ; nb_deces = sorties pour cause de deces
--   nb_femelles_reproductrices = femelles reproductrices presentes en fin de mois
--   Identite verifiable : effectif_fin = effectif_debut + nb_naissances + nb_entrees - nb_sorties
--
-- VOLAILLES, a partir des lots et de leur suivi hebdomadaire :
--   effectif_fin   = effectif de fin de la derniere semaine suivie au plus tard a la fin du mois (lots en cours)
--   nb_naissances  = effectif initial des lots mis en place dans le mois (eclosions / mise en place)
--   nb_deces       = somme des morts des semaines suivies dans le mois
--   nb_sorties     = survivants des lots sortis dans le mois (effectif initial - morts totales)
-- ============================================================================
\encoding UTF8

CREATE OR REPLACE FUNCTION dwh.charger_fait_cheptel(
        p_batch BIGINT,
        p_debut DATE DEFAULT DATE '2023-01-01',
        p_fin   DATE DEFAULT DATE '2025-12-31')
RETURNS INT LANGUAGE plpgsql AS $$
DECLARE n1 INT := 0; n2 INT := 0;
BEGIN
    -- Le fait est un instantane DERIVE de la source : il est recalcule en entier pour la periode. Sa cle contient
    -- exploitation_sk, qui change quand une exploitation change de version (SCD2) : sans cette purge, l'ancienne ligne
    -- resterait en doublon de la nouvelle.
    DELETE FROM dwh.fact_cheptel WHERE date_sk BETWEEN dwh.sk_date(p_debut) AND dwh.sk_date(p_fin);

    -- ------------------------------------------------------------------ ruminants
    INSERT INTO dwh.fact_cheptel (
        date_sk, exploitation_sk, espece_race_sk, lieu_sk, effectif_debut, effectif_fin, nb_naissances, nb_deces,
        nb_entrees, nb_sorties, nb_femelles_reproductrices, batch_id)
    WITH mois AS (
        SELECT gs::date AS debut, (gs + INTERVAL '1 month')::date - 1 AS fin
        FROM generate_series(date_trunc('month', p_debut::timestamp), date_trunc('month', p_fin::timestamp), INTERVAL '1 month') gs
    )
    SELECT t.date_sk, t.exploitation_sk, t.espece_race_sk, dwh.sk_lieu_exploitation(t.exploitation_sk),
           sum(t.effectif_debut)::int, sum(t.effectif_fin)::int, sum(t.naissances)::int, sum(t.deces)::int,
           sum(t.entrees)::int, sum(t.sorties)::int, sum(t.femelles)::int, p_batch
    FROM (
        SELECT dwh.sk_date(m.debut) AS date_sk,
               dwh.sk_exploitation(a.id_exploitation, m.fin) AS exploitation_sk,
               dwh.sk_espece_race(a.espece, a.race) AS espece_race_sk,
               count(*) FILTER (WHERE a.date_entree < m.debut AND (a.date_sortie IS NULL OR a.date_sortie >= m.debut)) AS effectif_debut,
               count(*) FILTER (WHERE a.date_entree <= m.fin  AND (a.date_sortie IS NULL OR a.date_sortie >  m.fin))  AS effectif_fin,
               count(*) FILTER (WHERE a.type_entree = 'naissance' AND a.date_naissance BETWEEN m.debut AND m.fin)     AS naissances,
               count(*) FILTER (WHERE a.type_entree IS DISTINCT FROM 'naissance' AND a.date_entree BETWEEN m.debut AND m.fin) AS entrees,
               count(*) FILTER (WHERE a.date_sortie BETWEEN m.debut AND m.fin)                                       AS sorties,
               count(*) FILTER (WHERE a.date_sortie BETWEEN m.debut AND m.fin AND a.motif_sortie = 'deces')          AS deces,
               count(*) FILTER (WHERE a.sexe = 'F' AND a.statut_reproducteur = 'Oui'
                                  AND a.date_entree <= m.fin AND (a.date_sortie IS NULL OR a.date_sortie > m.fin))   AS femelles
        FROM mois m
        JOIN staging.v_animal_propre a
          ON a.date_entree <= m.fin AND (a.date_sortie IS NULL OR a.date_sortie >= m.debut)
        WHERE a.date_entree IS NOT NULL AND a.id_exploitation IS NOT NULL
        GROUP BY m.debut, m.fin, a.id_exploitation, a.espece, a.race
    ) t
    WHERE t.date_sk > 0
    GROUP BY t.date_sk, t.exploitation_sk, t.espece_race_sk
    HAVING sum(t.effectif_debut) + sum(t.effectif_fin) + sum(t.naissances) + sum(t.entrees) + sum(t.sorties) > 0
    ON CONFLICT (date_sk, exploitation_sk, espece_race_sk) DO UPDATE SET
        lieu_sk = EXCLUDED.lieu_sk, effectif_debut = EXCLUDED.effectif_debut, effectif_fin = EXCLUDED.effectif_fin,
        nb_naissances = EXCLUDED.nb_naissances, nb_deces = EXCLUDED.nb_deces, nb_entrees = EXCLUDED.nb_entrees,
        nb_sorties = EXCLUDED.nb_sorties, nb_femelles_reproductrices = EXCLUDED.nb_femelles_reproductrices,
        batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n1 = ROW_COUNT;

    -- ------------------------------------------------------------------ volailles
    INSERT INTO dwh.fact_cheptel (
        date_sk, exploitation_sk, espece_race_sk, lieu_sk, effectif_debut, effectif_fin, nb_naissances, nb_deces,
        nb_entrees, nb_sorties, nb_femelles_reproductrices, batch_id)
    WITH mois AS (
        SELECT gs::date AS debut, (gs + INTERVAL '1 month')::date - 1 AS fin
        FROM generate_series(date_trunc('month', p_debut::timestamp), date_trunc('month', p_fin::timestamp), INTERVAL '1 month') gs
    ),
    lots AS (
        SELECT l.id_lot, l.id_exploitation, btrim(l.espece) AS espece, NULLIF(btrim(l.race), '') AS race,
               audit.to_date_safe(l.date_mise_en_place) AS mise,
               audit.to_num_safe(l.effectif_initial)::int AS eff0,
               audit.to_date_safe(l.date_sortie) AS sortie,
               audit.to_num_safe(l.nb_morts_total)::int AS morts_total
        FROM staging.stg_lot_volaille l
    )
    SELECT t.date_sk, t.exploitation_sk, t.espece_race_sk, dwh.sk_lieu_exploitation(t.exploitation_sk),
           sum(t.effectif_debut)::int, sum(t.effectif_fin)::int, sum(t.naissances)::int, sum(t.deces)::int,
           0, sum(t.sorties)::int, 0, p_batch
    FROM (
        SELECT dwh.sk_date(m.debut) AS date_sk,
               dwh.sk_exploitation(l.id_exploitation, m.fin) AS exploitation_sk,
               dwh.sk_espece_race(l.espece, l.race) AS espece_race_sk,
               CASE WHEN l.mise < m.debut AND (l.sortie IS NULL OR l.sortie >= m.debut)
                    THEN COALESCE(deb.e, l.eff0) ELSE 0 END AS effectif_debut,
               CASE WHEN l.mise <= m.fin AND (l.sortie IS NULL OR l.sortie > m.fin)
                    THEN COALESCE(fin.e, l.eff0) ELSE 0 END AS effectif_fin,
               CASE WHEN l.mise BETWEEN m.debut AND m.fin THEN l.eff0 ELSE 0 END AS naissances,
               COALESCE(d.morts, 0) AS deces,
               CASE WHEN l.sortie BETWEEN m.debut AND m.fin THEN l.eff0 - COALESCE(l.morts_total, 0) ELSE 0 END AS sorties
        FROM mois m
        JOIN lots l ON l.mise <= m.fin AND (l.sortie IS NULL OR l.sortie >= m.debut)
        LEFT JOIN LATERAL (
            SELECT audit.to_num_safe(s.effectif_fin_semaine)::int AS e
            FROM staging.stg_suivi_lot_semaine s
            WHERE s.id_lot = l.id_lot AND audit.to_date_safe(s.date_semaine) <= m.fin
            ORDER BY audit.to_date_safe(s.date_semaine) DESC LIMIT 1) fin ON TRUE
        LEFT JOIN LATERAL (
            SELECT audit.to_num_safe(s.effectif_fin_semaine)::int AS e
            FROM staging.stg_suivi_lot_semaine s
            WHERE s.id_lot = l.id_lot AND audit.to_date_safe(s.date_semaine) < m.debut
            ORDER BY audit.to_date_safe(s.date_semaine) DESC LIMIT 1) deb ON TRUE
        LEFT JOIN LATERAL (
            SELECT sum(audit.to_num_safe(s.nb_morts))::int AS morts
            FROM staging.stg_suivi_lot_semaine s
            WHERE s.id_lot = l.id_lot AND audit.to_date_safe(s.date_semaine) BETWEEN m.debut AND m.fin) d ON TRUE
        WHERE l.mise IS NOT NULL AND l.id_exploitation IS NOT NULL
    ) t
    WHERE t.date_sk > 0
    GROUP BY t.date_sk, t.exploitation_sk, t.espece_race_sk
    HAVING sum(t.effectif_debut) + sum(t.effectif_fin) + sum(t.naissances) + sum(t.sorties) > 0
    ON CONFLICT (date_sk, exploitation_sk, espece_race_sk) DO UPDATE SET
        lieu_sk = EXCLUDED.lieu_sk, effectif_debut = EXCLUDED.effectif_debut, effectif_fin = EXCLUDED.effectif_fin,
        nb_naissances = EXCLUDED.nb_naissances, nb_deces = EXCLUDED.nb_deces, nb_entrees = EXCLUDED.nb_entrees,
        nb_sorties = EXCLUDED.nb_sorties, nb_femelles_reproductrices = EXCLUDED.nb_femelles_reproductrices,
        batch_id = EXCLUDED.batch_id;
    GET DIAGNOSTICS n2 = ROW_COUNT;

    RETURN n1 + n2;
END $$;

\echo === fonction creee. Lancer :  SELECT dwh.charger_fait_cheptel(12);
