"""ML 3 : detection d'anomalies sur les colliers GPS (une decision par collier et par jour).

Anomalies recherchees (evaluees contre gps_anomalies_verite.csv) :
    immobilite_maladie / immobilite_sans_deces : positions quasi identiques pendant 3 jours ou plus
    sortie_de_zone_vol                         : saut de plus de 40 km, puis fuite
    perte_signal_longue                        : aucune position pendant 3 jours, puis reprise
Trois detecteurs sont compares :
    regles    : seuils d'expert (etendue du jour, saut depuis la veille, series de jours sans mouvement ou sans signal) ;
                un grand deplacement couvert par une TRANSHUMANCE DECLAREE (fact_mouvement) n'est pas un vol
    isolation : Isolation Forest NON SUPERVISE sur des variables journalieres (nombre de positions, chemin parcouru, etendue,
                distance au kraal, saut depuis la veille, chemin et etendue relatifs au collier)
    hybride   : un jour est signale si l'un des deux le signale
Le type probable (type_suppose) est deduit des regles pour tous les jours signales.
Les etiquettes ne servent QU'A L'EVALUATION, jamais a l'entrainement. Un jour signale est correct s'il tombe a +/- 1 jour d'un
episode etiquete du meme collier ; un episode est detecte si un jour signale tombe dans sa fenetre (+/- 1 jour).
Resultats : ml.ml_anomalies_gps (jours signales par le detecteur retenu = meilleur F1) et ml.ml_metrique.

Usage :  python generators/22_ml_anomalies_gps.py --batch 60 [--sans-ecriture]
"""
import argparse
import os
import sys

import numpy as np
import pandas as pd
from sklearn.ensemble import IsolationForest

from common import RACINE, charger_cfg, dossier_verite

VERSION = "gps_v1"
SQL = """SELECT id_collier, horodatage, latitude, longitude, distance_kraal_km, exploitation_sk
         FROM dwh.fact_gps_position ORDER BY id_collier, horodatage"""
SQL_TRANSHUMANCES = """SELECT x.id_exploitation, d1.date_jour, COALESCE(d2.date_jour, d1.date_jour)
                       FROM dwh.fact_mouvement m JOIN dwh.dim_exploitation x USING (exploitation_sk)
                       JOIN dwh.dim_date d1 ON d1.date_sk = m.date_sk LEFT JOIN dwh.dim_date d2 ON d2.date_sk = m.date_arrivee_sk
                       WHERE m.type_mouvement ILIKE '%transhum%'"""
TYPE_VERITE = {"immobilite_maladie": "immobilite", "immobilite_sans_deces": "immobilite",
               "sortie_de_zone_vol": "vol", "perte_signal_longue": "perte_signal"}


def haversine_m(lat1, lon1, lat2, lon2):
    """Distance en metres entre deux points (tableaux numpy)."""
    p1, p2 = np.radians(lat1.astype(float)), np.radians(lat2.astype(float))
    a = np.sin((p2 - p1) / 2) ** 2 + np.cos(p1) * np.cos(p2) * np.sin(np.radians(lon2.astype(float) - lon1.astype(float)) / 2) ** 2
    return 6371000.0 * 2 * np.arcsin(np.sqrt(a))


def serie_longue(masque, grp, longueur):
    """Vrai pour chaque jour appartenant a une serie d'au moins `longueur` jours consecutifs verifiant `masque`, par collier."""
    rupture = (masque != masque.groupby(grp).shift()) | grp.ne(grp.shift())
    numero = rupture.cumsum()
    taille = masque.groupby(numero).transform("size")
    return masque & (taille >= longueur)


def jours_collier(df):
    """Table collier x jour (calendrier complet entre la premiere et la derniere position recue) avec les variables du jour."""
    df = df.sort_values(["id_collier", "horodatage"]).copy()
    df["jour"] = df["horodatage"].dt.normalize()
    cle = [df["id_collier"], df["jour"]]
    df["lat_prec"] = df.groupby(cle)["latitude"].shift()
    df["lon_prec"] = df.groupby(cle)["longitude"].shift()
    df["pas_m"] = haversine_m(df["lat_prec"].fillna(df["latitude"]), df["lon_prec"].fillna(df["longitude"]), df["latitude"], df["longitude"])
    j = df.groupby(["id_collier", "jour"]).agg(
        n_pos=("latitude", "size"), chemin_m=("pas_m", "sum"), dist_kraal_max_km=("distance_kraal_km", "max"),
        lat_min=("latitude", "min"), lat_max=("latitude", "max"), lon_min=("longitude", "min"), lon_max=("longitude", "max"),
        lat_deb=("latitude", "first"), lon_deb=("longitude", "first"), lat_fin=("latitude", "last"), lon_fin=("longitude", "last"),
        exploitation_sk=("exploitation_sk", "last")).reset_index()
    j["etendue_m"] = haversine_m(j["lat_min"], j["lon_min"], j["lat_max"], j["lon_max"])
    # calendrier complet : les jours sans aucune position (perte de signal) deviennent des lignes a n_pos = 0
    pieces = []
    for collier, g in j.groupby("id_collier"):
        g = g.set_index("jour").reindex(pd.date_range(g["jour"].min(), g["jour"].max(), freq="D"))
        g["id_collier"], g.index.name = collier, "jour"
        g["n_pos"] = g["n_pos"].fillna(0)
        g["exploitation_sk"] = g["exploitation_sk"].ffill().bfill()
        pieces.append(g.reset_index())
    c = pd.concat(pieces, ignore_index=True)
    # saut depuis la derniere position connue (meme apres un jour sans signal)
    c["lat_veille"] = c.groupby("id_collier")["lat_fin"].ffill().groupby(c["id_collier"]).shift()
    c["lon_veille"] = c.groupby("id_collier")["lon_fin"].ffill().groupby(c["id_collier"]).shift()
    c["saut_km"] = (haversine_m(c["lat_veille"], c["lon_veille"], c["lat_deb"], c["lon_deb"]) / 1000.0).fillna(0.0)
    c[["chemin_m", "etendue_m", "dist_kraal_max_km"]] = c[["chemin_m", "etendue_m", "dist_kraal_max_km"]].fillna(0.0)
    c["log_chemin"], c["log_etendue"] = np.log1p(c["chemin_m"]), np.log1p(c["etendue_m"])
    actif = c["n_pos"] >= 2
    for col in ("log_chemin", "log_etendue"):          # relatif au collier : un troupeau de l'Ouest bouge moins qu'un troupeau pastoral
        med = c.loc[actif].groupby("id_collier")[col].median()
        c[col + "_rel"] = c[col] - c["id_collier"].map(med).fillna(0.0)
    return c.sort_values(["id_collier", "jour"]).reset_index(drop=True)


def detecter(c, contamination=0.004, transhumances=None):
    """Applique les trois detecteurs ; ajoute les colonnes drapeau_*, score_isolation et type_suppose."""
    c = c.copy()
    grp = c["id_collier"]
    sans_signal = serie_longue(c["n_pos"] == 0, grp, 3)
    immobile = serie_longue((c["n_pos"] >= 2) & (c["etendue_m"] < 80), grp, 3)
    vol = (c["etendue_m"] >= 40000) | (c["saut_km"] >= 40)
    # un grand deplacement accompagne d'une TRANSHUMANCE DECLAREE (fact_mouvement, meme exploitation, a +/- 2 jours) n'est pas un vol
    explique = pd.Series(False, index=c.index)
    if transhumances is not None and len(transhumances) and "id_exploitation" in c.columns:
        cand = c.loc[vol, ["id_exploitation", "jour"]].reset_index().merge(transhumances, on="id_exploitation")
        cand = cand[(cand["jour"] >= cand["depart"] - pd.Timedelta(days=2)) & (cand["jour"] <= cand["arrivee"] + pd.Timedelta(days=2))]
        explique.loc[cand["index"].unique()] = True
    vol = vol & ~explique
    c["explique_transhumance"] = explique
    c["drapeau_regles"] = sans_signal | immobile | vol
    c["type_suppose"] = np.select([vol, sans_signal, immobile], ["sortie_de_zone_vol", "perte_signal_longue", "immobilite_prolongee"],
                                  default="inhabituel")
    variables = ["n_pos", "log_chemin_rel", "log_etendue_rel", "dist_kraal_max_km", "saut_km"]
    modele = IsolationForest(n_estimators=300, contamination=contamination, random_state=42)
    modele.fit(c[variables])
    c["score_isolation"] = -modele.score_samples(c[variables])            # plus il est eleve, plus le jour est atypique
    c["drapeau_isolation"] = modele.predict(c[variables]) == -1
    c["drapeau_hybride"] = c["drapeau_regles"] | c["drapeau_isolation"]
    return c


def evaluer(c, verite):
    """Compare chaque detecteur aux episodes etiquetes. Renvoie (metriques, details par type)."""
    v = verite.copy()
    v["debut_j"] = pd.to_datetime(v["debut"]).dt.normalize()
    v["fin_j"] = pd.to_datetime(v["fin"]).dt.normalize()
    v["fin_j"] = np.maximum(v["fin_j"] - pd.Timedelta(days=1), v["debut_j"])
    v["type"] = v["type_anomalie"].map(TYPE_VERITE)
    metriques, detail = {}, {}
    # jours « corrects » : a +/- 1 jour d'un episode du meme collier
    fenetre = {}
    for r in v.itertuples():
        fenetre.setdefault(r.id_collier, []).extend(pd.date_range(r.debut_j - pd.Timedelta(days=1), r.fin_j + pd.Timedelta(days=1)))
    corrects = {(k, d) for k, ds in fenetre.items() for d in ds}
    for nom in ("regles", "isolation", "hybride"):
        sig = c[c[f"drapeau_{nom}"]]
        tp = sum((r.id_collier, r.jour) in corrects for r in sig.itertuples())
        detectes = []
        for r in v.itertuples():
            s = sig[(sig["id_collier"] == r.id_collier) & (sig["jour"] >= r.debut_j - pd.Timedelta(days=1)) & (sig["jour"] <= r.fin_j + pd.Timedelta(days=1))]
            detectes.append(len(s) > 0)
        v[f"det_{nom}"] = detectes
        precision = tp / len(sig) if len(sig) else 0.0
        rappel = float(np.mean(detectes))
        metriques[f"precision_jours_{nom}"] = precision
        metriques[f"rappel_episodes_{nom}"] = rappel
        metriques[f"f1_{nom}"] = 2 * precision * rappel / (precision + rappel) if precision + rappel else 0.0
        metriques[f"fausses_alertes_pour_1000_jours_{nom}"] = 1000.0 * (len(sig) - tp) / len(c)
        for t, g in v.groupby("type_anomalie"):
            detail[(nom, t)] = (float(g[f"det_{nom}"].mean()), len(g))
    metriques["nb_episodes_etiquetes"] = float(len(v))
    metriques["nb_jours_collier"] = float(len(c))
    return metriques, detail, v, corrects


def diagnostic(c, v, corrects, nom):
    """Affiche ce que le detecteur retenu rate (episodes manques) et ce qu'il signale a tort (fausses alertes)."""
    sig = c[c[f"drapeau_{nom}"]].copy()
    sig["correct"] = [(r.id_collier, r.jour) in corrects for r in sig.itertuples()]
    faux = sig[~sig["correct"]]
    print(f"\nFAUSSES ALERTES du detecteur retenu : {len(faux)} jours sur {len(sig)} signales")
    if len(faux):
        print("  par type suppose :", faux["type_suppose"].value_counts().to_dict(), "| colliers concernes :", faux["id_collier"].nunique())
        print("  colliers les plus touches :", faux.groupby("id_collier").size().sort_values(ascending=False).head(5).to_dict())
    bornes = c.groupby("id_collier")["jour"].agg(["min", "max"])
    manques = v[~v[f"det_{nom}"]]
    print(f"EPISODES NON DETECTES : {len(manques)}")
    for r in manques.itertuples():
        b = bornes.loc[r.id_collier]
        print(f"  {r.type_anomalie:22s} {r.id_collier} du {r.debut_j:%Y-%m-%d} au {r.fin_j:%Y-%m-%d} ; collier recu du {b['min']:%Y-%m-%d} au {b['max']:%Y-%m-%d}")


def ecrire(conn, c, nom, metriques, batch):
    from psycopg2.extras import execute_values
    cur = conn.cursor()
    cur.execute("DELETE FROM ml.ml_anomalies_gps WHERE version_modele = %s", (VERSION,))
    sig = c[c[f"drapeau_{nom}"]]
    lignes = [(r.id_collier, int(r.jour.strftime("%Y%m%d")), int(r.exploitation_sk), round(float(r.score_isolation), 5), True,
               r.type_suppose, VERSION, batch) for r in sig.itertuples()]
    execute_values(cur, "INSERT INTO ml.ml_anomalies_gps (id_collier, date_sk, exploitation_sk, score_anomalie, est_anomalie, "
                        "type_suppose, version_modele, batch_id) VALUES %s", lignes)
    execute_values(cur, "INSERT INTO ml.ml_metrique (modele, version_modele, metrique, valeur, jeu_evaluation, batch_id) VALUES %s",
                   [("anomalies_gps", VERSION, k, round(float(val), 4), "annee_2025", batch) for k, val in metriques.items()])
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
    cur = conn.cursor()
    cur.execute("SELECT exploitation_sk, id_exploitation FROM dwh.dim_exploitation")
    id_expl = dict(cur.fetchall())
    cur.execute(SQL_TRANSHUMANCES)
    th = pd.DataFrame(cur.fetchall(), columns=["id_exploitation", "depart", "arrivee"])
    th["depart"], th["arrivee"] = pd.to_datetime(th["depart"]), pd.to_datetime(th["arrivee"])
    cur.execute(SQL)
    df = pd.DataFrame(cur.fetchall(), columns=[d[0] for d in cur.description])
    for col in ("latitude", "longitude", "distance_kraal_km"):
        df[col] = pd.to_numeric(df[col])
    df["horodatage"] = pd.to_datetime(df["horodatage"])
    c = jours_collier(df)
    c["id_exploitation"] = c["exploitation_sk"].astype(int).map(id_expl)
    c = detecter(c, transhumances=th)
    verite = pd.read_csv(dossier_verite(charger_cfg()) / "gps_anomalies_verite.csv")
    metriques, detail, episodes, corrects = evaluer(c, verite)
    metriques["jours_vol_expliques_par_transhumance"] = float(c["explique_transhumance"].sum())
    print(f"{len(df)} positions, {df['id_collier'].nunique()} colliers, {len(c)} jours-collier ; {int(metriques['nb_episodes_etiquetes'])} episodes etiquetes")
    print("\nEVALUATION (jour correct = a +/- 1 jour d'un episode etiquete)")
    print(pd.DataFrame({n: {"precision_jours": metriques[f"precision_jours_{n}"], "rappel_episodes": metriques[f"rappel_episodes_{n}"],
                            "f1": metriques[f"f1_{n}"], "fausses_alertes/1000j": metriques[f"fausses_alertes_pour_1000_jours_{n}"]}
                        for n in ("regles", "isolation", "hybride")}).round(3).to_string())
    print("\nRAPPEL PAR TYPE D'ANOMALIE (nombre d'episodes)")
    for t in sorted({k[1] for k in detail}):
        print(f"  {t:24s}" + "  ".join(f"{n}: {detail[(n, t)][0]:.2f}" for n in ("regles", "isolation", "hybride")) + f"   ({detail[('regles', t)][1]} episodes)")
    meilleur = max(("regles", "isolation", "hybride"), key=lambda n: metriques[f"f1_{n}"])
    print(f"\nDetecteur retenu (meilleur F1) : {meilleur} ; jours signales : {int(c[f'drapeau_{meilleur}'].sum())}")
    diagnostic(c, episodes, corrects, meilleur)
    if not args.sans_ecriture:
        print(f"Ecrit dans ml.ml_anomalies_gps : {ecrire(conn, c, meilleur, metriques, args.batch)} lignes + {len(metriques)} metriques")
    conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
