# Guide de construction du rapport Power BI (version 2, avec la recette de chaque visuel)

Fichier : `powerbi/Elevage_BI.pbix`. Source : base `dwh_elevage`, schéma `bi` uniquement. Toute la logique est dans les vues SQL (`sql/50_vues_bi.sql`) et dans 30 mesures DAX : Power BI ne fait que des sommes, des `DIVIDE` et de la mise en page.

**Nommage.** Power BI nomme chaque table `bi nom_de_la_vue` (préfixe du schéma, un espace). Dans ce guide, un champ s'écrit `bi v_cheptel_mensuel[mois]` = table `bi v_cheptel_mensuel`, colonne `mois`. Les mesures vivent dans la table `_Mesures`.

---

## Lexique (à lire en premier)

| Mot | Ce que c'est |
|---|---|
| **Volet Données** | la liste à droite de l'écran : toutes les tables, leurs colonnes et les mesures |
| **Champ** | n'importe quelle ligne du volet Données : une **colonne** d'une table (icône de tableau ou ∑) ou une **mesure** (icône de calculatrice, dans `_Mesures`) |
| **Mesure** | un calcul (par exemple l'effectif du dernier mois). Dans ce guide, une mesure s'écrit entre crochets seuls : `[I01 Effectif cheptel]` |
| **Colonne** | une donnée brute d'une table. Dans ce guide : `bi v_cheptel_mensuel[mois]` = table `bi v_cheptel_mensuel`, colonne `mois` (déplie la table avec la flèche `>` pour la voir) |
| **Emplacement** | une case sous la grille d'icônes du volet **Visualisations** (*Axe X*, *Axe Y*, *Légende*, *Champs*, *Colonnes*...). On y **glisse** les champs |
| **Visuel** | un objet posé sur la page : carte, courbe, histogramme, tableau, segment... |
| **Volet Propriétés** | n'existe que dans la **vue Modèle** (3e icône à gauche) : il sert à régler le nom, la description et le **format** d'une mesure |

> **Erreur fréquente : ne coche jamais les cases du volet Données.** Cocher une case crée tout seul un visuel avec ce champ, et en cochant plusieurs on obtient un graphique illisible. Pour placer un champ dans un visuel, on le **glisse** vers un emplacement. Si cela t'arrive : sélectionne le visuel créé et appuie sur **Suppr**.

## 0. Comment construire un visuel (à relire une fois)

1. Clique sur une zone **vide** de la page (sinon tu modifies le visuel sélectionné).
2. Dans **Visualisations**, clique sur le type de visuel demandé (survole l'icône pour lire son nom).
3. Dans **Données**, **glisse** chaque champ vers l'emplacement indiqué dans la recette, sous la grille d'icônes de Visualisations. Les noms des emplacements changent selon le visuel :

| Visuel | Emplacements |
|---|---|
| **Carte** | *Champs* |
| **Courbes**, **Histogramme groupé / empilé** | *Axe X*, *Axe Y*, *Légende* |
| **Histogramme à barres** (horizontal) | *Axe Y* (les catégories), *Axe X* (la valeur), *Légende* |
| **Tableau** | *Colonnes* |
| **Matrice** | *Lignes*, *Colonnes*, *Valeurs* |
| **Anneau** | *Légende*, *Valeurs* |
| **Jauge** | *Valeur*, *Valeur minimale*, *Valeur maximale* |
| **Segment** (filtre) | *Champ* |

4. **Mettre en forme le visuel** (icône pinceau) : *Titre* (le texte), *Étiquettes de données* (activer), *Arrière-plan*.
5. **Un mois et pas une hiérarchie de dates** : dans l'emplacement *Axe X*, clique sur la **petite flèche à droite du champ** `mois` et choisis **`mois`** (le nom du champ), pas « Hiérarchie de dates ».
6. **Un filtre propre à un visuel** (Top 10, mois fixé) : sélectionne le visuel, volet **Filtres** → *Filtres sur ce visuel* → glisse le champ → choisis le type de filtre.
7. **Dupliquer** : `Ctrl+C` puis `Ctrl+V` sur un visuel déjà réglé, puis change seulement le champ.

---

## 1. Connexion (déjà faite)

*Obtenir les données → Base de données PostgreSQL* : `localhost:5432`, base `dwh_elevage`, mode **Importer**, identifiants de type *Base de données*. Si Power BI demande **Npgsql**, installe-le.

Tables nécessaires (29) : `bi d_mois`, `bi d_region`, `bi d_espece`, `bi v_cheptel_mensuel`, `bi v_cheptel_annuel`, `bi v_couverture_vaccinale_region`, `bi v_foyers_semestre`, `bi v_interventions_mensuelles`, `bi v_morbidite_mensuelle`, `bi v_rappels_vaccinaux_mensuels`, `bi v_production_mensuelle`, `bi v_vente_mensuelle`, `bi v_releve_prix_mensuel`, `bi v_abattage_mensuel`, `bi v_marge_mensuelle`, `bi v_alimentation_mensuelle`, `bi v_cout_alimentation_animal`, `bi v_environnement_mensuel`, `bi v_transhumance_mensuelle`, `bi v_ml_risque_sanitaire`, `bi v_prix_reel_et_prevu`, `bi v_ml_anomalies_gps`, `bi v_nlp_symptomes`, `bi v_nlp_resume_foyers`, `bi v_ml_metriques`, `bi v_dernier_chargement`, `bi v_historique_chargements`, `bi v_qualite_rejets`, `bi v_evaluation_qualite`.
**À supprimer du modèle** : `bi v_couverture_vaccinale` et `bi v_exploitation_lieu` (inutiles, elles créent des relations parasites).

Tables à créer : `_Mesures` (*Entrer des données*, une colonne, aucune valeur) et la table calculée (*Modélisation → Nouvelle table*) :

```dax
d_annee = DISTINCT ( SELECTCOLUMNS ( 'bi d_mois', "annee", 'bi d_mois'[annee] ) )
```

## 2. Modèle : les relations

Étapes : *Accueil → Gérer les relations* → **supprimer toutes** les relations détectées automatiquement → onglet **TMDL** → remplacer le texte par le contenu de `powerbi/relations.tmdl` → **Appliquer**. Le compteur doit afficher **Relations (53)**.

Règle : relation **plusieurs-à-un**, filtre dans **un seul sens**, de la dimension vers le fait. Il y a **4 dimensions** (`bi d_mois`, `bi d_region`, `bi d_espece`, `d_annee`) et **une relation entre dimensions** : `d_annee[annee]` → `bi d_mois[annee]`. C'est elle qui permet à **un seul segment Année** (sur `d_annee`) de filtrer à la fois les vues mensuelles et les vues annuelles.

| Table de faits | `bi d_mois[mois]` | `bi d_region[region]` | `bi d_espece[espece]` | `d_annee[annee]` |
|---|---|---|---|---|
| `bi v_cheptel_mensuel` | mois | region | espece | |
| `bi v_cheptel_annuel` | | region | espece | annee |
| `bi v_couverture_vaccinale_region` | mois | region | | |
| `bi v_production_mensuelle` | mois | region | | |
| `bi v_vente_mensuelle` | mois | region | espece | |
| `bi v_releve_prix_mensuel` | mois | region | espece | |
| `bi v_abattage_mensuel` | mois | region | espece | |
| `bi v_foyers_semestre` | | region | espece | annee |
| `bi v_interventions_mensuelles` | mois | region | espece | |
| `bi v_morbidite_mensuelle` | mois | region | espece | |
| `bi v_rappels_vaccinaux_mensuels` | mois | region | | |
| `bi v_marge_mensuelle` | mois | region | espece | |
| `bi v_alimentation_mensuelle` | mois | region | espece | |
| `bi v_cout_alimentation_animal` | mois | region | espece | |
| `bi v_environnement_mensuel` | mois | region | | |
| `bi v_transhumance_mensuelle` | mois | **region_origine** | espece | |
| `bi v_ml_risque_sanitaire` | mois | region | | |
| `bi v_prix_reel_et_prevu` | mois | | espece | |
| `bi v_nlp_symptomes` | mois | region | | |
| `bi v_nlp_resume_foyers` | | region | | |
| `bi v_ml_anomalies_gps` | | region | | |

Restent **sans relation** : `bi v_ml_metriques`, `bi v_dernier_chargement`, `bi v_historique_chargements`, `bi v_qualite_rejets`, `bi v_evaluation_qualite`.

## 3. Les 30 mesures

*Affichage des requêtes DAX* (icône « DAX », à gauche) → nouvelle requête → coller le contenu de `powerbi/mesures_dax.dax` → lien **« Mettre à jour le modèle : ajouter toutes les mesures »**. Le détail des formules est dans ce fichier ; chaque ligne porte le numéro de l'indicateur (`I01` à `I25`).

### Formats des mesures (à faire une fois)

Un format **ne change jamais la valeur**, seulement son affichage (séparateur de milliers, décimales, suffixe « % »). Sans lui, un effectif s'affiche `21997` et un taux `4.5123456`.

1. Clique sur l'icône **Modèle** (3e icône à gauche).
2. Dans le volet **Données**, déplie `_Mesures`.
3. Clique sur une mesure (ou **Ctrl+clic** sur plusieurs, pour les régler d'un coup) : le volet **Propriétés** s'affiche.
4. Fais défiler jusqu'à la section **Mise en forme**, choisis **Format → Personnalisé**, puis saisis la **chaîne de format** du tableau ci-dessous et valide par **Entrée**.

*Si « Personnalisé » n'existe pas dans ta version* : en vue **Rapport**, clique sur la mesure dans le volet Données, puis utilise l'onglet **Outils de mesure** du ruban : **Nombre entier** avec le séparateur de milliers pour les entiers, **Nombre décimal** avec une décimale pour les taux. **Ne choisis pas « Pourcentage »** : les mesures de taux sont déjà multipliées par 100 (il afficherait `450 %` au lieu de `4,5 %`) ; écris « % » dans le titre du visuel.

| Chaîne de format | Mesures |
|---|---|
| `#,0` | I01, I04, I08, I11, I14, I14b, I16, I17, I18, I19, I21, I25, Exploitations à risque élevé, Jours d'anomalie GPS |
| `#,0.0" %"` | I02, I03, I07, I09, I12, I15, I20 |
| `#,0.0` | I10, I13, I22, I24 |
| `0.000` | I23 |
| `dd/mm/yyyy hh:mm` | Dernier chargement |

---

## 4. Les pages, visuel par visuel

**Disposition type** (page de 1280 × 720) : **en haut** les trois segments et la carte « Dernier chargement » ; **sous eux** la ligne des cartes ; **au-dessous** les graphiques, deux par ligne. Ajoute un titre de page par *Insérer → Zone de texte*.

### Les segments (sur les pages 1 à 5)

Un **segment** (*slicer*) est le filtre en forme de liste ou de boutons. **Ce n'est pas un graphique** : dans la grille de Visualisations, c'est l'icône **« Segment »** (5e ligne, 3e icône ; survole-la, l'info-bulle doit dire « Segment »).

**Avant de créer le segment Année**, dis à Power BI de ne pas additionner les années : volet Données → table `d_annee` → colonne `annee` → onglet **Outils de colonne** → **Résumé → Ne pas résumer**. Fais de même pour la colonne `annee` des tables `bi d_mois`, `bi v_cheptel_annuel`, `bi v_foyers_semestre` et pour `semestre` de `bi d_mois`. (Sans cela, tu obtiens un histogramme « Somme de annee » au lieu d'une liste d'années.)

**Pas à pas pour un segment** : zone vide → icône **Segment** → **glisser** le champ vers l'emplacement **Champ** → *Mettre en forme le visuel → Visuel → Paramètres du segment → Style* (Mosaïque pour l'année, Liste pour les autres). **Pour l'année**, limite l'affichage à 2023-2026 : volet *Filtres* → *Filtres sur ce visuel* → glisser `annee` → *Filtrage avancé* → supérieur ou égal à 2023 **et** inférieur ou égal à 2026.

Crée-les sur la page 1, copie-colle-les sur les pages 2 à 5, puis **Affichage → Synchroniser les segments**, coche toutes les pages pour les trois.

| Segment | Type | Champ | Réglage |
|---|---|---|---|
| Année | Segment, style *Mosaïque* ou *Liste* | `d_annee[annee]` | sélection multiple |
| Région | Segment, style *Liste* | `bi d_region[region]` | sélection multiple |
| Espèce | Segment, style *Liste* | `bi d_espece[espece]` | sélection multiple |

Sur **toutes** les pages : une **Carte** « Dernier chargement » (champ `[Dernier chargement]`, tout en haut à droite).

### PAGE 1 · Synthèse

| N° | Visuel | Champs | Réglages |
|---|---|---|---|
| 1 | **Carte** | *Champs* : `[I01 Effectif cheptel]` | titre « Effectif du cheptel » |
| 2 | **Carte** | `[I02 Taux de mortalite %]` | titre « Taux de mortalité » |
| 3 | **Carte** | `[I03 Couverture vaccinale %]` | titre « Couverture vaccinale » |
| 4 | **Carte** | `[I04 Production laitiere (litres)]` | titre « Production laitière (litres) » |
| 5 | **Carte** | `[I05 Prix moyen au kilo (XAF)]` | titre « Prix moyen au kilo (XAF) » |
| 6 | **Graphique en courbes** | *Axe X* : `bi v_cheptel_mensuel[mois]` (choisir **mois**, étape 5 du §0) ; *Axe Y* : `[I01 Effectif cheptel]` | titre « Effectif par mois » |
| 7 | **Histogramme groupé** | *Axe X* : `bi v_production_mensuelle[mois]` ; *Axe Y* : `[I04 Production laitiere (litres)]` | titre « Production laitière par mois » |
| 8 | **Matrice** | *Lignes* : `bi d_region[region]` ; *Valeurs* : `[I01 Effectif cheptel]`, `[I02 Taux de mortalite %]`, `[I03 Couverture vaccinale %]`, `[I04 Production laitiere (litres)]`, `[I05 Prix moyen au kilo (XAF)]` | *Mettre en forme → Éléments de cellule → Couleur d'arrière-plan* sur I02 (échelle de couleurs) |

### PAGE 2 · Cheptel et production

| N° | Visuel | Champs | Réglages |
|---|---|---|---|
| 1 | **Histogramme à barres** | *Axe Y* : `bi v_cheptel_mensuel[espece]` ; *Axe X* : `[I06 Cheptel par espece]` | titre « Cheptel par espèce » |
| 2 | **Carte** | `[I07 Taux de croissance %]` | titre « Taux de croissance » |
| 3 | **Carte** | `[I09 Taux de reproduction %]` | titre « Taux de reproduction » |
| 4 | **Histogramme groupé** | *Axe X* : `bi v_cheptel_annuel[annee]` ; *Axe Y* : `[I08 Naissances par an]` ; *Légende* : `bi v_cheptel_annuel[espece]` | titre « Naissances par an » |
| 5 | **Histogramme à barres** | *Axe Y* : `bi v_abattage_mensuel[espece]` ; *Axe X* : `[I10 Poids moyen a l'abattage (kg)]` | titre « Poids moyen à l'abattage (kg) » |
| 6 | **Tableau** | *Colonnes* : `bi v_cheptel_annuel[annee]`, `[region]`, `[espece]`, `[effectif_fin_annee]`, `[naissances]`, `[deces]`, `[taux_mortalite_pct]`, `[taux_croissance_pct]`, `[taux_reproduction_pct]` | titre « Détail annuel » |

### PAGE 3 · Santé animale

| N° | Visuel | Champs | Réglages |
|---|---|---|---|
| 1 | **Histogramme à barres** | *Axe Y* : `bi v_foyers_semestre[maladie]` ; *Axe X* : `[I11 Foyers de maladies]` ; *Légende* : `bi v_foyers_semestre[origine]` | titre « Foyers par maladie (WAHIS et simulés) » |
| 2 | **Carte** | `[I12 Taux de morbidite mensuel %]` | |
| 3 | **Carte** | `[I13 Delai d'intervention (h)]` | |
| 4 | **Carte** | `[I14 Cout des traitements (XAF)]` | |
| 5 | **Carte** | `[I15 Taux de rappel vaccinal %]` | |
| 6 | **Histogramme à barres** | *Axe Y* : `bi d_region[region]` ; *Axe X* : `[I13 Delai d'intervention (h)]` | titre « Délai d'intervention par région » |
| 7 | **ML 1 · Tableau** | *Colonnes* : `bi v_ml_risque_sanitaire[id_exploitation]`, `[nom_exploitation]`, `[region]`, `[proba_risque]`, `[classe_risque]`, `[facteurs_cles]` | *Filtres sur ce visuel* : `mois` = **01/01/2026** (type *Filtrage avancé*, « est » cette date) ; `id_exploitation` en **N premiers**, 10, *Par valeur* `proba_risque`. Titre « 10 exploitations les plus à risque, janvier 2026 ». *Mise en forme conditionnelle* sur `proba_risque` : Couleur d'arrière-plan → Règles → ≥ 0,7 rouge, ≥ 0,4 orange, sinon vert |
| 8 | **ML 1 · Anneau** | *Légende* : `bi v_ml_risque_sanitaire[classe_risque]` ; *Valeurs* : `bi v_ml_risque_sanitaire[id_exploitation]` (*Nombre distinct*) | *Filtre* : `mois` = 01/01/2026. Titre « Répartition du risque » |
| 9 | **NLP 1 · Histogramme à barres** | *Axe Y* : `bi v_nlp_symptomes[symptome]` ; *Axe X* : `bi v_nlp_symptomes[mentions_presentes]` (*Somme*) | *Filtre* : `symptome` en **N premiers 10** par `mentions_presentes`. Titre « Symptômes les plus relevés (extraction automatique) » |
| 10 | **NLP 2 · Tableau** | *Colonnes* : `bi v_nlp_resume_foyers[region]`, `[periode_debut]`, `[resume]` | *Mettre en forme → Valeurs → Retour à la ligne* activé, colonne `resume` élargie ; *Filtre* : `periode_debut` en **N premiers 3** par `periode_debut`. Titre « Résumés automatiques par région » |

### PAGE 4 · Marchés

| N° | Visuel | Champs | Réglages |
|---|---|---|---|
| 1 | **Graphique en courbes** | *Axe X* : `bi v_releve_prix_mensuel[mois]` ; *Axe Y* : `[I16 Prix par espece (XAF/kg)]` ; *Légende* : `bi v_releve_prix_mensuel[espece]` | titre « Prix par espèce (XAF/kg) » |
| 2 | **Histogramme empilé** | *Axe X* : `bi v_vente_mensuelle[mois]` ; *Axe Y* : `[I17 Volume vendu (kg)]` ; *Légende* : `bi v_vente_mensuelle[espece]` | titre « Volume vendu (kg) » |
| 3 | **Histogramme à barres** | *Axe Y* : `bi v_marge_mensuelle[region]` ; *Axe X* : `[I18 Marge de l'eleveur (XAF)]` | titre « Marge de l'éleveur (hypothèse : ventes moins alimentation) » |
| 4 | **Histogramme groupé** | *Axe X* : `bi v_abattage_mensuel[mois]` ; *Axe Y* : `[I19 Abattages par mois]` | titre « Abattages par mois » |
| 5 | **Jauge** | *Valeur* : `[I20 Part des ventes exportees %]` ; *Valeur minimale* : 0 ; *Valeur maximale* : 100 (*Mettre en forme → Axe du compteur*) | titre « Part des ventes exportées » |
| 6 | **ML 2 · Graphique en courbes** | *Axe X* : `bi v_prix_reel_et_prevu[mois]` ; *Axe Y* : `bi v_prix_reel_et_prevu[prix_kg_xaf]` (*Moyenne*), `[borne_basse]` (*Moyenne*), `[borne_haute]` (*Moyenne*) ; *Légende* : `bi v_prix_reel_et_prevu[nature]` | **Sélectionne une seule espèce** dans le segment Espèce avant de lire ce graphique (sinon il fait la moyenne des espèces). Titre « Prix réel et prévu 2026 (intervalle à 90 %) » |
| 7 | **ML 2 · Histogramme groupé** | *Axe X* : `bi v_prix_reel_et_prevu[mois]` ; *Axe Y* : `bi v_prix_reel_et_prevu[volume_kg]` (*Somme*) ; *Légende* : `bi v_prix_reel_et_prevu[nature]` | titre « Volumes vendus, réels et prévus (kg) » |

### PAGE 5 · Alimentation et environnement

| N° | Visuel | Champs | Réglages |
|---|---|---|---|
| 1 | **Histogramme groupé** | *Axe X* : `bi v_alimentation_mensuelle[mois]` ; *Axe Y* : `[I21 Consommation de fourrage (kg)]` | titre « Consommation de fourrage (kg) » |
| 2 | **Graphique en courbes** | *Axe X* : `bi v_cout_alimentation_animal[mois]` ; *Axe Y* : `[I22 Cout d'alimentation par animal et par mois (XAF)]` ; *Légende* : `bi v_cout_alimentation_animal[espece]` | titre « Coût d'alimentation par animal et par mois » |
| 3 | **Histogramme à barres** | *Axe Y* : `bi v_environnement_mensuel[departement]` ; *Axe X* : `[I23 Indice de paturage (NDVI)]` | titre « Indice de pâturage (NDVI) par département » |
| 4 | **Histogramme groupé** | *Axe X* : `bi v_transhumance_mensuelle[mois]` ; *Axe Y* : `[I24 Distance de transhumance moyenne (km)]` | titre « Distance moyenne de transhumance (km) » |
| 5 | **Histogramme à barres** | *Axe Y* : `bi v_environnement_mensuel[departement]` ; *Axe X* : `[I25 Jours de stress thermique]` | titre « Jours de stress thermique par département » |
| 6 | **ML 3 · Carte** | `[Jours d'anomalie GPS]` | titre « Jours d'anomalie GPS détectés » |
| 7 | **ML 3 · Anneau** | *Légende* : `bi v_ml_anomalies_gps[type_suppose]` ; *Valeurs* : `bi v_ml_anomalies_gps[id_collier]` (*Nombre*) | titre « Type d'anomalie » |
| 8 | **ML 3 · Tableau** | *Colonnes* : `bi v_ml_anomalies_gps[id_collier]`, `[jour]`, `[region]`, `[type_suppose]`, `[score_anomalie]` | titre « Anomalies détectées » |

### PAGE 6 · Pilotage de l'ETL (pas de segments ; renomme la page « Pilotage ETL »)

| N° | Visuel | Champs | Réglages |
|---|---|---|---|
| 1 | **Carte** | `[Dernier chargement]` | titre « Dernier chargement » |
| 2 | **Carte** | `[Echecs 7 jours]` | titre « Échecs sur 7 jours » |
| 3 | **Tableau** | *Colonnes* : `bi v_historique_chargements[run_id]`, `[nom_job]`, `[source]`, `[declencheur]`, `[mode_chargement]`, `[debut]`, `[duree_s]`, `[statut]`, `[lignes_lues]`, `[lignes_chargees]`, `[lignes_rejetees]`, `[message_erreur]` | *Mise en forme conditionnelle* sur `statut` : Couleur de police → Règles → « est » `ECHEC` rouge, « est » `SUCCES` vert. Titre « Historique des chargements » |
| 4 | **Histogramme à barres** | *Axe Y* : `bi v_qualite_rejets[source]` ; *Axe X* : `bi v_qualite_rejets[nb_lignes]` (*Somme*) ; *Légende* : `bi v_qualite_rejets[action]` | titre « Lignes rejetées ou corrigées par source » |
| 5 | **Tableau** | *Colonnes* : `bi v_evaluation_qualite[source]`, `[code_motif]`, `[action]`, `[injectes]`, `[detectes]`, `[precision_pct]`, `[rappel_pct]` | titre « Évaluation des 29 règles de qualité contre les défauts injectés » |
| 6 | **Tableau** | *Colonnes* : `bi v_ml_metriques[modele]`, `[metrique]`, `[valeur]` | titre « Métriques des modèles de ML et de NLP » |

---

## 5. Vérification avant la soutenance

Pour chaque carte, applique un filtre simple (année 2025, région Adamaoua) et compare à la requête SQL de la vue. Valeurs de référence **déjà validées** sur tes données :

| Mesure | Valeur attendue |
|---|---|
| I01 Effectif, ruminants, décembre 2025 | 21 997 |
| I02 Mortalité, bovins, 2023 / 2024 / 2025 | 4,1 / 5,8 / 4,5 % |
| I03 Couverture vaccinale, décembre 2025 | 72,5 % |
| I04 Production laitière, toute la période | 5 638 685 litres |
| I05 Prix moyen au kilo | environ 1 634 XAF |
| I11 Foyers (WAHIS + simulés) | 156 + 115 |
| I13 Délai d'intervention | Adamaoua 34,2 h, Extrême-Nord 40,3 h, Ouest 28,3 h |
| I15 Taux de rappel | 67,0 % |
| I25 Jours de stress, Diamaré | environ 766 |

## 6. Dépannage

| Symptôme | Cause probable et remède |
|---|---|
| Une carte affiche **(Vide)** | relation manquante entre la table de faits et la dimension : compte les relations (53), vérifie la ligne du tableau §2 |
| Une valeur **bien trop grande** | une relation parasite est restée entre deux tables de faits : *Gérer les relations*, supprime-la |
| L'**année** ne filtre pas un visuel | le segment n'est pas sur `d_annee[annee]`, ou la relation `d_annee` → `bi d_mois` manque |
| L'axe X affiche **2020 à 2030** | tu as pris le champ de la **dimension** `bi d_mois[mois]` : prends `mois` de la **table de faits** |
| L'axe X affiche « 2025, T1, janvier… » | choisis `mois` et non « Hiérarchie de dates » (§0, étape 5) |
| Le graphique de prix ne montre qu'une courbe plate | plusieurs espèces sont moyennées : sélectionne **une** espèce |
| Le texte du résumé est coupé | active *Retour à la ligne* et élargis la colonne |
| Une mesure ne se crée pas | copie le texte après le signe `=` dans *Nouvelle mesure* (le nom est celui avant le `=`) |

## 7. Actualisation

Après un chargement de l'ETL : **Accueil → Actualiser**. La carte « Dernier chargement » confirme que les données sont à jour.

## 8. Finition (à faire UNE seule fois, pour ne plus y revenir)

### 8.1 Le thème

*Affichage → Thèmes → Parcourir les thèmes* → `powerbi/theme_elevage.json`. Il s'applique à **toutes les pages et à tous les visuels, présents et futurs** : fond de page gris-vert clair, visuels blancs à bordure arrondie, titres en vert foncé, grands chiffres des cartes en vert foncé.

| Rôle | Couleur | Usage |
|---|---|---|
| Vert | `#2E7D32` | valeur normale, première série, bouton de segment sélectionné |
| Brun | `#8D6E63` | deuxième série (par exemple Ovins) |
| Ambre | `#F9A825` | vigilance, risque moyen |
| Bleu | `#0277BD` | quatrième série (par exemple Volailles), prévisions |
| Rouge | `#C62828` | alerte, échec, risque élevé |

**Règle d'usage** : le rouge, l'ambre et le vert ne servent **qu'aux états** (risque, statut, seuils), jamais à décorer. Ainsi, une couleur rouge sur une page attire toujours l'œil à bon escient.

### 8.2 Une mise en page identique sur chaque page (grille de 1280 × 720)

Pour chaque visuel : le sélectionner → *Mettre en forme le visuel → Général → Propriétés → Taille et position* → saisir X, Y, largeur, hauteur.

| Visuel | X | Y | Largeur | Hauteur |
|---|---|---|---|---|
| Titre de page (zone de texte) | 20 | 10 | 700 | 50 |
| Carte « Dernier chargement » | 960 | 10 | 300 | 50 |
| Segment Année (style *Mosaïque*) | 20 | 70 | 380 | 70 |
| Segment Région (style *Mosaïque*) | 410 | 70 | 420 | 70 |
| Segment Espèce (style *Mosaïque*) | 840 | 70 | 420 | 70 |
| 5 cartes (une par indicateur) | 20 / 270 / 520 / 770 / 1020 | 150 | 240 | 100 |
| Graphique de gauche | 20 | 260 | 610 | 215 |
| Graphique de droite | 650 | 260 | 610 | 215 |
| Matrice ou tableau pleine largeur | 20 | 485 | 1240 | 215 |

Pour les pages 2 à 5 : mêmes segments, même bandeau ; remplace les cartes par les indicateurs de la page, et les graphiques par deux colonnes de **610 × 215** (rangées à Y = 260 et Y = 485).

### 8.3 Copier le style au lieu de le refaire

Règle un visuel **en entier** (unités d'affichage, titre, étiquettes), sélectionne-le, clique sur le **pinceau** du ruban (*Accueil → Presse-papiers → Reproduire la mise en forme*), puis clique sur le visuel à aligner.

### 8.4 Liste de fin de page

- [ ] aucune carte n'affiche « (Vide) », « K » ou « M » (unités d'affichage = Aucun, formats du §3 appliqués)
- [ ] chaque visuel a un **titre explicite avec son unité** (« % », « kg », « XAF »)
- [ ] les axes de temps montrent des **mois** (jamais « Année, Trimestre... »)
- [ ] les valeurs de contrôle du §5 sont retrouvées
- [ ] les segments sont **synchronisés** (*Affichage → Synchroniser les segments*)
- [ ] *Affichage → Verrouiller les objets* activé (plus de déplacement accidentel)
