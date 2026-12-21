# ============================================================================
# Chargement quotidien de l'entrepot : declencheur « horaire » (Planificateur de taches Windows)
# Appelle dwh.chargement_planifie() : controle qualite, dimensions a historique et 13 faits, avec journalisation
# (declencheur PLANIFICATION) et gestion d'echec.
# Usage manuel :  powershell -File scripts\chargement_quotidien.ps1
# ============================================================================
$psql = "C:\Program Files\PostgreSQL\18\bin\psql.exe"
if (-not (Test-Path $psql)) { $psql = "psql" }              # a defaut, psql doit etre dans le PATH

& $psql -U postgres -h localhost -d dwh_elevage -c "SELECT dwh.chargement_planifie();"
exit $LASTEXITCODE
