"""ML 2 : prevision du prix au kilo vif (XAF/kg) ET des volumes vendus (kg) par espece, de janvier a juin 2026, avec intervalle a 90 %.

Donnees  : releves hebdomadaires des marches (dwh.fact_releve_prix), agreges par MOIS et par espece (moyenne ponderee par le
           nombre de tetes presentees), convertis en francs CFA.
Modele   : regression sur le LOGARITHME du prix (les variations sont relatives) avec
           - une tendance lineaire (inflation),
           - une saisonnalite annuelle (sinus et cosinus),
           - la TABASKI : mois de la fete et mois qui la precede (date connue a l'avance par le calendrier ; elle recule d'environ
             11 jours par an, donc une saisonnalite a mois fixe ne la capte pas),
           - une correction autoregressive d'ordre 1 des residus (l'ecart du dernier mois persiste en s'attenuant).
           Intervalle : variance de prevision de l'AR(1) + incertitude des coefficients (hypothese de normalite des log-residus).
Validation : retrospective GLISSANTE (« rolling origin ») : pour chaque mois d'origine de decembre 2024 a septembre 2025, on
           n'entraine que sur le passe et on prevoit 1 a 3 mois ; jamais de decoupage aleatoire. Comparaison a trois references :
           dernier prix observe (naif), meme mois de l'an dernier (saisonnier naif), moyenne mobile sur 3 mois.
           On mesure l'erreur absolue moyenne (MAE), l'erreur relative (MAPE) et la couverture reelle de l'intervalle a 90 %.
Volumes  : meme methode appliquee au volume mensuel vendu (poids total, dwh.fact_vente_prix, ventes non annulees) ; les metriques
           des volumes sont prefixees « volume_ » dans ml.ml_metrique.
Resultats : ml.ml_prevision_prix (prix, bornes, volume prevu) et ml.ml_metrique.

Usage :  python generators/21_ml_prix.py --batch 50 [--sans-ecriture]
"""
import argparse
import os
import sys

import numpy as np
import pandas as pd

from common import RACINE

VERSION = "prix_v1"
Z90 = 1.645
HORIZON = 6
ORIGINES = pd.date_range("2024-12-01", "2025-09-01", freq="MS")
TABASKI = [pd.Timestamp(x) for x in ("2022-07-09", "2023-06-28", "2024-06-16", "2025-06-06", "2026-05-27")]
SQL = """SELECT e.espece, f.espece_race_sk, date_trunc('month', d.date_jour)::date AS mois,
                COALESCE(sum(f.prix_moyen_kg_xaf * f.nb_presentes) / NULLIF(sum(f.nb_presentes), 0), avg(f.prix_moyen_kg_xaf)) AS prix
         FROM dwh.fact_releve_prix f JOIN dwh.dim_date d ON d.date_sk = f.date_sk
         JOIN dwh.dim_espece_race e USING (espece_race_sk)
         WHERE f.prix_moyen_kg_xaf IS NOT NULL AND e.espece_race_sk > 0 GROUP BY 1, 2, 3"""


SQL_VOLUME = """SELECT e.espece, f.espece_race_sk, date_trunc('month', d.date_jour)::date AS mois, sum(f.poids_total_kg) AS prix
                FROM dwh.fact_vente_prix f JOIN dwh.dim_date d ON d.date_sk = f.date_sk
                JOIN dwh.dim_espece_race e USING (espece_race_sk)
                WHERE NOT f.est_supprime AND f.poids_total_kg > 0 AND e.espece_race_sk > 0 GROUP BY 1, 2, 3"""


def regresseurs(mois, t0):
    """Matrice de regression : constante, tendance, saison annuelle, mois de la Tabaski, mois qui la precede."""
    mois = pd.DatetimeIndex(mois)
    t = ((mois.year - t0.year) * 12 + (mois.month - t0.month)).to_numpy(float)
    m = mois.month.to_numpy(float)

    def contient(d):
        return float(any(d.year == x.year and d.month == x.month for x in TABASKI))
    tab = np.array([contient(d) for d in mois])
    veille = np.array([contient(d + pd.offsets.MonthBegin(1)) for d in mois])
    return np.column_stack([np.ones(len(mois)), t, np.sin(2 * np.pi * m / 12), np.cos(2 * np.pi * m / 12), tab, veille])


def ajuster(serie):
    """Ajuste le modele sur une serie mensuelle (prix en XAF/kg). Renvoie un dictionnaire de parametres."""
    y = np.log(np.maximum(serie.to_numpy(float), 1.0))                  # plancher a 1 : un mois sans vente ne doit pas donner log(0)
    t0 = serie.index[0]
    X = regresseurs(serie.index, t0)
    beta = np.linalg.lstsq(X, y, rcond=None)[0]
    e = y - X @ beta
    phi = float(np.clip(np.corrcoef(e[1:], e[:-1])[0, 1], 0.0, 0.9)) if len(e) > 3 else 0.0
    sigma2 = float(e @ e / max(len(y) - X.shape[1], 1))
    return {"beta": beta, "phi": phi, "sigma2": sigma2, "t0": t0, "derniere": e[-1], "fin": serie.index[-1],
            "xtx_inv": np.linalg.pinv(X.T @ X)}


def prevoir(p, h_max):
    """Prevision a 1..h_max mois : moyenne et bornes a 90 % (en XAF/kg)."""
    mois = pd.date_range(p["fin"] + pd.offsets.MonthBegin(1), periods=h_max, freq="MS")
    X = regresseurs(mois, p["t0"])
    h = np.arange(1, h_max + 1)
    log_moy = X @ p["beta"] + (p["phi"] ** h) * p["derniere"]
    levier = np.einsum("ij,jk,ik->i", X, p["xtx_inv"], X)
    sd = np.sqrt(p["sigma2"] * (1 - p["phi"] ** (2 * h)) + p["sigma2"] * levier)
    return pd.DataFrame({"mois": mois, "h": h, "prevu": np.exp(log_moy), "bas": np.exp(log_moy - Z90 * sd),
                         "haut": np.exp(log_moy + Z90 * sd)})


def retrospective(series):
    """Validation glissante : une ligne par espece, origine, horizon (1 a 3) et methode."""
    lignes = []
    for espece, s in series.items():
        for origine in ORIGINES:
            passe = s[s.index <= origine]
            if len(passe) < 24:
                continue
            futur = s[(s.index > origine)].iloc[:3]
            p = prevoir(ajuster(passe), len(futur))
            for k, (mois, reel) in enumerate(futur.items()):
                h = k + 1
                an_dernier = s.get(mois - pd.DateOffset(years=1), np.nan)
                refs = {"modele": p["prevu"].iloc[k], "naif": passe.iloc[-1], "saisonnier_naif": an_dernier,
                        "moyenne_mobile_3m": passe.iloc[-3:].mean()}
                for methode, prevu in refs.items():
                    lignes.append((espece, origine, h, methode, reel, prevu,
                                   (p["bas"].iloc[k] <= reel <= p["haut"].iloc[k]) if methode == "modele" else np.nan))
    df = pd.DataFrame(lignes, columns=["espece", "origine", "h", "methode", "reel", "prevu", "dans_intervalle"])
    df["erreur_abs"] = (df["reel"] - df["prevu"]).abs()
    df["erreur_pct"] = 100 * df["erreur_abs"] / df["reel"]
    return df


def resumer(df, prefixe=""):
    """Metriques agregees pour ml.ml_metrique (prefixe « volume_ » pour les volumes)."""
    m = {}
    for h in (1, 3):
        for methode in ("modele", "naif", "saisonnier_naif", "moyenne_mobile_3m"):
            sel = df[(df["h"] == h) & (df["methode"] == methode)].dropna(subset=["prevu"])
            if len(sel):
                m[f"{prefixe}mape_{methode}_h{h}"] = float(sel["erreur_pct"].mean())
                m[f"{prefixe}mae_{methode}_h{h}"] = float(sel["erreur_abs"].mean())
    modele = df[df["methode"] == "modele"]
    m[f"{prefixe}couverture_intervalle_90"] = float(modele["dans_intervalle"].astype(float).mean())
    m[f"{prefixe}nb_previsions_evaluees"] = float(len(modele))
    return m


def charger_series(conn, sql=SQL):
    cur = conn.cursor()
    cur.execute(sql)
    df = pd.DataFrame(cur.fetchall(), columns=[c[0] for c in cur.description])
    df["prix"] = pd.to_numeric(df["prix"])
    df["mois"] = pd.to_datetime(df["mois"])
    series, sks = {}, {}
    for (espece, sk), g in df.groupby(["espece", "espece_race_sk"]):
        s = g.set_index("mois")["prix"].sort_index().asfreq("MS")
        manquants = int(s.isna().sum())
        if manquants:
            print(f"  {espece} : {manquants} mois sans releve, interpoles")
            s = s.interpolate(limit_direction="both")
        series[espece], sks[espece] = s, int(sk)
    return series, sks


def assembler(series_prix, series_volume):
    """Previsions 2026 par espece : prix, bornes a 90 % et volume prevu (kg) quand la serie de volumes existe."""
    morceaux = []
    for espece, s in series_prix.items():
        pr = prevoir(ajuster(s), HORIZON)
        pr["espece"] = espece
        if espece in series_volume:
            pr["volume"] = prevoir(ajuster(series_volume[espece]), HORIZON)["prevu"].to_numpy()
        else:
            pr["volume"] = np.nan
        morceaux.append(pr)
    return pd.concat(morceaux, ignore_index=True)


def ecrire(conn, previsions, metriques, sks, batch):
    from psycopg2.extras import execute_values
    cur = conn.cursor()
    cur.execute("DELETE FROM ml.ml_prevision_prix WHERE version_modele = %s", (VERSION,))
    lignes = [(sks[r.espece], int(r.mois.strftime("%Y%m%d")), round(float(r.prevu), 2), round(float(r.bas), 2),
               round(float(r.haut), 2), None if pd.isna(r.volume) else round(float(r.volume), 2), VERSION, batch)
              for r in previsions.itertuples()]
    execute_values(cur, "INSERT INTO ml.ml_prevision_prix (espece_race_sk, date_sk, prix_kg_prevu_xaf, prix_kg_borne_basse, "
                        "prix_kg_borne_haute, volume_prevu_kg, version_modele, batch_id) VALUES %s", lignes)
    execute_values(cur, "INSERT INTO ml.ml_metrique (modele, version_modele, metrique, valeur, jeu_evaluation, batch_id) VALUES %s",
                   [("prevision_prix", VERSION, k, round(v, 4), "retrospective_2025", batch) for k, v in metriques.items()])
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
    series, sks = charger_series(conn)
    print("Series mensuelles :", {e: f"{len(s)} mois, {s.index.min():%Y-%m} a {s.index.max():%Y-%m}" for e, s in series.items()})
    bt = retrospective(series)
    metriques = resumer(bt)
    print("\nVALIDATION GLISSANTE (origines dec. 2024 a sept. 2025, horizons 1 a 3 mois)")
    tab = bt.groupby(["h", "methode"])["erreur_pct"].mean().unstack().round(2)
    print("MAPE (%) par horizon et par methode :\n", tab.to_string())
    print(f"\nCouverture reelle de l'intervalle a 90 % : {metriques['couverture_intervalle_90']:.3f} "
          f"({int(metriques['nb_previsions_evaluees'])} previsions evaluees)")
    par_espece = bt[(bt["methode"] == "modele") & (bt["h"] == 1)].groupby("espece")["erreur_pct"].mean().round(2)
    print("MAPE du modele a 1 mois, par espece :", par_espece.to_dict())
    series_v, _ = charger_series(conn, SQL_VOLUME)
    print("\nVOLUMES VENDUS : series mensuelles", {e: f"{len(v)} mois, moyenne {v.mean():,.0f} kg".replace(",", " ") for e, v in series_v.items()})
    bt_v = retrospective(series_v)
    metriques.update(resumer(bt_v, "volume_"))
    print("VALIDATION GLISSANTE DES VOLUMES : MAPE (%) par horizon et par methode :\n",
          bt_v.groupby(["h", "methode"])["erreur_pct"].mean().unstack().round(2).to_string())
    print(f"Couverture reelle de l'intervalle a 90 % (volumes) : {metriques['volume_couverture_intervalle_90']:.3f}")
    previsions = assembler(series, series_v)
    print("\nPREVISIONS 2026 : prix (XAF/kg)")
    print(previsions.pivot(index="mois", columns="espece", values="prevu").round(0).to_string())
    print("PREVISIONS 2026 : volumes vendus (kg)")
    print(previsions.pivot(index="mois", columns="espece", values="volume").round(0).to_string())
    if not args.sans_ecriture:
        print(f"\nEcrit dans ml.ml_prevision_prix : {ecrire(conn, previsions, metriques, sks, args.batch)} lignes + {len(metriques)} metriques")
    conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
