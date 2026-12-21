"""Génère le fichier WAHIS « simulé » de 2024-2025, au format exact de l'export WAHIS (Données quantitatives).

Pourquoi : WAHIS ne publie rien après 2023. Les foyers de 2024-2025 sont donc simulés, mais ils doivent entrer
dans l'ETL comme n'importe quelle source : un fichier au même format que l'export réel, chargé par le même job.
La colonne « origine » de l'entrepôt se déduit du nom du fichier (contient « simule » -> SIMULE, sinon WAHIS).

Principe (calé sur les exports WAHIS réels, régions du périmètre, années >= 2018) :
  - le nombre total de nouveaux foyers de chaque région et de chaque semestre vient du facteur caché de pression
    sanitaire (pilotes/pression_foyers_semestre.csv) : c'est la CAUSE de la simulation, pas une source de l'entrepôt ;
  - la répartition entre maladies reprend celle observée dans la région ;
  - pour chaque maladie : une ligne sans espèce porte les nouveaux foyers ; une ligne par espèce porte les animaux
    sensibles, les cas et les morts, selon les rapports médians observés (sensibles par foyer, cas par sensible,
    morts par cas) et la répartition réelle entre espèces.

Entrées  : data/raw/wahis_quantitatif*.csv (exports réels), data/generated/pilotes/pression_foyers_semestre.csv
Sortie   : data/generated/wahis/wahis_quantitatif_simule_2024_2025.csv

Lancer depuis la racine du dépôt :  python generators/15_wahis_simule.py
"""
import numpy as np
import pandas as pd

from common import RACINE, charger_cfg, dossier_ref, dossier_verite

COLONNES = ["Année", "Semestre", "Région mondiale", "Pays", "Division administrative", "Maladie",
            "Génotype/sérotype/sous-type", "Catégorie animale", "Event_id", "Espèce", "Outbreak_id", "Nouveaux foyers",
            "Sensibles", "Unités de mesure", "Cas", "Mis à mort et éliminés",
            "Abattus/mis a mort à des fins commerciales", "Morts", "Vaccinés"]
ANNEE_MIN_CALAGE = 2018


def main():
    cfg = charger_cfg()
    rng = np.random.default_rng(cfg["projet"]["graine"] + 11)
    regions = list(cfg["exploitations"]["repartition_regions"])
    maladies = pd.read_csv(dossier_ref(cfg) / "ref_maladies.csv")
    fichiers = sorted((RACINE / "data" / "raw").glob("wahis_quantitatif*.csv"))
    if not fichiers:
        raise SystemExit("Aucun export WAHIS dans data/raw.")
    w = pd.concat([pd.read_csv(f, encoding="utf-8-sig", dtype=str) for f in fichiers]).drop_duplicates()
    w = w[w["Division administrative"].isin(regions)].copy()
    w["an"] = pd.to_numeric(w["Année"])
    w = w[w["an"] >= ANNEE_MIN_CALAGE].copy()
    for c_src, c_num in (("Nouveaux foyers", "foyers"), ("Sensibles", "sens"), ("Cas", "cas"), ("Morts", "morts")):
        w[c_num] = pd.to_numeric(w[c_src], errors="coerce")

    def code(nom):
        for r in maladies.itertuples():
            if str(r.mot_cle_wahis).lower() in str(nom).lower():
                return r.code_maladie
        return None

    w["code"] = w["Maladie"].map(code)
    w = w[w["code"].notna()].copy()
    w["moitie"] = np.where(w["Semestre"].str.startswith("Jan"), 1, 2)
    lignes_foyers = w[w["Espèce"].isna()]
    lignes_esp = w[w["Espèce"].notna()]

    # répartition des maladies par région (sinon : répartition de l'ensemble du périmètre)
    glob = lignes_foyers.groupby("code")["foyers"].sum()
    mix = {}
    for r in regions:
        s = lignes_foyers[lignes_foyers["Division administrative"] == r].groupby("code")["foyers"].sum()
        s = s if s.sum() > 0 else glob
        mix[r] = (s / s.sum()).sort_values(ascending=False)

    # rapports médians par maladie
    cles = ["Division administrative", "an", "moitie", "code"]
    f = lignes_foyers.groupby(cles)["foyers"].sum().rename("foy")
    e = lignes_esp.groupby(cles)[["sens", "cas", "morts"]].sum()
    j = e.join(f, how="inner")
    j = j[(j["foy"] > 0) & (j["sens"] > 0)]
    spf = (j["sens"] / j["foy"]).groupby("code").median()
    cas_r = (j["cas"] / j["sens"]).clip(upper=1).groupby("code").median()
    mor_r = (j["morts"] / j["cas"].where(j["cas"] > 0)).clip(upper=1).groupby("code").median().fillna(0.05)
    esp_part = lignes_esp[lignes_esp["Espèce"] != "Buffles"].groupby(["code", "Espèce"])["sens"].sum()
    variantes = {c: g["Maladie"].value_counts(normalize=True) for c, g in w.groupby("code")}      # graphies réelles des noms
    col_g = "Génotype/sérotype/sous-type"
    geno = {c: (g[col_g].dropna().value_counts().index[0] if g[col_g].notna().any() else "") for c, g in w.groupby("code")}

    # totaux de nouveaux foyers à simuler : facteur caché de pression sanitaire (années simulées)
    pression = pd.read_csv(dossier_verite(cfg) / "pression_foyers_semestre.csv")
    pression = pression[pression["origine"] == "SIMULE"]

    sortie = []
    for r in pression.itertuples():
        total = int(round(r.foyers_semestre))
        if total <= 0 or r.region not in mix:
            continue
        codes = mix[r.region]
        n_par = rng.multinomial(total, (codes / codes.sum()).to_numpy())
        sem = f"{'Jan-Jui' if r.moitie == 1 else 'Juil-Déc'} {int(r.annee)}"
        for cd, n in zip(codes.index, n_par):
            if n <= 0:
                continue
            noms = variantes[cd]
            nom_brut = str(rng.choice(noms.index.to_numpy(), p=(noms / noms.sum()).to_numpy()))
            base = [int(r.annee), sem, "Afrique", "Cameroun", r.region, nom_brut, geno.get(cd, ""), "Domestique", "-"]
            sortie.append(base[:9] + [None, "-", int(n)] + ["-"] * 7)       # ligne des nouveaux foyers (espèce vide)
            sens_tot = max(1, n * float(spf.get(cd, 100.0))) * rng.lognormal(0, 0.4)
            parts = esp_part.loc[cd] if cd in esp_part.index.get_level_values(0) else None
            if parts is None or parts.sum() == 0:
                continue
            for esp, p in (parts / parts.sum()).items():
                sens = int(round(sens_tot * p))
                if sens <= 0:
                    continue
                cas = min(sens, int(round(sens * float(cas_r.get(cd, 0.15)) * rng.lognormal(0, 0.3))))
                morts = min(cas, int(round(cas * float(mor_r.get(cd, 0.05)) * rng.lognormal(0, 0.3))))
                sortie.append(base[:9] + [esp, "-", "-", sens, "Animal", cas, "-", "-", morts, "-"])

    df = pd.DataFrame(sortie, columns=COLONNES)
    dossier = RACINE / "data" / "generated" / "wahis"
    dossier.mkdir(parents=True, exist_ok=True)
    chemin = dossier / "wahis_quantitatif_simule_2024_2025.csv"
    df.to_csv(chemin, index=False, encoding="utf-8-sig")

    # ------------------------------------------------------------------ contrôles
    print(f"=== {len(df)} lignes WAHIS simulées (régions : {', '.join(regions)}) ===")
    foyers = df[df["Espèce"].isna()].copy()
    foyers["n"] = pd.to_numeric(foyers["Nouveaux foyers"])
    print("\nNouveaux foyers simulés par région et semestre (doit égaler la pression sanitaire arrondie) :")
    tab = foyers.pivot_table(index=["Année", "Semestre"], columns="Division administrative", values="n", aggfunc="sum").fillna(0).astype(int)
    cible = pression.assign(cible=pression["foyers_semestre"].round().astype(int)).pivot_table(
        index=["annee", "moitie"], columns="region", values="cible", aggfunc="sum").fillna(0).astype(int)
    print(tab.to_string())
    print("Écart avec la cible :", int((tab.to_numpy() - cible.to_numpy()).sum()), "(doit valoir 0)")
    print(f"\nMaladies simulées : {foyers['Maladie'].map(code).nunique()} (graphies de noms : {foyers['Maladie'].nunique()})")
    print("Répartition des nouveaux foyers par maladie :", foyers.groupby(foyers["Maladie"].map(code))["n"].sum().sort_values(ascending=False).to_dict())
    print("Régions présentes :", sorted(df["Division administrative"].unique()))
    print("Écrit :", chemin.relative_to(RACINE))


if __name__ == "__main__":
    main()
