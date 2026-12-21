# ============================================================================
# Surveillance du dossier de depot data\inbox : declencheur « arrivee de fichier »
# Lance par le Planificateur de taches Windows toutes les minutes (voir installer_declencheurs.ps1).
# Chaque fichier vente_*.csv present est charge par generators\18_charger_fichier.py, qui le valide, le charge
# (ou le met en quarantaine) et le journalise dans audit.etl_run_log avec le declencheur DEPOT_FICHIER.
# Usage manuel :  powershell -File scripts\surveiller_inbox.ps1 -UneFois
# ============================================================================
param(
    [string]$Racine = "C:\projet11",
    [switch]$UneFois,
    [int]$IntervalleSecondes = 15
)

$python  = Join-Path $Racine ".venv\Scripts\python.exe"
$chargeur = Join-Path $Racine "generators\18_charger_fichier.py"
$inbox   = Join-Path $Racine "data\inbox"
$verrou  = Join-Path $Racine "data\inbox_verrou.txt"

New-Item -ItemType Directory -Force $inbox | Out-Null

# Verrou : evite que deux executions du planificateur chargent le meme fichier en meme temps.
if (Test-Path $verrou) {
    $age = (Get-Date) - (Get-Item $verrou).LastWriteTime
    if ($age.TotalMinutes -lt 10) { exit 0 }          # une execution est deja en cours
}
Set-Content -Path $verrou -Value (Get-Date -Format "s")

try {
    do {
        $fichiers = Get-ChildItem $inbox -Filter "vente_*.csv" -File | Sort-Object Name
        foreach ($f in $fichiers) {
            # On attend que le fichier soit completement copie (taille stable) avant de le charger.
            $taille = $f.Length
            Start-Sleep -Seconds 2
            $f.Refresh()
            if ($f.Length -ne $taille) { continue }
            & $python $chargeur $f.FullName
        }
        if ($UneFois) { break }
        Start-Sleep -Seconds $IntervalleSecondes
    } while ($true)
}
finally {
    Remove-Item $verrou -ErrorAction SilentlyContinue
}
