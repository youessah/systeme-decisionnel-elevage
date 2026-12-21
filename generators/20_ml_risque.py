"""ML 1 : risque sanitaire par exploitation (probabilite d'une mortalite elevee le MOIS SUIVANT).

Cible   : y = 1 si le taux de deces des ruminants du mois t (deces / effectif de debut de mois) depasse le seuil S,
          S = 75e percentile des taux de la periode d'ENTRAINEMENT (calcule sur l'entrainement seul : aucune fuite).
Entrees : uniquement des informations connues AVANT le mois t (mois t-1 et avant) :
          mortalite des 3 mois precedents, stress thermique / THI / NDVI du mois precedent, couverture vaccinale du mois
          precedent, interventions veterinaires des 3 mois precedents (nombre, delai), foyers du semestre precedent,
          effectif de debut de mois, systeme d'elevage, taille, region.
Decoupage TEMPOREL (jamais aleatoire) : entrainement <= juin 2024 ; validation juillet-decembre 2024 ; test 2025 ;
          prevision du mois suivant (janvier 2026) = cas d'usage reel.
Modele  : regression logistique SANS ponderation des classes (probabilites calibrees ; interpretable : facteurs cles par exploitation) ; gradient boosting en repere de comparaison ;
          reference naive « meme taux que le mois precedent ».
Controles de fuite : (1) toutes les variables sont decalees d'au moins un mois ; (2) seuil calcule sur l'entrainement ;
          (3) test des etiquettes melangees (moyenne de 20 tirages) : l'AUC moyenne doit tomber autour de 0,5 ;
          (4) reference « statique » : mesure l'apport reel des variables dynamiques (meteo, vaccination, interventions).
Resultats ecrits dans ml.ml_risque_sanitaire et ml.ml_metrique.

Usage :  python generators/20_ml_risque.py --batch 40            (ecrit dans l'entrepot)
         python generators/20_ml_risque.py --batch 40 --sans-ecriture   (affiche seulement les metriques)
"""
import argparse
import os
import sys

import numpy as np
import pandas as pd
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.impute import SimpleImputer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score, brier_score_loss, f1_score, precision_score, recall_score, roc_auc_score
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

from common import RACINE

VERSION = "risque_v1"
# Le THI n'est pas retenu : le stress thermique en est la version seuillee (THI > 78). Garder les deux met deux variables
# colineaires dans le modele et donne des coefficients de signes opposes qui s'annulent (illisible pour l'interpretation).
NUM = ["effectif_debut", "taux_m1", "taux_m2", "taux_3m", "stress_m1", "ndvi_m1", "couverture_m1",
       "interv_3m", "delai_3m", "foyers_sem_prec", "stress_clim", "ndvi_clim"]
CAT = ["systeme_elevage", "taille", "region"]
LIBELLES = {
    "effectif_debut": "taille du troupeau", "taux_m1": "mortalite du mois precedent", "taux_m2": "mortalite d'il y a 2 mois",
    "taux_3m": "mortalite moyenne des 3 derniers mois", "stress_m1": "stress thermique du mois precedent",
    "thi_m1": "indice de chaleur (THI) du mois precedent", "ndvi_m1": "etat des paturages (NDVI) du mois precedent",
    "couverture_m1": "couverture vaccinale", "interv_3m": "interventions veterinaires recentes",
    "delai_3m": "delai d'intervention veterinaire", "foyers_sem_prec": "foyers de maladies de la region",
    "stress_clim": "stress thermique attendu a cette saison", "thi_clim": "chaleur attendue a cette saison",
    "ndvi_clim": "paturages attendus a cette saison",
}
SQL = {
    "exploitations": """SELECT id_exploitation, exploitation_sk, pcode_departement, systeme_elevage, taille, region
                        FROM dwh.dim_exploitation WHERE est_courant AND exploitation_sk > 0""",
    "cheptel": """SELECT x.id_exploitation, d.date_jour AS mois, sum(f.effectif_debut) AS effectif_debut, sum(f.nb_deces) AS deces
                  FROM dwh.fact_cheptel f JOIN dwh.dim_exploitation x USING (exploitation_sk)
                  JOIN dwh.dim_date d ON d.date_sk = f.date_sk JOIN dwh.dim_espece_race e USING (espece_race_sk)
                  WHERE e.espece IN ('Bovins', 'Ovins', 'Caprins') GROUP BY 1, 2""",
    "env": """SELECT l.pcode AS pcode_departement, date_trunc('month', d.date_jour)::date AS mois,
                     avg(f.stress_thermique::int) AS stress_m1, avg(f.indice_thi_max) AS thi_m1, avg(f.ndvi) AS ndvi_m1
              FROM dwh.fact_environnement f JOIN dwh.dim_date d ON d.date_sk = f.date_sk JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
              GROUP BY 1, 2""",
    "couverture": """SELECT id_exploitation, mois_debut AS mois, avg(couverture_pct) AS couverture_m1
                     FROM bi.v_couverture_vaccinale GROUP BY 1, 2""",
    "interventions": """SELECT x.id_exploitation, date_trunc('month', f.ts_signalement)::date AS mois, count(*) AS nb, avg(f.delai_h) AS delai
                        FROM dwh.fact_intervention_veto f JOIN dwh.dim_exploitation x USING (exploitation_sk) GROUP BY 1, 2""",
    "foyers": """SELECT l.region, f.annee, f.semestre, sum(f.nouveaux_foyers) AS foyers_sem_prec
                 FROM dwh.fact_foyer_maladie f JOIN dwh.dim_lieu l USING (lieu_sk) GROUP BY 1, 2, 3""",
}


def charger(conn):
    """Lit les tables d'analyse dans l'entrepot."""
    donnees = {}
    for nom, sql in SQL.items():
        cur = conn.cursor()
        cur.execute(sql)
        donnees[nom] = pd.DataFrame(cur.fetchall(), columns=[c[0] for c in cur.description])
        for c in donnees[nom].columns:
            if donnees[nom][c].dtype == object:
                try:
                    donnees[nom][c] = pd.to_numeric(donnees[nom][c])
                except (ValueError, TypeError):
                    pass
    return donnees


def construire_grille(d, debut="2023-01-01", fin="2026-01-01"):
    """Une ligne par exploitation et par mois ; chaque variable explicative est decalee d'au moins un mois."""
    mois = pd.date_range(debut, fin, freq="MS")
    expl = d["exploitations"]
    g = pd.MultiIndex.from_product([expl["id_exploitation"], mois], names=["id_exploitation", "mois"]).to_frame(index=False)
    g = g.merge(expl, on="id_exploitation", how="left")
    ch = d["cheptel"].copy()
    ch["mois"] = pd.to_datetime(ch["mois"])
    g = g.merge(ch, on=["id_exploitation", "mois"], how="left")
    g[["effectif_debut", "deces"]] = g[["effectif_debut", "deces"]].fillna(0).astype(float)
    g["taux_deces"] = np.where(g["effectif_debut"] > 0, g["deces"] / g["effectif_debut"].replace(0, np.nan), np.nan)
    g = g.sort_values(["id_exploitation", "mois"]).reset_index(drop=True)
    par = g.groupby("id_exploitation")["taux_deces"]
    g["taux_m1"] = par.shift(1)
    g["taux_m2"] = par.shift(2)
    g["taux_3m"] = par.transform(lambda s: s.shift(1).rolling(3, min_periods=1).mean())
    # environnement : le mois M n'est connu qu'a partir de M+1
    env = d["env"].copy()
    env["mois"] = pd.to_datetime(env["mois"]) + pd.offsets.MonthBegin(1)
    g = g.merge(env, on=["pcode_departement", "mois"], how="left")
    # climatologie : moyenne du MEME MOIS CALENDAIRE sur les annees STRICTEMENT anterieures (connue a l'avance, sans fuite)
    e0 = d["env"].copy()
    e0["mois"] = pd.to_datetime(e0["mois"])
    e0 = e0.rename(columns={"stress_m1": "s0", "thi_m1": "t0", "ndvi_m1": "n0"})
    e0["m"], e0["annee"] = e0["mois"].dt.month, e0["mois"].dt.year
    cles = g[["pcode_departement", "mois"]].drop_duplicates()
    cles = cles.assign(m=cles["mois"].dt.month, annee_g=cles["mois"].dt.year)
    tmp = cles.merge(e0[["pcode_departement", "m", "annee", "s0", "t0", "n0"]], on=["pcode_departement", "m"])
    tmp = tmp[tmp["annee"] < tmp["annee_g"]]
    clim = tmp.groupby(["pcode_departement", "mois"]).agg(stress_clim=("s0", "mean"), thi_clim=("t0", "mean"),
                                                         ndvi_clim=("n0", "mean")).reset_index()
    g = g.merge(clim, on=["pcode_departement", "mois"], how="left")
    cov = d["couverture"].copy()
    cov["mois"] = pd.to_datetime(cov["mois"]) + pd.offsets.MonthBegin(1)
    g = g.merge(cov, on=["id_exploitation", "mois"], how="left")
    itv = d["interventions"].copy()
    itv["mois"] = pd.to_datetime(itv["mois"])
    g = g.merge(itv, on=["id_exploitation", "mois"], how="left")
    g["nb"] = g["nb"].fillna(0)
    par = g.groupby("id_exploitation")
    g["interv_3m"] = par["nb"].transform(lambda s: s.shift(1).rolling(3, min_periods=1).sum())
    g["delai_3m"] = par["delai"].transform(lambda s: s.shift(1).rolling(3, min_periods=1).mean())
    # foyers du semestre PRECEDENT de la region
    sem = np.where(g["mois"].dt.month <= 6, 1, 2)
    g["annee_prec"] = np.where(sem == 1, g["mois"].dt.year - 1, g["mois"].dt.year)
    g["semestre_prec"] = np.where(sem == 1, 2, 1)
    fo = d["foyers"].rename(columns={"annee": "annee_prec", "semestre": "semestre_prec"})
    g = g.merge(fo, on=["region", "annee_prec", "semestre_prec"], how="left")
    return g


def decouper(g):
    """Decoupage temporel et cible. Le seuil de mortalite elevee est calcule sur l'entrainement SEUL."""
    train = g["mois"] <= "2024-06-01"
    val = (g["mois"] > "2024-06-01") & (g["mois"] <= "2024-12-01")
    test = (g["mois"] >= "2025-01-01") & (g["mois"] <= "2025-12-01")
    futur = g["mois"] == "2026-01-01"
    seuil = g.loc[train & (g["effectif_debut"] > 0), "taux_deces"].quantile(0.75)
    g = g.copy()
    g["y"] = np.where(g["taux_deces"].notna(), (g["taux_deces"] >= seuil).astype(float), np.nan)
    return g, train, val, test, futur, seuil


def pipeline(modele, num=None):
    num = NUM if num is None else num
    pre = ColumnTransformer(
        [("num", Pipeline([("imp", SimpleImputer(strategy="median")), ("sc", StandardScaler())]), num),
         ("cat", OneHotEncoder(handle_unknown="ignore", sparse_output=False), CAT)], sparse_threshold=0)
    return Pipeline([("pre", pre), ("m", modele)])


def entrainer_evaluer(g):
    """Entraine, selectionne, evalue. Renvoie les predictions, les metriques et les informations du modele."""
    g, train, val, test, futur, seuil = decouper(g)
    ok = g["y"].notna()
    X = g[NUM + CAT]
    y = g["y"]
    lr = pipeline(LogisticRegression(max_iter=2000))
    gb = pipeline(HistGradientBoostingClassifier(max_depth=3, learning_rate=0.05, max_iter=200, random_state=42))
    for m in (lr, gb):
        m.fit(X[train & ok], y[train & ok])
    p_val = lr.predict_proba(X[val & ok])[:, 1]
    auc_val = roc_auc_score(y[val & ok], p_val)
    auc_val_gb = roc_auc_score(y[val & ok], gb.predict_proba(X[val & ok])[:, 1])
    # seuil de decision : meilleur F1 sur la validation ; classes d'apres les quantiles de la validation
    seuils = np.linspace(0.05, 0.95, 91)
    f1s = [f1_score(y[val & ok], p_val >= s, zero_division=0) for s in seuils]
    seuil_dec = float(seuils[int(np.argmax(f1s))])
    q50, q80 = np.quantile(p_val, [0.5, 0.8])
    # modele final : entrainement + validation (tout ce qui precede 2025), evalue sur 2025
    ent = (train | val) & ok
    lr.fit(X[ent], y[ent])
    gb.fit(X[ent], y[ent])
    ytest = y[test & ok]
    p_test = lr.predict_proba(X[test & ok])[:, 1]
    naif = g.loc[test & ok, "taux_m1"].fillna(g.loc[ent, "taux_m1"].median())
    # controle de fuite : etiquettes d'entrainement melangees -> AUC attendue autour de 0,5
    aucs = []
    for graine in range(20):                       # 20 tirages : un seul tirage est trop bruite pour conclure
        melange = pipeline(LogisticRegression(max_iter=2000))
        melange.fit(X[ent], np.random.default_rng(graine).permutation(y[ent].to_numpy()))
        aucs.append(roc_auc_score(ytest, melange.predict_proba(X[test & ok])[:, 1]))
    # reference « statique » : meme modele avec les seules variables fixes (taille du troupeau, systeme, taille, region)
    statique = pipeline(LogisticRegression(max_iter=2000), num=["effectif_debut"])
    statique.fit(X[ent], y[ent])
    auc_statique = roc_auc_score(ytest, statique.predict_proba(X[test & ok])[:, 1])
    metriques = {
        "prevalence_test": float(ytest.mean()), "seuil_mortalite_elevee": float(seuil), "seuil_decision": seuil_dec,
        "auc_roc_test": roc_auc_score(ytest, p_test), "auc_pr_test": average_precision_score(ytest, p_test),
        "brier_test": brier_score_loss(ytest, p_test), "ecart_calibration_test": float(p_test.mean() - ytest.mean()),
        "precision_test": precision_score(ytest, p_test >= seuil_dec, zero_division=0),
        "rappel_test": recall_score(ytest, p_test >= seuil_dec, zero_division=0),
        "f1_test": f1_score(ytest, p_test >= seuil_dec, zero_division=0),
        "auc_roc_validation": auc_val, "auc_reference_gradient_boosting_test": roc_auc_score(ytest, gb.predict_proba(X[test & ok])[:, 1]),
        "auc_reference_naive_test": roc_auc_score(ytest, naif),
        "auc_etiquettes_melangees_moyenne": float(np.mean(aucs)), "auc_etiquettes_melangees_ecart_type": float(np.std(aucs)),
        "auc_reference_statique_test": auc_statique,
        "nb_lignes_entrainement": float(ent.sum()), "nb_lignes_test": float((test & ok).sum()),
    }
    # predictions : validation, test et mois suivant
    sortie = g.loc[(val | test | futur)].copy()
    sortie["proba"] = lr.predict_proba(X.loc[sortie.index])[:, 1]
    sortie["classe"] = np.where(sortie["proba"] >= q80, "eleve", np.where(sortie["proba"] >= q50, "moyen", "faible"))
    # facteurs cles : contributions (coefficient x valeur standardisee) les plus positives
    pre, m = lr.named_steps["pre"], lr.named_steps["m"]
    noms = [n.split("__", 1)[1] for n in pre.get_feature_names_out()]
    contrib = pre.transform(X.loc[sortie.index]) * m.coef_[0]
    facteurs = []
    for ligne in contrib:
        tops = [noms[i] for i in np.argsort(-ligne)[:2] if ligne[i] > 0]
        facteurs.append(", ".join(LIBELLES.get(t, t.replace("_", " ")) for t in tops) or "aucun facteur marquant")
    sortie["facteurs"] = facteurs
    coefs = pd.Series(m.coef_[0], index=noms).sort_values(key=abs, ascending=False)
    return sortie, metriques, coefs


def ecrire(conn, sortie, metriques, batch):
    from psycopg2.extras import execute_values
    cur = conn.cursor()
    cur.execute("DELETE FROM ml.ml_risque_sanitaire WHERE version_modele = %s", (VERSION,))
    lignes = [(int(r.exploitation_sk), int(r.mois.strftime("%Y%m%d")), round(float(r.proba), 5), r.classe, r.facteurs, VERSION, batch)
              for r in sortie.itertuples()]
    execute_values(cur, "INSERT INTO ml.ml_risque_sanitaire (exploitation_sk, date_sk, proba_risque, classe_risque, facteurs_cles, "
                        "version_modele, batch_id) VALUES %s", lignes)
    execute_values(cur, "INSERT INTO ml.ml_metrique (modele, version_modele, metrique, valeur, jeu_evaluation, batch_id) VALUES %s",
                   [("risque_sanitaire", VERSION, k, round(float(v), 4), "test_2025", batch) for k, v in metriques.items()])
    conn.commit()
    return len(lignes)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--batch", type=int, required=True)
    parser.add_argument("--sans-ecriture", action="store_true")
    args = parser.parse_args()
    import psycopg2
    from dotenv import load_dotenv
    load_dotenv(RACINE / "config" / ".env")
    conn = psycopg2.connect(host=os.getenv("PG_HOST", "localhost"), port=os.getenv("PG_PORT", "5432"), user=os.getenv("PG_USER", "postgres"),
                            password=os.getenv("PG_PASSWORD"), dbname=os.getenv("PG_DWH_DB", "dwh_elevage"))
    g = construire_grille(charger(conn))
    sortie, metriques, coefs = entrainer_evaluer(g)
    print(f"Grille : {len(g)} lignes ({g['id_exploitation'].nunique()} exploitations) ; predictions : {len(sortie)}")
    print("\nMETRIQUES (jeu de test = 2025, mois jamais vus a l'entrainement)")
    for k, v in metriques.items():
        print(f"  {k:40s} {v:10.4f}")
    print("\nFACTEURS LES PLUS INFLUENTS (coefficients standardises)")
    print(coefs.round(3).to_string())
    print("\nREPARTITION DES CLASSES (predictions) :", sortie["classe"].value_counts().to_dict())
    if not args.sans_ecriture:
        print(f"\nEcrit dans ml.ml_risque_sanitaire : {ecrire(conn, sortie, metriques, args.batch)} lignes + {len(metriques)} metriques")
    conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
