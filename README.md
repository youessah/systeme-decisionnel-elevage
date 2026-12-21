# Système décisionnel : élevage, santé animale et marchés

Projet de fin de module **BC05 (RNCP39765 — Projet 11)**.  
Chaîne décisionnelle complète pour un réseau d'éleveurs camerounais : **15 sources** (7 formats, > 1 M de lignes), **ETL Talend**, **entrepôt en constellation PostgreSQL**, **3 modèles ML + 2 modèles NLP** et **tableau de bord Power BI** (6 pages, 25 indicateurs).

## Périmètre
- **Régions** : Adamaoua (Vina, Mbéré), Extrême-Nord (Diamaré, Mayo-Tsanaga), Ouest (Mifi, Menoua)
- **Espèces** : bovins, ovins, caprins, volailles
- **Période simulée** : 2023 à 2025 (données réseau synthétiques + sources publiques FAOSTAT, WOAH WAHIS, NDVI, Open-Meteo, taux de change)

## Prérequis
- **Python 3.11+**
- **PostgreSQL** (base `dwh_elevage`) & **MySQL** (ex. WAMP, source `src_vaccinations`)
- **Power BI Desktop** (pour ouvrir `bi/Elevage_BI.pbix`)
- **Talend Open Studio** (pour importer les jobs ETL)

## Installation rapide (Quickstart)
```powershell
# 1. Créer et activer l'environnement virtuel
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt

# 2. Configurer les accès bases de données
Copy-Item config\.env.example config\.env
# Éditer config\.env avec vos identifiants PostgreSQL / MySQL

# 3. Vérifier les connexions
pytest tests/test_connexions.py
```

## Structure du projet
- `config/` : variables d'environnement (`.env`) et paramètres (`params.yaml`)
- `data/` : données brutes (`raw/`), générées (`generated/`), dépôt automatique (`inbox/`, `inbox_demo/`), `archive/` et `quarantaine/`
- `generators/` : génération des sources (`00_` à `18_`) et modèles ML/NLP (`20_` à `24_`)
- `sql/` : scripts DDL/DML de l'entrepôt (`00_` à `99_` : staging, dimensions SCD2, faits, audit, vues `bi.*`)
- `etl/talend/` : exports des jobs Talend
- `scripts/` : automatisation PowerShell (`chargement_quotidien.ps1`, `surveiller_inbox.ps1`, `calcul_ml_nlp.ps1`)
- `powerbi/` : thème Power BI (`theme_elevage.json`)
- `bi/` : rapport Power BI (`Elevage_BI.pbix`)
- `docs/` : dossier de conception (`.md` et `.docx`), catalogue des indicateurs et plan de démonstration (`11_plan_demonstration.md`)
- `tests/` : tests de connexion (`test_connexions.py`)
