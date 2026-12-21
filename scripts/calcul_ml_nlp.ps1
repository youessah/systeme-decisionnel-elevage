# ============================================================================
# Calcul par lot des modeles de ML et de NLP : tache ETL planifiee (exigence du cahier des charges)
# Ordre : ML 1 risque, ML 2 prix et volumes, ML 3 anomalies GPS, NLP 1 symptomes, NLP 2 resumes (le NLP 2 lit les resultats du NLP 1).
# Journalise le lot dans audit.etl_run_log (declencheur PLANIFICATION) : SUCCES, ou ECHEC avec le nom de l'etape fautive.
# Usage manuel :  powershell -File scripts\calcul_ml_nlp.ps1
# ============================================================================
param([string]$Racine = "C:\projet11")

$python = Join-Path $Racine ".venv\Scripts\python.exe"
$gen    = Join-Path $Racine "generators"
$psql   = "C:\Program Files\PostgreSQL\18\bin\psql.exe"
if (-not (Test-Path $psql)) { $psql = "psql" }

function Sql([string]$requete) { & $psql -U postgres -h localhost -d dwh_elevage -t -A -c $requete }

$batch = [int64]((Sql "SELECT nextval('audit.seq_batch_id');") | Select-Object -First 1).Trim()
Sql "INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES ($batch, 'calcul_ml_nlp', 'ml', 'PLANIFICATION', 'COMPLET', 'EN_COURS');" | Out-Null

$etapes = @("20_ml_risque.py", "21_ml_prix.py", "22_ml_anomalies_gps.py", "23_nlp_comptes_rendus.py", "24_nlp_resume_foyers.py")
$echec = $null
foreach ($e in $etapes) {
    Write-Output "=== $e (lot $batch)"
    & $python (Join-Path $gen $e) --batch $batch
    if ($LASTEXITCODE -ne 0) { $echec = $e; break }
}

if ($echec) {
    Sql "UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = 'echec de l etape $echec' WHERE batch_id = $batch AND nom_job = 'calcul_ml_nlp';" | Out-Null
    exit 1
}
Sql "UPDATE audit.etl_run_log SET fin = now(), statut = 'SUCCES', lignes_chargees = (SELECT count(*) FROM ml.ml_risque_sanitaire) + (SELECT count(*) FROM ml.ml_prevision_prix) + (SELECT count(*) FROM ml.ml_anomalies_gps) + (SELECT count(*) FROM ml.nlp_extractions_veto) + (SELECT count(*) FROM ml.nlp_resume_foyers) WHERE batch_id = $batch AND nom_job = 'calcul_ml_nlp';" | Out-Null
Write-Output "calcul par lot termine (lot $batch)"
