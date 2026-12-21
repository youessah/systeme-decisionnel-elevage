"""NLP 2 : resume automatique, en francais, de la situation sanitaire par region et par semestre.

Methode : generation par GABARITS a partir de CHIFFRES CALCULES dans l'entrepot. Chaque phrase est produite par une fonction qui ne
          dit que ce que les donnees contiennent : aucun texte libre invente, donc aucune « hallucination ». Chaque nombre du resume
          peut etre recompte par une requete SQL (une requete de controle est affichee pour un resume).
Sources : interventions veterinaires (fait + extractions du NLP 1 : symptomes les plus releves), foyers de maladies (WAHIS et simules),
          comparaison au semestre precedent et a la moyenne des trois regions.
Resultats : ml.nlp_resume_foyers (une ligne par region et par semestre).

Usage :  python generators/24_nlp_resume_foyers.py --batch 80 [--sans-ecriture]
"""
import argparse
import os
import sys
from datetime import date

import pandas as pd

from common import RACINE

VERSION = "resume_v1"
SQL_INTERVENTIONS = """SELECT l.region, d.annee, CASE WHEN extract(month FROM d.date_jour) <= 6 THEN 1 ELSE 2 END AS semestre,
       count(*) AS nb, avg(f.delai_h) AS delai_h, sum(f.cout_total_xaf) AS cout, sum(f.nb_deces) AS deces
FROM dwh.fact_intervention_veto f JOIN dwh.dim_date d ON d.date_sk = f.date_signalement_sk JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
WHERE NOT f.est_supprime GROUP BY 1, 2, 3"""
SQL_MALADIES = """SELECT l.region, d.annee, CASE WHEN extract(month FROM d.date_jour) <= 6 THEN 1 ELSE 2 END AS semestre, m.maladie AS libelle, count(*) AS n
FROM dwh.fact_intervention_veto f JOIN dwh.dim_date d ON d.date_sk = f.date_signalement_sk JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
JOIN dwh.dim_maladie m ON m.maladie_sk = f.maladie_sk WHERE NOT f.est_supprime AND f.maladie_sk > 0 GROUP BY 1, 2, 3, 4"""
SQL_SYMPTOMES = """SELECT l.region, d.annee, CASE WHEN extract(month FROM d.date_jour) <= 6 THEN 1 ELSE 2 END AS semestre, e.entite AS libelle, count(*) AS n
FROM ml.nlp_extractions_veto e JOIN dwh.fact_intervention_veto f USING (id_intervention)
JOIN dwh.dim_date d ON d.date_sk = f.date_signalement_sk JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk
WHERE e.type_entite = 'symptome' AND NOT e.est_nie AND e.version_modele = 'nlp_v1' AND NOT f.est_supprime GROUP BY 1, 2, 3, 4"""
SQL_FOYERS = """SELECT l.region, f.annee, f.semestre, f.origine, COALESCE(m.maladie, 'maladie non précisée') AS libelle, sum(f.nouveaux_foyers) AS n
FROM dwh.fact_foyer_maladie f JOIN dwh.dim_lieu l ON l.lieu_sk = f.lieu_sk LEFT JOIN dwh.dim_maladie m ON m.maladie_sk = f.maladie_sk AND m.maladie_sk > 0
GROUP BY 1, 2, 3, 4, 5"""


def nombre(x, decimales=0):
    """Format francais : espace pour les milliers, virgule decimale."""
    txt = f"{x:,.{decimales}f}".replace(",", " ")
    return txt.replace(".", ",")


def libelle_periode(annee, sem):
    return f"{'premier' if sem == 1 else 'second'} semestre {annee}"


def bornes(annee, sem):
    return (date(annee, 1, 1), date(annee, 6, 30)) if sem == 1 else (date(annee, 7, 1), date(annee, 12, 31))


def liste(items):
    """['a', 'b', 'c'] -> « a, b et c »."""
    items = list(items)
    return items[0] if len(items) == 1 else ", ".join(items[:-1]) + " et " + items[-1]


def composer(region, annee, sem, stat, precedent, maladies, symptomes, foyers, delai_moyen):
    """Ecrit le resume d'une region et d'un semestre. Toutes les entrees sont des chiffres issus de l'entrepot."""
    phrases = []
    p1 = f"{region}, {libelle_periode(annee, sem)} : {nombre(stat['nb'])} interventions vétérinaires"
    if precedent is not None and precedent["nb"]:
        ecart = 100.0 * (stat["nb"] - precedent["nb"]) / precedent["nb"]
        tendance = "stable" if abs(ecart) < 2 else (f"en hausse de {nombre(ecart, 1)} %" if ecart > 0 else f"en baisse de {nombre(-ecart, 1)} %")
        p1 += f" ({tendance} par rapport au semestre précédent)"
    p1 += f", pour un coût total de {nombre(stat['cout'] or 0)} FCFA."
    phrases.append(p1)
    if maladies:
        top = [f"{lib} ({nombre(n)} intervention{'s' if n > 1 else ''})" for lib, n in maladies[:3]]
        phrases.append(f"Maladies les plus fréquentes : {liste(top)}.")
    else:
        phrases.append("Aucune maladie n'a pu être attribuée aux interventions de la période.")
    if symptomes:
        phrases.append(f"Symptômes les plus relevés dans les comptes rendus (extraction automatique) : {liste([s for s, _ in symptomes[:4]])}.")
    if stat["delai_h"] is not None and delai_moyen:
        ecart = 100.0 * (stat["delai_h"] - delai_moyen) / delai_moyen
        position = ("supérieur à" if ecart > 10 else "inférieur à" if ecart < -10 else "proche de")
        phrases.append(f"Le délai moyen entre le signalement et l'intervention est de {nombre(stat['delai_h'], 1)} heures, "
                       f"{position} la moyenne des trois régions ({nombre(delai_moyen, 1)} heures).")
    if foyers:
        total = sum(n for _, _, n in foyers)
        par_origine = {}
        for _, origine, n in foyers:
            par_origine[origine] = par_origine.get(origine, 0) + n
        detail = ", ".join(f"{'WAHIS' if o == 'WAHIS' else 'simulés'} : {nombre(n)}" for o, n in sorted(par_origine.items()))
        par_maladie = {}
        for lib, _, n in foyers:
            par_maladie[lib] = par_maladie.get(lib, 0) + n
        principal = max(sorted(par_maladie), key=lambda lib: par_maladie[lib])
        phrases.append(f"Foyers déclarés : {nombre(total)} nouveaux foyers ({detail}), principalement {principal}.")
    else:
        phrases.append("Aucun nouveau foyer n'est déclaré pour cette région sur la période.")
    return " ".join(phrases)


def construire(donnees):
    """Compose tous les resumes. donnees : dictionnaire de DataFrames (interventions, maladies, symptomes, foyers)."""
    inter = donnees["interventions"].copy()
    delai_moyen = float(inter["delai_h"].astype(float).mean())
    index = {(r.region, int(r.annee), int(r.semestre)): {"nb": int(r.nb), "delai_h": None if pd.isna(r.delai_h) else float(r.delai_h),
                                                        "cout": 0.0 if pd.isna(r.cout) else float(r.cout)} for r in inter.itertuples()}

    def top(df, cle, colonnes=("libelle", "n")):
        sel = df[(df["region"] == cle[0]) & (df["annee"] == cle[1]) & (df["semestre"] == cle[2])]
        return [(str(r[0]), int(r[1])) for r in sel.sort_values(list(colonnes[1:]) + [colonnes[0]], ascending=[False, True])[list(colonnes)].itertuples(index=False)]
    resumes = []
    for (region, annee, sem), stat in sorted(index.items(), key=lambda kv: (kv[0][0], kv[0][1], kv[0][2])):
        cle = (region, annee, sem)
        prec = index.get((region, annee - 1, 2) if sem == 1 else (region, annee, 1))
        foy = donnees["foyers"]
        f = foy[(foy["region"] == region) & (foy["annee"] == annee) & (foy["semestre"] == sem) & (foy["n"] > 0)]
        foyers = [(str(r.libelle), str(r.origine), int(r.n)) for r in f.itertuples()]
        texte = composer(region, annee, sem, stat, prec, top(donnees["maladies"], cle), top(donnees["symptomes"], cle), foyers, delai_moyen)
        debut, fin = bornes(annee, sem)
        resumes.append((region, debut, fin, texte, stat["nb"]))
    return resumes


def ecrire(conn, resumes, batch):
    from psycopg2.extras import execute_values
    cur = conn.cursor()
    cur.execute("DELETE FROM ml.nlp_resume_foyers WHERE version_modele = %s", (VERSION,))
    execute_values(cur, "INSERT INTO ml.nlp_resume_foyers (region, periode_debut, periode_fin, resume, langue, nb_documents, methode, "
                        "version_modele, batch_id) VALUES %s",
                   [(r, d, f, t, "fr", n, "gabarits_sur_chiffres_calcules", VERSION, batch) for r, d, f, t, n in resumes])
    conn.commit()
    return len(resumes)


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
    donnees = {}
    for nom, sql in (("interventions", SQL_INTERVENTIONS), ("maladies", SQL_MALADIES), ("symptomes", SQL_SYMPTOMES), ("foyers", SQL_FOYERS)):
        cur = conn.cursor()
        cur.execute(sql)
        df = pd.DataFrame(cur.fetchall(), columns=[c[0] for c in cur.description])
        for col in ("annee", "semestre", "nb", "n", "delai_h", "cout", "deces"):
            if col in df.columns:
                df[col] = pd.to_numeric(df[col])
        donnees[nom] = df
    resumes = construire(donnees)
    print(f"{len(resumes)} resumes composes ({len({r[0] for r in resumes})} regions)\n")
    for r, d, f, t, n in resumes[:2] + resumes[-1:]:
        print(f"[{r} | {d} -> {f} | {n} documents]\n{t}\n")
    r0 = resumes[0]
    print(f"CONTROLE : recompter les interventions de {r0[0]} du {r0[1]} au {r0[2]} (doit donner {r0[4]}) :\n"
          f"  SELECT count(*) FROM dwh.fact_intervention_veto f JOIN dwh.dim_lieu l USING (lieu_sk) JOIN dwh.dim_date d ON d.date_sk = f.date_signalement_sk\n"
          f"  WHERE NOT f.est_supprime AND l.region = '{r0[0]}' AND d.date_jour BETWEEN DATE '{r0[1]}' AND DATE '{r0[2]}';")
    if not args.sans_ecriture:
        print(f"\nEcrit dans ml.nlp_resume_foyers : {ecrire(conn, resumes, args.batch)} resumes")
    conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
