"""Decoupe les ventes (source 10, fichier vente.csv) en lots d'arrivee pour la demonstration du chargement incremental.

Principe : on SIMULE le passage du temps avec les vraies donnees. Chaque ligne est rattachee a un lot d'apres sa date de
mise a jour (updated_at) :
    J0 : tout ce qui date d'avant novembre 2025      -> chargement initial
    J1 : novembre 2025                                -> premier increment
    J2 : decembre 2025 + 5 CORRECTIONS de lignes de J1 (prix +10 %, version plus recente) -> increment avec mises a jour
         + un fichier d'ANNULATIONS (3 transactions de J1 annulees) -> suppressions
    J3 : un fichier CORROMPU (test de panne) et sa version CORRIGEE (10 nouvelles transactions) -> reprise apres incident
Verification finale : J0 + J1 + J2 (hors corrections) = le fichier d'origine, ligne pour ligne.

Les fichiers sont ecrits dans data/inbox_demo/ ; on les copie dans data/inbox/ au moment voulu pour declencher le chargement.
Usage :  python generators/17_decouper_increments.py
"""
import pandas as pd

from common import RACINE, charger_cfg, dossier_verite

COLONNES = ["id_transaction", "date_transaction", "id_marche", "marche", "region", "id_exploitation", "id_animal", "id_lot",
            "espece", "nb_tetes", "poids_total_kg", "prix_total", "devise", "destination_categorie", "destination", "updated_at"]


def ecrire(df, chemin):
    df.to_csv(chemin, index=False, encoding="utf-8", lineterminator="\n")


def main():
    cfg = charger_cfg()
    source = RACINE / cfg["marche"]["sortie"] / "vente.csv"
    sortie = RACINE / "data" / "inbox_demo"
    sortie.mkdir(parents=True, exist_ok=True)

    v = pd.read_csv(source, dtype=str, keep_default_na=False)             # texte brut, comme dans le staging
    assert list(v.columns) == COLONNES, "colonnes inattendues dans vente.csv : " + str(list(v.columns))

    # lignes saines : aucune etiquette de defaut (une ligne rejetee par la qualite fausserait les comptages)
    defauts = set(pd.read_csv(dossier_verite(cfg) / "defauts_marche.csv", dtype=str)["identifiant"])
    maj = v["updated_at"]
    j0 = v[maj < "2025-11-01"]
    j1 = v[(maj >= "2025-11-01") & (maj < "2025-12-01")]
    j2 = v[maj >= "2025-12-01"]
    saines_j1 = j1[~j1["id_transaction"].isin(defauts)].sort_values("id_transaction")
    saines_j2 = j2[~j2["id_transaction"].isin(defauts)].sort_values("id_transaction")
    assert len(saines_j1) >= 8 and len(saines_j2) >= 10, "pas assez de lignes saines dans les lots J1 et J2"

    # J2 : 5 corrections de lignes de J1 (meme identifiant, prix +10 %, version plus recente)
    corr = saines_j1.head(5).copy()
    corr["prix_total"] = (corr["prix_total"].astype(float) * 1.10).round(2).astype(str)
    corr["updated_at"] = "2025-12-31 23:00:00"
    # J2 : 3 annulations de transactions de J1 (autres lignes saines)
    annul = saines_j1.iloc[5:8][["id_transaction"]].copy()
    annul["date_annulation"] = "2025-12-31"
    annul["motif"] = "annulation client"
    # J3 : version corrigee = 10 nouvelles transactions (identifiants nouveaux, modeles pris dans J2)
    j3 = saines_j2.head(10).copy()
    j3["id_transaction"] = ["TRX-J3-%04d" % (i + 1) for i in range(len(j3))]
    j3["updated_at"] = "2025-12-31 23:30:00"
    # J3 : fichier corrompu = en-tete modifie et lignes tronquees
    corrompu = "id_transaction,date_transaction,id_marche,marche\nTRX-J3-X001,2025-12-31\nTRX-J3-X002,2025-12-31,MAR-01\n"

    ecrire(j0, sortie / "vente_J0.csv")
    ecrire(j1, sortie / "vente_J1.csv")
    ecrire(pd.concat([j2, corr]), sortie / "vente_J2.csv")
    ecrire(annul[["id_transaction", "date_annulation", "motif"]], sortie / "vente_annulations_J2.csv")
    ecrire(j3, sortie / "vente_J3_corrige.csv")
    (sortie / "vente_J3_corrompu.csv").write_text(corrompu, encoding="utf-8")

    assert len(j0) + len(j1) + len(j2) == len(v), "le decoupage perd ou duplique des lignes"
    print(f"Fichier d'origine : {len(v)} lignes (defauts volontaires inclus)")
    print(f"  vente_J0.csv              : {len(j0):>5} lignes  (avant novembre 2025)")
    print(f"  vente_J1.csv              : {len(j1):>5} lignes  (novembre 2025)")
    print(f"  vente_J2.csv              : {len(j2) + len(corr):>5} lignes  (decembre 2025 : {len(j2)} + {len(corr)} corrections)")
    print(f"  vente_annulations_J2.csv  : {len(annul):>5} annulations")
    print(f"  vente_J3_corrige.csv      : {len(j3):>5} lignes  (nouvelles transactions)")
    print("  vente_J3_corrompu.csv     : fichier volontairement invalide")
    print("Verification : J0 + J1 + J2 =", len(j0) + len(j1) + len(j2), "= fichier d'origine : OK")
    print("Lignes corrigees :", ", ".join(corr["id_transaction"]))
    print("Lignes annulees  :", ", ".join(annul["id_transaction"]))
    print("Ecrit dans", sortie.relative_to(RACINE))


if __name__ == "__main__":
    main()
