"""Charge UN fichier de ventes depose dans data/inbox/ (declencheur « arrivee de fichier »).

Deux types de fichiers, reconnus par leur nom :
    vente_*.csv              nouvelles transactions ou versions corrigees (UPSERT sur id_transaction)
    vente_annulations_*.csv  transactions annulees (suppression LOGIQUE : est_supprime = vrai)

Deroulement (tout ce qui touche l'entrepot est dans UNE transaction : en cas d'incident, RIEN n'est charge) :
    1. numero de lot, journal « EN_COURS » (valide tout de suite, pour que meme un echec soit trace) ;
    2. validation du fichier : en-tete attendu, nombre de champs de chaque ligne ;
    3. staging : vidage de staging.stg_vente (ou stg_vente_annulation) puis chargement du fichier ;
    4. controle qualite, puis chargement du fait (ou application des annulations) ;
    5. filigrane mis a jour, journal « SUCCES », fichier archive dans data/archive/.
En cas d'incident : retour en arriere complet, journal « ECHEC » avec le message, fichier deplace dans data/quarantaine/,
code de sortie 1. REPRISE = corriger le fichier (ou la cause) et le redeposer : le chargement est idempotent.

Usage :  python generators/18_charger_fichier.py data/inbox/vente_J1.csv
         python generators/18_charger_fichier.py data/inbox/vente_J2.csv --panne   (simule une panne apres le staging)
"""
import argparse
import csv
import io
import os
import re
import shutil
import sys
from datetime import datetime
from pathlib import Path

from common import RACINE

COL_VENTE = ["id_transaction", "date_transaction", "id_marche", "marche", "region", "id_exploitation", "id_animal", "id_lot",
             "espece", "nb_tetes", "poids_total_kg", "prix_total", "devise", "destination_categorie", "destination", "updated_at"]
COL_ANNUL = ["id_transaction", "date_annulation", "motif"]


def type_fichier(nom):
    """Reconnait le type du fichier d'apres son nom (annulations avant ventes : le motif est plus precis)."""
    if re.fullmatch(r"vente_annulations_.+\.csv", nom):
        return "annulation"
    if re.fullmatch(r"vente_.+\.csv", nom):
        return "vente"
    raise ValueError("nom de fichier non reconnu : " + nom)


def valider(chemin, colonnes):
    """Controle l'en-tete et le nombre de champs de chaque ligne ; renvoie les lignes. Leve ValueError au premier probleme."""
    with open(chemin, encoding="utf-8-sig", newline="") as f:
        lecteur = csv.reader(f)
        entete = next(lecteur, None)
        if entete != colonnes:
            raise ValueError(f"en-tete invalide : {entete} au lieu de {colonnes}")
        lignes = []
        for n, ligne in enumerate(lecteur, start=2):
            if len(ligne) != len(colonnes):
                raise ValueError(f"ligne {n} : {len(ligne)} champs au lieu de {len(colonnes)}")
            lignes.append(ligne)
    if not lignes:
        raise ValueError("fichier vide (aucune ligne de donnees)")
    return lignes


def deplacer(chemin, dossier):
    dossier.mkdir(parents=True, exist_ok=True)
    cible = dossier / (datetime.now().strftime("%Y%m%d_%H%M%S_") + chemin.name)
    shutil.move(str(chemin), str(cible))
    return cible


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("fichier")
    parser.add_argument("--panne", action="store_true", help="simule une panne apres le chargement du staging")
    args = parser.parse_args()
    chemin = Path(args.fichier).resolve()
    kind = type_fichier(chemin.name)
    colonnes = COL_VENTE if kind == "vente" else COL_ANNUL
    table = "staging.stg_vente" if kind == "vente" else "staging.stg_vente_annulation"
    job = "incr_fichier_vente" if kind == "vente" else "incr_fichier_annulation"

    import psycopg2
    from dotenv import load_dotenv
    load_dotenv(RACINE / "config" / ".env")
    conn = psycopg2.connect(host=os.getenv("PG_HOST", "localhost"), port=os.getenv("PG_PORT", "5432"),
                            user=os.getenv("PG_USER", "postgres"), password=os.getenv("PG_PASSWORD"),
                            dbname=os.getenv("PG_DWH_DB", "dwh_elevage"))
    cur = conn.cursor()
    cur.execute("SELECT nextval('audit.seq_batch_id')")
    batch = cur.fetchone()[0]
    cur.execute("INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut, message_erreur) "
                "VALUES (%s, %s, 'vente', 'DEPOT_FICHIER', 'INCREMENTAL', 'EN_COURS', %s)", (batch, job, chemin.name))
    conn.commit()                                              # le journal survit a un echec
    try:
        lignes = valider(chemin, colonnes)
        tampon = io.StringIO()
        ecrivain = csv.writer(tampon, lineterminator="\n")
        for ligne in lignes:
            ecrivain.writerow(ligne + [batch])
        tampon.seek(0)
        cur.execute(f"TRUNCATE {table}")
        cur.copy_expert(f"COPY {table} ({', '.join(colonnes)}, batch_id) FROM STDIN WITH (FORMAT csv)", tampon)
        if args.panne:
            raise RuntimeError("panne simulee apres le chargement du staging")
        if kind == "vente":
            cur.execute("SELECT count(*) FROM audit.controler_qualite(%s)", (batch,))
            cur.execute("SELECT dwh.charger_fait_vente(%s)", (batch,))
            charge = cur.fetchone()[0]
            cur.execute("SELECT audit.ecrire_filigrane('vente', %s, %s)", (max(l[-1] for l in lignes), batch))
        else:
            cur.execute("SELECT dwh.appliquer_annulations_vente(%s)", (batch,))
            charge = cur.fetchone()[0]
        cur.execute("SELECT count(*) FROM audit.etl_reject WHERE batch_id = %s AND source = 'vente' AND action = 'REJET'", (batch,))
        rejets = cur.fetchone()[0] if kind == "vente" else 0
        cur.execute("UPDATE audit.etl_run_log SET fin = now(), statut = 'SUCCES', lignes_lues = %s, lignes_chargees = %s, "
                    "lignes_rejetees = %s, message_erreur = NULL WHERE batch_id = %s AND nom_job = %s",
                    (len(lignes), charge, rejets, batch, job))
        conn.commit()
        archive = deplacer(chemin, RACINE / "data" / "archive")
        print(f"[lot {batch}] {chemin.name} : {len(lignes)} lignes lues, {charge} "
              f"{'ecrites dans le fait' if kind == 'vente' else 'ventes annulees'}, {rejets} rejetees -> archive {archive.name}")
        return 0
    except Exception as e:                                     # noqa: BLE001 - tout incident doit etre journalise et annule
        conn.rollback()
        cur.execute("UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = %s "
                    "WHERE batch_id = %s AND nom_job = %s", (str(e)[:900], batch, job))
        conn.commit()
        quarantaine = deplacer(chemin, RACINE / "data" / "quarantaine")
        print(f"[lot {batch}] ECHEC : {e}\n  fichier place en quarantaine : {quarantaine.name}", file=sys.stderr)
        return 1
    finally:
        conn.close()


if __name__ == "__main__":
    sys.exit(main())
