"""Charge la source 8 (Excel : production de lait et d'oeufs) dans staging.stg_production.

Chargeur de SECOURS, lance par Talend (job j_stg_production, composant tSystem) comme le script des CSV simples.
Principe identique aux autres jobs de staging :
  - journal « EN_COURS » dans audit.etl_run_log, puis « SUCCES » (ou « ECHEC » avec le message d'erreur) ;
  - vidage de staging.stg_production, puis chargement en masse (COPY) ;
  - AUCUN typage, AUCUN filtre : le staging reste brut. Les cellules sont converties en texte :
      date Excel -> 'AAAA-MM-JJ', nombre entier -> '12', nombre decimal -> '11.2', texte -> tel quel (par exemple '03/05/2024' ou '12,5').
    Les defauts volontaires (dates en texte, virgule decimale) arrivent donc tels quels dans le staging.

Usage :  python generators/16_charger_excel.py --batch 12
Code de sortie : 0 si le chargement a reussi, 1 sinon (Talend lit ce code).
"""
import argparse
import csv
import io
import os
import sys
from datetime import date, datetime

from common import RACINE, charger_cfg

COLONNES = ["date", "id_exploitation", "litres_lait", "nb_vaches_lactation", "nb_oeufs", "nb_pondeuses"]


def texte(v):
    """Convertit une cellule Excel en texte brut, sans interpretation."""
    if v is None:
        return None
    if isinstance(v, datetime):
        return v.strftime("%Y-%m-%d") if (v.hour, v.minute, v.second) == (0, 0, 0) else v.strftime("%Y-%m-%d %H:%M:%S")
    if isinstance(v, date):
        return v.isoformat()
    if isinstance(v, bool):
        return str(v)
    if isinstance(v, float):
        return str(int(v)) if v.is_integer() else repr(round(v, 6))
    return str(v)


def lire_classeur(chemin):
    """Genere les lignes (liste de 6 textes) de toutes les feuilles « Production_* »."""
    from openpyxl import load_workbook
    classeur = load_workbook(chemin, read_only=True, data_only=True)
    try:
        feuilles = [n for n in classeur.sheetnames if n.startswith("Production_")]
        if not feuilles:
            raise RuntimeError("Aucune feuille « Production_* » dans " + str(chemin))
        for nom in feuilles:
            for ligne in classeur[nom].iter_rows(min_row=2, values_only=True):
                valeurs = [texte(c) for c in list(ligne)[:len(COLONNES)]]
                valeurs += [None] * (len(COLONNES) - len(valeurs))
                if all(v is None for v in valeurs):
                    continue                      # ligne vide
                yield valeurs
    finally:
        classeur.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--batch", type=int, required=True, help="numero du lot de chargement (context.batch_id)")
    parser.add_argument("--fichier", help="chemin du classeur (par defaut : celui de la configuration)")
    args = parser.parse_args()

    cfg = charger_cfg()
    chemin = args.fichier or (RACINE / cfg["production"]["sortie"] / "production_lait_oeufs.xlsx")
    import psycopg2
    from dotenv import load_dotenv
    load_dotenv(RACINE / "config" / ".env")
    conn = psycopg2.connect(host=os.getenv("PG_HOST", "localhost"), port=os.getenv("PG_PORT", "5432"),
                            user=os.getenv("PG_USER", "postgres"), password=os.getenv("PG_PASSWORD"),
                            dbname=os.getenv("PG_DWH_DB", "dwh_elevage"))
    cur = conn.cursor()
    cur.execute("INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) "
                "VALUES (%s, 'j_stg_production', 'production', 'MANUEL', 'COMPLET', 'EN_COURS')", (args.batch,))
    conn.commit()
    try:
        tampon = io.StringIO()
        ecrivain = csv.writer(tampon, lineterminator="\n")
        n = 0
        for valeurs in lire_classeur(chemin):
            ecrivain.writerow(["" if v is None else v for v in valeurs] + [args.batch])
            n += 1
        tampon.seek(0)
        cur.execute("TRUNCATE staging.stg_production")
        cur.copy_expert("COPY staging.stg_production (" + ", ".join(COLONNES) + ", batch_id) FROM STDIN WITH (FORMAT csv)", tampon)
        cur.execute("SELECT count(*) FROM staging.stg_production")
        charge = cur.fetchone()[0]
        statut = "SUCCES" if charge == n else "PARTIEL"
        cur.execute("UPDATE audit.etl_run_log SET fin = now(), statut = %s, lignes_lues = %s, lignes_chargees = %s "
                    "WHERE batch_id = %s AND nom_job = 'j_stg_production'", (statut, n, charge, args.batch))
        conn.commit()
        print(f"stg_production : {n} lignes lues, {charge} chargees ({statut})")
        return 0 if statut == "SUCCES" else 1
    except Exception as e:                       # noqa: BLE001 - tout echec doit etre journalise
        conn.rollback()
        cur.execute("UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = %s "
                    "WHERE batch_id = %s AND nom_job = 'j_stg_production'", (str(e)[:900], args.batch))
        conn.commit()
        print("ECHEC :", e, file=sys.stderr)
        return 1
    finally:
        conn.close()


if __name__ == "__main__":
    sys.exit(main())
