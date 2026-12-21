# Plan de démonstration et preuves pour la soutenance

Ce document dit **quoi montrer, avec quelle commande, et ce qu'on doit lire à l'écran** pour prouver chaque exigence du cahier des charges. Tous les chiffres ci-dessous sont ceux que nous avons déjà **validés** sur tes données.

## 0. Avant de commencer (10 minutes avant)

- [ ] PostgreSQL et MySQL (WAMP) démarrés ; Power BI ouvert sur `Elevage_BI.pbix`, **actualisé** ; un terminal PowerShell ouvert dans le dossier du projet
- [ ] les trois tâches planifiées sont « Prêt » : `schtasks /Query /TN "Elevage_Surveillance_Depot"`, `schtasks /Query /TN "Elevage_Chargement_Quotidien"`, `schtasks /Query /TN "Elevage_Calcul_ML_NLP"`
- [ ] **note l'état de départ** :

```powershell
psql -U postgres -h localhost -d dwh_elevage -c "SELECT count(*) FILTER (WHERE NOT est_supprime) AS ventes_actives, count(*) FILTER (WHERE est_supprime) AS annulees FROM dwh.fact_vente_prix;"
```

- [ ] prépare le **fichier de démonstration** (10 nouvelles transactions, identifiants neufs). Pour une deuxième répétition, change `DEMO` en `DEMO2` pour que les identifiants soient encore neufs :

```powershell
$src = (Get-ChildItem data\archive\*_vente_J3_corrige.csv | Select-Object -First 1).FullName
(Get-Content $src -Encoding UTF8) -replace 'TRX-J3-','TRX-DEMO-' | Set-Content data\inbox_demo\vente_DEMO.csv -Encoding UTF8
```

- [ ] **plan B** : captures d'écran de chaque preuve et vidéo de secours (§5)

## 1. Prouver le chargement incrémental (4 preuves)

### Preuve 1 · L'équation « chargement initial + incréments = chargement complet »

```powershell
psql -U postgres -h localhost -d dwh_elevage -c "SELECT batch_id, mode_chargement, statut, lignes_lues, lignes_chargees, lignes_rejetees FROM bi.v_historique_chargements WHERE nom_job = 'j_inc_vaccination' ORDER BY run_id;"
psql -U postgres -h localhost -d dwh_elevage -c "SELECT valeur AS filigrane FROM audit.etl_watermark WHERE source = 'vaccination';"
psql -U postgres -h localhost -d dwh_elevage -c "SELECT count(*) AS vaccinations_dans_le_fait FROM dwh.fact_vaccination;"
```

| Ce que tu lis | Ce que ça prouve |
|---|---|
| trois lots `INCREMENTAL` / `SUCCES` : **143 113**, **4 086**, **4 214** lignes lues (somme **151 413**, le total de la source) | chaque incrément ne lit que sa fenêtre sur `updated_at` |
| rejets **281 + 10 + 11 = 302** | la qualité s'applique à chaque lot |
| filigrane **2025-12-31 23:55:59** | le prochain lot reprendra après cette date |
| **151 111** dans le fait = 151 413 − 302 | résultat **identique** à un chargement complet |

### Preuve 2 · Déclenchement automatique, en direct

```powershell
Copy-Item data\inbox_demo\vente_DEMO.csv data\inbox\
# attendre au plus une minute (la tâche « Elevage_Surveillance_Depot » passe chaque minute)
psql -U postgres -h localhost -d dwh_elevage -c "SELECT run_id, nom_job, declencheur, statut, lignes_lues, lignes_chargees FROM bi.v_historique_chargements ORDER BY run_id DESC LIMIT 3;"
psql -U postgres -h localhost -d dwh_elevage -c "SELECT count(*) FILTER (WHERE NOT est_supprime) AS ventes_actives FROM dwh.fact_vente_prix;"
```

| Avant | Après |
|---|---|
| le fichier est dans `data\inbox` | il **a disparu** : archivé dans `data\archive` |
| `ventes_actives` = valeur notée au §0 | **+ 10** |
| dernière ligne du journal ancienne | une nouvelle ligne `incr_fichier_vente`, **`DEPOT_FICHIER`**, **`SUCCES`**, 10 lues, 10 chargées |

Dans Power BI, **Accueil → Actualiser** : la carte **« Dernier chargement »** affiche la nouvelle heure. *Astuce : pour ne pas attendre, `schtasks /Run /TN "Elevage_Surveillance_Depot"`.*

### Preuve 3 · Panne et reprise

```powershell
Copy-Item data\inbox_demo\vente_J3_corrompu.csv data\inbox\
python generators/18_charger_fichier.py data\inbox\vente_J3_corrompu.csv
```

Tu lis `ECHEC : en-tete invalide ...` et `fichier place en quarantaine`. Le nombre de ventes **n'a pas bougé**. Pour la panne **en cours** de chargement : `python generators/18_charger_fichier.py data\inbox\<fichier>.csv --panne` répond `panne simulee`, et **rien n'est chargé** (transaction atomique). La **reprise** consiste à redéposer le fichier corrigé : `SUCCES`.

### Preuve 4 · Historique (SCD2) et suppression logique

```powershell
psql -U postgres -h localhost -d dwh_elevage -c "SELECT id_exploitation, proprietaire, date_debut, date_fin, est_courant FROM dwh.dim_exploitation WHERE id_exploitation = 'EXP-0024' ORDER BY date_debut;"
psql -U postgres -h localhost -d dwh_elevage -c "SELECT id_transaction FROM dwh.fact_vente_prix WHERE est_supprime ORDER BY 1;"
```

Deux versions pour `EXP-0024` (la première fermée au **2025-06-30**, la seconde ouverte au **2025-07-01**), avec **226** ventes rattachées à l'ancienne et **45** à la nouvelle. Trois ventes annulées (`TRX-006314` à `316`) : **marquées, jamais effacées**.

### Preuve 5 · Le chargement planifié

`schtasks /Run /TN "Elevage_Chargement_Quotidien"`, puis le journal : une ligne **`chargement_planifie`**, **`PLANIFICATION`**, **`SUCCES`**, avec le nombre de lignes écrites dans les faits.

## 2. Prouver le ML et le NLP (5 fonctionnalités)

Dans le document : « écrits dans l'entrepôt par une **tâche ETL planifiée** […] affichés **avec leurs métriques d'évaluation** ». Montre donc pour chacune : la **page** du rapport, la **métrique**, la **preuve SQL**, et dis **la limite**.

| Fonction | Page | Ce que tu montres | Métriques validées | Limite à dire |
|---|---|---|---|---|
| **ML 1** risque sanitaire | 3 | les 10 exploitations les plus à risque en janvier 2026, avec leurs **facteurs en clair** | AUC test **0,807** (référence naïve 0,664) ; calibration **−0,005** ; étiquettes mélangées **0,45** (pas de fuite) | le risque est surtout **structurel** : région et taille donnent 0,779 seuls, les variables dynamiques n'ajoutent que **+0,03** |
| **ML 2** prix et volumes | 4 | courbe réel / prévu 2026, **intervalle à 90 %**, pic de la **Tabaski** en mai (ovins 2 605 contre 1 918 en janvier) | erreur à 1 mois : prix **0,47 %**, volumes **32,9 %** (meilleure référence 45,5 %) ; couverture de l'intervalle **83 %** et **92,5 %** | les prix sont **simulés** : une erreur de 0,47 % n'est pas une performance réelle |
| **ML 3** anomalies GPS | 5 | les jours d'anomalie par type | précision **1,00**, rappel **0,955** (42 sur 42 épisodes observables) ; Isolation Forest F1 **0,26** contre **0,977** pour les règles | les 2 épisodes « manqués » sont indétectables (le collier s'était déjà arrêté) ; **31 fausses alertes** supprimées en croisant les **mouvements de transhumance** |
| **NLP 1** symptômes | 3 | les symptômes les plus relevés ; un compte rendu avec sa **négation** (« Absence d'avortements ») | F1 symptômes **1,0000**, négations **1,0000** ; bruit à 3 % : **0,92** | lexique **réglé sur ce corpus** : le 1,0000 est une borne haute. Progression : 0,973 → 0,986 → 0,9998 → 1,0000, chaque pas expliqué |
| **NLP 2** résumés | 3 | un résumé par région et semestre (18 au total) | chaque nombre est **recalculable** (Adamaoua, S1 2023 : 124 interventions) | gabarits sur chiffres calculés : aucune « invention » possible, mais un style uniforme |

**Preuves SQL à garder prêtes :**

```powershell
psql -U postgres -h localhost -d dwh_elevage -c "SELECT modele, metrique, valeur FROM bi.v_ml_metriques ORDER BY 1, 2;"
psql -U postgres -h localhost -d dwh_elevage -c "SELECT run_id, nom_job, declencheur, statut, lignes_chargees FROM bi.v_historique_chargements WHERE nom_job IN ('calcul_ml_nlp','chargement_planifie') ORDER BY run_id DESC LIMIT 4;"
```

**Preuve de reproductibilité** : lance deux fois `python generators/23_nlp_comptes_rendus.py --batch 99 | Select-String "classifieur"` : les deux exécutions affichent **0.9916** et **0.9635**. **Preuve d'évaluation honnête** : les étiquettes de référence (`gold_comptes_rendus.csv`, `gps_anomalies_verite.csv`, `defauts_*.csv`) ne servent **qu'à évaluer**, jamais à entraîner ni à charger.

## 3. Chronologie de 12 minutes

| Minute | Contenu | Support |
|---|---|---|
| 0:00 | le projet en une image, ses dix composants | diagramme, page 1 (étoile) |
| 1:30 | le modèle de l'entrepôt | diagramme, page 2 (constellation) |
| 2:30 | qualité : 29 règles évaluées contre 1 667 défauts injectés | `bi.v_evaluation_qualite` |
| 3:30 | **incrémental** : équation (preuve 1), dépôt de fichier en direct (preuve 2), `Dernier chargement` | terminal + Power BI |
| 6:30 | panne et reprise (preuve 3) | terminal |
| 8:00 | historique SCD2 et suppression logique (preuve 4) | terminal |
| 9:00 | **ML et NLP** : une minute par page (3, 4, 5), avec les métriques | Power BI |
| 11:30 | limites assumées et conclusion | diapositive |

## 4. Questions probables

| Question | Réponse courte |
|---|---|
| Pourquoi 0,47 % d'erreur sur les prix ? | Les prix sont simulés avec une structure régulière (tendance, saison, Tabaski). Le modèle la reproduit ; en réel, l'erreur serait plus élevée |
| Pourquoi 100 % au NLP ? | Le lexique a été mis au point sur ce corpus. Le test de bruit (0,92) donne une meilleure idée de la robustesse ; en réel, un vétérinaire validerait le lexique |
| Comment évitez-vous la fuite d'information ? | Découpage **temporel**, seuil calculé sur l'entraînement, variables décalées d'au moins un mois, test des étiquettes mélangées (0,45) |
| Qu'est-ce qu'un chargement idempotent ? | Relancer ne duplique rien : `charger_tous_les_faits` deux fois de suite donne les mêmes volumes |
| Que se passe-t-il si une panne survient en plein chargement ? | La transaction est annulée : aucune ligne partielle. Le journal reçoit `ECHEC` avec le message ; le fichier part en quarantaine |
| Que veut dire « Inconnu » dans la région ? | Des faits sans lieu identifié : on les garde et on le dit, plutôt que de les masquer |
| Pourquoi une constellation et non une étoile ? | 13 faits de grains différents partagent les mêmes dimensions (date, lieu, espèce, exploitation) |

## 5. Plan B si la démonstration en direct échoue

Enregistre **à l'avance** (vidéo d'écran, 3 minutes) : le dépôt d'un fichier et la ligne `DEPOT_FICHIER` qui apparaît, la panne et la reprise, l'équation de l'incrémental. Conserve aussi des **captures** de chaque page du rapport et des requêtes de ce document. Si Talend ou le planificateur ne répond pas, montre la **vidéo** et les **tables d'audit** : les preuves sont dans la base, pas dans l'outil.
