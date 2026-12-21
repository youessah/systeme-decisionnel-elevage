"""NLP 1 : extraction d'informations dans les comptes rendus des veterinaires (symptomes, negations, maladie).

Methode 1 (regles, retenue pour l'extraction) :
    1. normalisation du texte (minuscules, accents retires, apostrophes unifiees, EXPANSION DES ABREVIATIONS cliniques :
       T° anx TTT expl. susp. prod. diff. ; temperatures ramenees a « temperature elevee »)
    2. decoupage en phrases
    2b. correction orthographique : un mot a une faute de frappe d'un terme clinique est ramene a ce terme
    3. reperage des maladies (sigle ou nom), masquees ensuite pour que « fievre aphteuse » ne soit pas lu comme le symptome « fievre » ;
       reperage des symptomes par un lexique veterinaire (terme canonique + synonymes et formes flechies)
    4. NEGATION par portee : un symptome est « nie » si une marque de negation (pas de, absence de, aucun signe de, sans, ni)
       le precede dans la meme phrase, sans mot de rupture (mais, cependant, sauf), ou si « non observe » le suit
    5. reperage de la maladie par son sigle ou son nom
Methode 2 (appris, pour comparaison et pour les comptes rendus sans diagnostic explicite) : TF-IDF + regression logistique qui
    predit la maladie a partir du texte.
Evaluation : contre gold_comptes_rendus.csv (symptomes reels, symptomes nies, maladie reelle). Les etiquettes ne servent QU'A l'evaluation.
Limite a retenir : le lexique est ecrit par l'auteur, qui connait le vocabulaire du jeu de donnees. Les scores sont donc une borne
    haute ; en exploitation reelle, le lexique serait valide par un veterinaire. Un test de robustesse (fautes de frappe) mesure la fragilite.

Usage :  python generators/23_nlp_comptes_rendus.py --batch 70 [--sans-ecriture]
"""
import argparse
import os
import re
import sys
import unicodedata

import numpy as np
import pandas as pd
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import accuracy_score, f1_score
from sklearn.model_selection import train_test_split

from common import RACINE, charger_cfg, dossier_verite

VERSION = "nlp_v1"
# symptome canonique -> motifs (sur le texte normalise : minuscules, sans accents). Les termes les plus specifiques d'abord.
LEXIQUE = [
    ("œdème de la tête", [r"oedeme de la tete", r"tete gonflee"]),
    ("crête cyanosée", [r"crete (?:cyanosee|bleutee)"]),
    ("plumes ébouriffées", [r"plumes? ebouriffees?", r"plumage herisse"]),
    ("mortalité brutale", [r"mortalite brutale", r"morts? subites?", r"forte mortalite"]),
    ("baisse de ponte", [r"baisse de ponte", r"chute de ponte", r"ponte en diminution"]),
    ("baisse de lait", [r"baisse de la production laitiere", r"chute de la production de lait", r"moins de lait", r"baisse de lait"]),
    ("lésions podales", [r"lesions? (?:podales?|entre les onglons)", r"plaies? aux pieds"]),
    ("érosions buccales", [r"erosions? buccales?", r"lesions? dans la bouche", r"ulceres? buccaux"]),
    ("nodules cutanés", [r"nodules? cutanes?", r"nodules? sur la peau", r"lesions? nodulaires?"]),
    ("rétention placentaire", [r"retention placentaire", r"non-?delivrance"]),
    ("ganglions", [r"ganglions? (?:hypertrophies?|gonfles?)", r"gonflement des ganglions"]),
    ("fièvre", [r"fievre", r"hyperthermie", r"temperature elevee", r"etat febrile"]),
    ("salivation", [r"salivation", r"bave"]),
    ("aphtes", [r"aphtes?\b", r"lesions? aphteuses?", r"vesicules? (?:sur|dans) la (?:langue|bouche)"]),
    ("boiterie", [r"boiteri\w*", r"claudication", r"qui boitent"]),
    ("anorexie", [r"anorexie", r"refus de s'?alimenter", r"perte d'?appetit"]),
    ("toux", [r"\btoux\b", r"quintes? de toux"]),
    ("dyspnée", [r"dyspnee", r"difficultes? respiratoires?", r"respiration difficile"]),
    ("jetage", [r"jetage", r"ecoulement nasal"]),
    ("amaigrissement", [r"amaigrissement", r"perte de poids", r"animaux maigres"]),
    ("diarrhée", [r"diarrhees?", r"selles liquides"]),
    ("abattement", [r"abattement", r"prostration", r"animaux abattus"]),
    ("avortement", [r"avortements?", r"qui avortent", r"mises? bas prematurees?"]),
    ("œdème", [r"oedemes? des membres", r"gonflement des pattes", r"\boedemes?\b"]),
    ("anémie", [r"anemie", r"muqueuses? pales?", r"paleur des muqueuses"]),
    ("orchite", [r"orchite", r"testicules? enfles?"]),
    ("arthrite", [r"arthrite", r"articulations? gonflees?"]),
    ("torticolis", [r"torticolis", r"cou tordu"]),
    ("paralysie", [r"paralysie", r"incoordination motrice"]),
    ("éternuements", [r"eternuements?", r"qui eternuent"]),
    ("râles", [r"rales? trach\w+", r"bruits? respiratoires?"]),
]
MALADIES = {
    "FA": [r"\bfa\b", r"fievre aphteuse"], "PPCB": [r"\bppcb\b", r"peripneumonie contagieuse bovine"],
    "PPR": [r"\bppr\b", r"peste des petits ruminants"], "DNC": [r"\bdnc\b", r"dermatose nodulaire contagieuse"],
    "TRYP": [r"\btryp\b", r"trypanosomose"], "BRU": [r"\bbru\b", r"brucellose"], "NEW": [r"\bnew\b", r"newcastle"],
    "BIA": [r"\bbia\b", r"bronchite infectieuse"], "IAHP": [r"\biahp\b", r"influenza aviaire", r"grippe aviaire"],
}
# une marque terminee par une apostrophe (« absence d'avortements ») n'est pas suivie d'une espace : elle est traitee a part
ABREVIATIONS = [(r"\bt°", "temperature "), (r"\banx\b", "animaux"), (r"\bttt\b", "traitement"), (r"\bexpl\.", "exploitation"),
                (r"\bsusp\.", "suspicion"), (r"\bprod\.", "production"), (r"\bdiff\.", "difficultes"), (r"\breco :", "recommande :")]
NEG_AVANT = re.compile(r"\b(?:(?:pas d|absence d|aucun signe d|aucune? signe d)'|(?:pas de|absence de|aucun signe de|aucune?|sans|ni)\s)")
NEG_APRES = re.compile(r"\bnon (?:observe|constate)e?s?\b|\babsent(?:e)?s?\b")
RUPTURE = re.compile(r"\b(?:mais|cependant|sauf|toutefois)\b")


def normaliser(texte):
    """Minuscules, accents retires, apostrophes unifiees, temperatures et espaces normalises."""
    t = unicodedata.normalize("NFKD", str(texte).replace("’", "'").replace("œ", "oe").replace("Œ", "oe"))
    t = "".join(c for c in t if not unicodedata.combining(c)).lower()
    for abreviation, forme in ABREVIATIONS:                         # expansion des abreviations cliniques courantes
        t = re.sub(abreviation, forme, t)
    t = re.sub(r"temperature\s*\(?\s*\d+[.,]?\d*\s*°?c(?:\s*\))?", "temperature elevee", t)   # « T° 40,3°C » = temperature elevee
    return re.sub(r"\s+", " ", t).strip()


def _mots_cliniques():
    morceaux = [p for _, motifs in LEXIQUE for p in motifs] + [p for motifs in MALADIES.values() for p in motifs]
    mots = {m for p in morceaux for m in re.findall(r"[a-z]{6,}", re.sub(r"\\[a-zA-Z]", " ", p))}
    mots |= {m[:-1] for m in mots if m.endswith("s") and len(m) > 6}            # « diarrhees? » donne aussi « diarrhee »
    mots |= {"absence", "observe", "observes", "constate", "constates", "absent", "absente", "absents", "absentes"}   # negation
    return sorted(mots)


VOCABULAIRE = _mots_cliniques()
_VOCAB_SET = set(VOCABULAIRE)
_CORRECTIONS = {}


def distance_un(a, b):
    """Vrai si a et b different d'exactement une edition (insertion, suppression, substitution) ou d'une inversion de 2 lettres."""
    if a == b or abs(len(a) - len(b)) > 1:
        return False
    if len(a) == len(b):
        ecarts = [i for i in range(len(a)) if a[i] != b[i]]
        return len(ecarts) == 1 or (len(ecarts) == 2 and ecarts[1] == ecarts[0] + 1 and a[ecarts[0]] == b[ecarts[1]] and a[ecarts[1]] == b[ecarts[0]])
    court, long_ = (a, b) if len(a) < len(b) else (b, a)
    i = 0
    while i < len(court) and court[i] == long_[i]:
        i += 1
    return court[i:] == long_[i + 1:]


def corriger_orthographe(t):
    """Ramene a un terme clinique connu tout mot de 6 lettres ou plus qui en est a une faute de frappe."""
    def corr(m):
        mot = m.group(0)
        if len(mot) < 6 or mot in _VOCAB_SET:
            return mot
        if mot not in _CORRECTIONS:
            _CORRECTIONS[mot] = next((v for v in VOCABULAIRE if distance_un(mot, v)), mot)
        return _CORRECTIONS[mot]
    return re.sub(r"[a-z]+", corr, t)


def phrases(t):
    return [p.strip() for p in re.split(r"[.;]\s+|\.$", t) if p.strip()]


def extraire(texte):
    """Renvoie (liste de (symptome, est_nie, phrase), liste de codes de maladie)."""
    symptomes, maladies = [], []
    for ph in phrases(corriger_orthographe(normaliser(texte))):
        masque, trouves = ph, []
        for code, motifs in MALADIES.items():                           # 1) maladies : repérées puis masquées
            for m in re.finditer("|".join(motifs), masque):
                if code not in maladies:
                    maladies.append(code)
                masque = masque[:m.start()] + "#" * (m.end() - m.start()) + masque[m.end():]
        for canon, motifs in LEXIQUE:                                   # specifique d'abord ; on masque ce qui est deja reconnu
            for m in re.finditer("|".join(motifs), masque):
                trouves.append((canon, m.start(), m.end()))
                masque = masque[:m.start()] + "#" * (m.end() - m.start()) + masque[m.end():]
        for canon, debut, fin in sorted(trouves, key=lambda x: x[1]):
            avant = [c for c in NEG_AVANT.finditer(ph) if c.end() <= debut and not RUPTURE.search(ph[c.end():debut])]
            apres = [c for c in NEG_APRES.finditer(ph) if c.start() >= fin and not RUPTURE.search(ph[fin:c.start()])]
            symptomes.append((canon, bool(avant or apres), ph))
    return symptomes, maladies


def bruiter(texte, taux, graine):
    """Supprime au hasard des lettres (fautes de frappe) pour mesurer la fragilite de l'extracteur."""
    rng = np.random.default_rng(graine)
    return "".join(c for c in texte if not (c.isalpha() and rng.random() < taux))


def jeux(liste):
    return {s for s in str(liste).split("; ") if s and s != "nan"}


def prf(tp, fp, fn):
    p = tp / (tp + fp) if tp + fp else 0.0
    r = tp / (tp + fn) if tp + fn else 0.0
    return p, r, (2 * p * r / (p + r) if p + r else 0.0)


def evaluer(df, extraits):
    """df : gold (symptomes_reels, symptomes_nies, maladie_reelle) ; extraits : liste de (symptomes, maladies) alignee sur df."""
    tp = fp = fn = tpn = fpn = fnn = 0
    echecs_negation = 0
    bonnes_maladies = 0
    for (_, g), (sy, mal) in zip(df.iterrows(), extraits):
        presents = {s for s, nie, _ in sy if not nie}
        nies = {s for s, nie, _ in sy if nie}
        vrais, vrais_nies = jeux(g["symptomes_reels"]), jeux(g["symptomes_nies"])
        tp, fp, fn = tp + len(presents & vrais), fp + len(presents - vrais), fn + len(vrais - presents)
        tpn, fpn, fnn = tpn + len(nies & vrais_nies), fpn + len(nies - vrais_nies), fnn + len(vrais_nies - nies)
        echecs_negation += len(presents & vrais_nies)
        reel = str(g["maladie_reelle"]).split("_")[-1] if str(g["maladie_reelle"]) not in ("nan", "", "None") else None
        bonnes_maladies += (mal[0] if mal else None) == reel
    p, r, f = prf(tp, fp, fn)
    pn, rn, fn_ = prf(tpn, fpn, fnn)
    return {"precision_symptomes": p, "rappel_symptomes": r, "f1_symptomes": f,
            "precision_negations": pn, "rappel_negations": rn, "f1_negations": fn_,
            "symptomes_nies_pris_pour_presents": float(echecs_negation), "exactitude_maladie_regles": bonnes_maladies / len(df)}


def classifieur(df):
    """TF-IDF + regression logistique : maladie predite d'apres le texte. Renvoie (modele, vectoriseur, metriques, indices de test)."""
    y = df["maladie_reelle"].astype(str).str.split("_").str[-1].replace({"nan": "AUCUNE", "None": "AUCUNE", "": "AUCUNE"})
    X = df["compte_rendu"].map(normaliser)
    X_ent, X_test, y_ent, y_test = train_test_split(X, y, test_size=0.3, random_state=42, stratify=y)
    vec = TfidfVectorizer(ngram_range=(1, 2), min_df=2, sublinear_tf=True)
    modele = LogisticRegression(max_iter=2000).fit(vec.fit_transform(X_ent), y_ent)
    pred = modele.predict(vec.transform(X_test))
    return modele, vec, {"exactitude_maladie_classifieur": accuracy_score(y_test, pred),
                         "f1_macro_maladie_classifieur": f1_score(y_test, pred, average="macro")}, X_test.index


def ecrire(conn, lignes, metriques, batch):
    from psycopg2.extras import execute_values
    cur = conn.cursor()
    cur.execute("DELETE FROM ml.nlp_extractions_veto WHERE version_modele = %s", (VERSION,))
    execute_values(cur, "INSERT INTO ml.nlp_extractions_veto (id_intervention, type_entite, entite, est_nie, texte_source, methode, "
                        "version_modele, batch_id) VALUES %s", [l + (VERSION, batch) for l in lignes])
    execute_values(cur, "INSERT INTO ml.ml_metrique (modele, version_modele, metrique, valeur, jeu_evaluation, batch_id) VALUES %s",
                   [("nlp_extraction_veto", VERSION, k, round(float(v), 4), "gold_comptes_rendus", batch) for k, v in metriques.items()])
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
    cur.execute("SELECT id_intervention, compte_rendu FROM dwh.fact_intervention_veto "
                "WHERE NOT est_supprime AND compte_rendu IS NOT NULL AND btrim(compte_rendu) <> '' ORDER BY id_intervention")
    textes = pd.DataFrame(cur.fetchall(), columns=["id_intervention", "compte_rendu"])
    gold = pd.read_csv(dossier_verite(charger_cfg()) / "gold_comptes_rendus.csv", dtype=str, keep_default_na=False)
    df = textes.merge(gold.drop(columns=["compte_rendu"]), on="id_intervention").reset_index(drop=True)
    print(f"{len(textes)} comptes rendus dans l'entrepot ; {len(df)} avec etiquettes de reference")
    extraits = [extraire(t) for t in df["compte_rendu"]]
    metriques = evaluer(df, extraits)
    bruites = [extraire(bruiter(t, 0.03, i)) for i, t in enumerate(df["compte_rendu"])]
    metriques["f1_symptomes_texte_bruite_3pct"] = evaluer(df, bruites)["f1_symptomes"]
    modele, vec, m_clf, idx_test = classifieur(df)
    metriques.update(m_clf)
    sous = df.loc[idx_test]
    metriques["exactitude_maladie_regles_meme_test"] = evaluer(sous, [extraits[i] for i in idx_test])["exactitude_maladie_regles"]
    print("\nEVALUATION CONTRE LES ETIQUETTES DE REFERENCE")
    for k, v in metriques.items():
        print(f"  {k:42s} {v:8.4f}")
    # lignes ecrites : symptomes (dedoublonnes) et maladie (regles, sinon classifieur)
    lignes = []
    pred = dict(zip(df.index, modele.predict(vec.transform(df["compte_rendu"].map(normaliser)))))
    for i, (r, (sy, mal)) in enumerate(zip(df.itertuples(), extraits)):
        vus = set()
        for s, nie, ph in sy:
            if (s) not in vus:
                vus.add(s)
                lignes.append((r.id_intervention, "symptome", s, bool(nie), ph[:300], "regles_lexique_negation"))
        if mal:
            lignes.append((r.id_intervention, "maladie", mal[0], False, None, "regles_lexique_negation"))
        elif pred[i] != "AUCUNE":
            lignes.append((r.id_intervention, "maladie", pred[i], False, None, "classifieur_tfidf"))
    n_nie = sum(1 for l in lignes if l[1] == "symptome" and l[3])
    print(f"\nExtractions : {sum(1 for l in lignes if l[1] == 'symptome')} symptomes ({n_nie} nies), "
          f"{sum(1 for l in lignes if l[1] == 'maladie')} maladies")
    print("\nEXEMPLES D'ERREURS (symptomes rates ou en trop)")
    vus = 0
    for (_, g), (sy, _m) in zip(df.iterrows(), extraits):
        presents = {x for x, nie, _ in sy if not nie}
        rates, trop = jeux(g["symptomes_reels"]) - presents, presents - jeux(g["symptomes_reels"])
        if (rates or trop) and vus < 6:
            vus += 1
            print(f"  rates={sorted(rates)} en_trop={sorted(trop)}\n    {g['compte_rendu'][:230]}")
    exemple = df.iloc[0]
    print("\nEXEMPLE\n ", exemple["compte_rendu"][:300], "\n ", [(s, 'NIE' if n else 'present') for s, n, _ in extraits[0][0]], extraits[0][1])
    if not args.sans_ecriture:
        print(f"\nEcrit dans ml.nlp_extractions_veto : {ecrire(conn, lignes, metriques, args.batch)} lignes + {len(metriques)} metriques")
    conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
