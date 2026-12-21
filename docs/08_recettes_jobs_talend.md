# Recettes complètes des 12 jobs Talend restants

Chaque recette dit **quels composants poser, comment les relier, quoi régler dans chacun, et quoi vérifier**. Les requêtes SQL sont à **copier-coller telles quelles** : elles ont été générées à partir des noms de tes tables.

## Le squelette commun

Tous les jobs ont la même forme que `j_stg_vente` :

```
tDBRow_1 ──OnSubjobOk──► tDBRow_2 ──OnSubjobOk──► [ENTRÉE] ──row1──► tMap_1 ──► tDBOutput_1
                                                      │
                                                      ├──OnSubjobOk──► tDBRow_3
                                                      └──OnComponentError──► tDBRow_4
```

**Ce qui change d'un job à l'autre** : (1) le composant d'entrée, (2) son schéma, (3) le nom de la table de staging, (4) le nom du job dans les 4 requêtes. Tout le reste (`tMap`, `tDBOutput`, journal) est identique.

## Comment fabriquer un job à partir de `j_stg_vente`

1. Dans le référentiel, clic droit sur **`j_stg_vente`** > **Dupliquer** > nom du nouveau job (ex. `j_stg_animal`).
2. Ouvre la copie. **Supprime** `tFileInputDelimited_1` (clic dessus, touche Suppr) : ses liens disparaissent avec lui.
3. Pose le **composant d'entrée** indiqué dans la recette (palette, ou clic dans le plan de travail puis tape son nom).
4. **Recrée les 4 liens** de l'entrée : depuis `tDBRow_2` (clic droit > Déclencheur > *Sur sous-job : OK*) vers l'entrée ; depuis l'entrée (clic droit > Row > *Main*) vers `tMap_1` ; depuis l'entrée vers `tDBRow_3` (*Sur sous-job : OK*) ; depuis l'entrée vers `tDBRow_4` (*Sur composant : erreur*).
5. Règle l'entrée, puis le `tMap_1`, puis `tDBOutput_1`, puis colle les 4 requêtes.
6. **Ctrl+S**, lance, puis contrôle **le nombre et le contenu**.

> Les jobs avec `tFileList` (JSON à plusieurs fichiers) ont une forme légèrement différente : elle est détaillée dans leur recette.


## Liste de contrôle AVANT de lancer un job de base de données

| Contrôle | Où |
|---|---|
| **Table** de `tDBOutput_1` = `stg_<nom du job>` (ne garde jamais celle du job copié) | `tDBOutput_1` |
| Nombre de colonnes du schéma = **nombre de colonnes de la requête** (compte-les) | `tDBInput_1` > Modifier le schéma |
| `tDBRow_2` : `TRUNCATE` de **la bonne table** (sinon tu vides celle du job copié) | `tDBRow_2` |
| **Interrompre en cas d'erreur** coché | `tDBOutput_1` |
| Nom du job correct dans les 4 requêtes `tDBRow` | `tDBRow_1` à `tDBRow_4` |

Dans la console, si une insertion échoue, Talend affiche la requête : regarde la **table** et la **liste des colonnes** qu'elle cite, elles disent tout de suite ce qui est faux.

## Contrôle après chaque job

```powershell
psql -U postgres -h localhost -d dwh_elevage -c "SELECT * FROM staging.stg_TABLE LIMIT 3;"
psql -U postgres -h localhost -d dwh_elevage -f sql\90_controle_staging.sql
```
(remplace `stg_TABLE` par la table du job). Les colonnes doivent être alignées : pas de nombre dans une colonne de texte, pas de colonne vide partout.

---

## A. Jobs PostgreSQL (4) : source `src_cheptel`

**Prérequis** : dans les métadonnées, ouvre `cx_src_cheptel` (clic droit > Modifier la connexion) et mets **Schéma = `public`**, puis teste la connexion. Sans cela, le composant `tDBInput` signale « Le schéma n'est pas dans la base de données ».

Commence par **`j_stg_animal`**, puis fais les trois autres en les dupliquant : seuls changent la requête, le schéma (les colonnes), la table et le nom du job.

### `j_stg_animal` → `staging.stg_animal` (35 292 lignes attendues)

**Entrée : `tDBInput_1`**

| Réglage | Valeur |
|---|---|
| Type de BdD | `PostgreSQL` |
| Type de propriété | **Référentiel**, puis choisis `cx_src_cheptel` (les champs hôte, port, base, utilisateur se remplissent seuls) |
| Nom de la table | `"animal"` |
| Type de requête | `Built-in` |
| Requête | voir ci-dessous (une seule ligne, entre guillemets) |

```java
"SELECT id_animal::text AS id_animal, id_exploitation::text AS id_exploitation, espece::text AS espece, race::text AS race, sexe::text AS sexe, date_naissance::text AS date_naissance, type_entree::text AS type_entree, date_entree::text AS date_entree, date_sortie::text AS date_sortie, motif_sortie::text AS motif_sortie, cause_deces::text AS cause_deces, statut_reproducteur::text AS statut_reproducteur, updated_at::text AS updated_at FROM public.animal"
```

**Schéma : à saisir À LA MAIN** (n'utilise pas « Deviner le schéma » : il exige un module à télécharger et échoue). Clique sur **Modifier le schéma**, puis sur le **+** vert 13 fois, et tape ces noms **dans cet ordre** (type `String`, c'est le type par défaut). L'ordre doit être celui de la requête, car Talend associe par position :

```
id_animal
id_exploitation
espece
race
sexe
date_naissance
type_entree
date_entree
date_sortie
motif_sortie
cause_deces
statut_reproducteur
updated_at
```

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_animal"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_animal', 'animal', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_animal"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_animal'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tDBInput_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_animal'"
```

**Vérification** : `SELECT * FROM staging.stg_animal LIMIT 3;` puis le contrôle global.

### `j_stg_exploitation` → `staging.stg_exploitation` (200 lignes attendues)

**Entrée : `tDBInput_1`**

| Réglage | Valeur |
|---|---|
| Type de BdD | `PostgreSQL` |
| Type de propriété | **Référentiel**, puis choisis `cx_src_cheptel` (les champs hôte, port, base, utilisateur se remplissent seuls) |
| Nom de la table | `"exploitation"` |
| Type de requête | `Built-in` |
| Requête | voir ci-dessous (une seule ligne, entre guillemets) |

```java
"SELECT id_exploitation::text AS id_exploitation, nom_exploitation::text AS nom_exploitation, proprietaire::text AS proprietaire, pcode_departement::text AS pcode_departement, departement::text AS departement, region::text AS region, espece_principale::text AS espece_principale, systeme_elevage::text AS systeme_elevage, taille::text AS taille, date_creation::text AS date_creation, latitude::text AS latitude, longitude::text AS longitude, statut::text AS statut, updated_at::text AS updated_at FROM public.exploitation"
```

**Schéma : à saisir À LA MAIN** (n'utilise pas « Deviner le schéma » : il exige un module à télécharger et échoue). Clique sur **Modifier le schéma**, puis sur le **+** vert 14 fois, et tape ces noms **dans cet ordre** (type `String`, c'est le type par défaut). L'ordre doit être celui de la requête, car Talend associe par position :

```
id_exploitation
nom_exploitation
proprietaire
pcode_departement
departement
region
espece_principale
systeme_elevage
taille
date_creation
latitude
longitude
statut
updated_at
```

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_exploitation"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_exploitation', 'exploitation', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_exploitation"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_exploitation'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tDBInput_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_exploitation'"
```

**Vérification** : `SELECT * FROM staging.stg_exploitation LIMIT 3;` puis le contrôle global.

### `j_stg_lot_volaille` → `staging.stg_lot_volaille` (725 lignes attendues)

**Entrée : `tDBInput_1`**

| Réglage | Valeur |
|---|---|
| Type de BdD | `PostgreSQL` |
| Type de propriété | **Référentiel**, puis choisis `cx_src_cheptel` (les champs hôte, port, base, utilisateur se remplissent seuls) |
| Nom de la table | `"lot_volaille"` |
| Type de requête | `Built-in` |
| Requête | voir ci-dessous (une seule ligne, entre guillemets) |

```java
"SELECT id_lot::text AS id_lot, id_exploitation::text AS id_exploitation, espece::text AS espece, type_production::text AS type_production, race::text AS race, date_mise_en_place::text AS date_mise_en_place, effectif_initial::text AS effectif_initial, date_sortie::text AS date_sortie, nb_morts_total::text AS nb_morts_total, motif_sortie::text AS motif_sortie, updated_at::text AS updated_at FROM public.lot_volaille"
```

**Schéma : à saisir À LA MAIN** (n'utilise pas « Deviner le schéma » : il exige un module à télécharger et échoue). Clique sur **Modifier le schéma**, puis sur le **+** vert 11 fois, et tape ces noms **dans cet ordre** (type `String`, c'est le type par défaut). L'ordre doit être celui de la requête, car Talend associe par position :

```
id_lot
id_exploitation
espece
type_production
race
date_mise_en_place
effectif_initial
date_sortie
nb_morts_total
motif_sortie
updated_at
```

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_lot_volaille"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_lot_volaille', 'lot_volaille', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_lot_volaille"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_lot_volaille'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tDBInput_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_lot_volaille'"
```

**Vérification** : `SELECT * FROM staging.stg_lot_volaille LIMIT 3;` puis le contrôle global.

### `j_stg_suivi_lot_semaine` → `staging.stg_suivi_lot_semaine` (11 683 lignes attendues)

**Entrée : `tDBInput_1`**

| Réglage | Valeur |
|---|---|
| Type de BdD | `PostgreSQL` |
| Type de propriété | **Référentiel**, puis choisis `cx_src_cheptel` (les champs hôte, port, base, utilisateur se remplissent seuls) |
| Nom de la table | `"suivi_lot_semaine"` |
| Type de requête | `Built-in` |
| Requête | voir ci-dessous (une seule ligne, entre guillemets) |

```java
"SELECT id_suivi::text AS id_suivi, id_lot::text AS id_lot, date_semaine::text AS date_semaine, nb_morts::text AS nb_morts, effectif_fin_semaine::text AS effectif_fin_semaine FROM public.suivi_lot_semaine"
```

**Schéma : à saisir À LA MAIN** (n'utilise pas « Deviner le schéma » : il exige un module à télécharger et échoue). Clique sur **Modifier le schéma**, puis sur le **+** vert 5 fois, et tape ces noms **dans cet ordre** (type `String`, c'est le type par défaut). L'ordre doit être celui de la requête, car Talend associe par position :

```
id_suivi
id_lot
date_semaine
nb_morts
effectif_fin_semaine
```

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_suivi_lot_semaine"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_suivi_lot_semaine', 'suivi_lot_semaine', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_suivi_lot_semaine"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_suivi_lot_semaine'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tDBInput_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_suivi_lot_semaine'"
```

**Vérification** : `SELECT * FROM staging.stg_suivi_lot_semaine LIMIT 3;` puis le contrôle global.

## B. Jobs MySQL (2) : source `src_vaccinations`

Même squelette. Seul l'entrée change : `tDBInput` configuré pour **MySQL** (version **MySQL 8**) avec la connexion `cx_src_vaccinations`. La requête utilise `CAST(... AS CHAR)` à la place de `::text`.

### `j_stg_vaccin` → `staging.stg_vaccin` (7 lignes attendues)

**Entrée : `tDBInput_1`** : Type de BdD **MySQL**, Type de propriété **Référentiel** > `cx_src_vaccinations`, Nom de la table `"vaccin"`, Requête :

```java
"SELECT CAST(code_vaccin AS CHAR) AS code_vaccin, CAST(vaccin AS CHAR) AS vaccin, CAST(code_maladie AS CHAR) AS code_maladie, CAST(especes_cibles AS CHAR) AS especes_cibles, CAST(rappel_jours AS CHAR) AS rappel_jours, CAST(maladie AS CHAR) AS maladie FROM vaccin"
```

**Schéma : à saisir À LA MAIN** (n'utilise pas « Deviner le schéma » : il exige un module à télécharger et échoue). Clique sur **Modifier le schéma**, puis sur le **+** vert 6 fois, et tape ces noms **dans cet ordre** (type `String`, c'est le type par défaut). L'ordre doit être celui de la requête, car Talend associe par position :

```
code_vaccin
vaccin
code_maladie
especes_cibles
rappel_jours
maladie
```

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_vaccin"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_vaccin', 'vaccin', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_vaccin"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_vaccin'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tDBInput_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_vaccin'"
```

**Vérification** : `SELECT * FROM staging.stg_vaccin LIMIT 3;`. Les dates doivent ressembler à `2023-03-14` (et non à `Tue Mar 14...`).

### `j_stg_vaccination` → `staging.stg_vaccination` (151 413 lignes attendues)

**Entrée : `tDBInput_1`** : Type de BdD **MySQL**, Type de propriété **Référentiel** > `cx_src_vaccinations`, Nom de la table `"vaccination"`, Requête :

```java
"SELECT CAST(id_vaccination AS CHAR) AS id_vaccination, CAST(id_exploitation AS CHAR) AS id_exploitation, CAST(id_animal AS CHAR) AS id_animal, CAST(id_lot AS CHAR) AS id_lot, CAST(espece AS CHAR) AS espece, CAST(code_vaccin AS CHAR) AS code_vaccin, CAST(vaccin AS CHAR) AS vaccin, CAST(maladie_ciblee AS CHAR) AS maladie_ciblee, CAST(numero_dose AS CHAR) AS numero_dose, CAST(date_vaccination AS CHAR) AS date_vaccination, CAST(date_rappel_prevue AS CHAR) AS date_rappel_prevue, CAST(date_rappel_realisee AS CHAR) AS date_rappel_realisee, CAST(id_veterinaire AS CHAR) AS id_veterinaire, CAST(nb_animaux_vaccines AS CHAR) AS nb_animaux_vaccines, CAST(updated_at AS CHAR) AS updated_at FROM vaccination"
```

**Schéma : à saisir À LA MAIN** (n'utilise pas « Deviner le schéma » : il exige un module à télécharger et échoue). Clique sur **Modifier le schéma**, puis sur le **+** vert 15 fois, et tape ces noms **dans cet ordre** (type `String`, c'est le type par défaut). L'ordre doit être celui de la requête, car Talend associe par position :

```
id_vaccination
id_exploitation
id_animal
id_lot
espece
code_vaccin
vaccin
maladie_ciblee
numero_dose
date_vaccination
date_rappel_prevue
date_rappel_realisee
id_veterinaire
nb_animaux_vaccines
updated_at
```

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_vaccination"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_vaccination', 'vaccination', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_vaccination"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tDBInput_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_vaccination'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tDBInput_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_vaccination'"
```

**Vérification** : `SELECT * FROM staging.stg_vaccination LIMIT 3;`. Les dates doivent ressembler à `2023-03-14` (et non à `Tue Mar 14...`).

## C. Job Excel : `j_stg_production` (136 258 lignes attendues)

**Entrée : `tFileInputExcel_1`**

| Réglage | Valeur |
|---|---|
| Version du format | **Lire un fichier Excel 2007 (xlsx)** |
| Nom de fichier | `context.path_generated + "/production/production_lait_oeufs.xlsx"` |
| Toutes les feuilles | **coche** la case *Toutes les feuilles* (*All sheets*) si elle existe ; sinon, liste les 3 feuilles : `"Production_2023"`, `"Production_2024"`, `"Production_2025"` |
| En-tête | `1` |
| Pied de page | `0` |

**Schéma** (6 colonnes, **toutes `String`**), à saisir une par une avec le bouton **+** : `date, id_exploitation, litres_lait, nb_vaches_lactation, nb_oeufs, nb_pondeuses`.

**Contrôle avant de brancher la base** : remplace provisoirement `tMap_1` par un **`tLogRow`** et lance. Les premières lignes doivent montrer une date comme `2023-01-01` (et non `44927` ni `Jan 1, 2023`) et des litres comme `11.2`. Les défauts volontaires (dates en texte, litres avec virgule `12,5`) doivent **rester tels quels** : c'est le contrôle qualité qui les détectera. Si une date apparaît sous la forme d'un nombre, **arrête-toi et envoie-moi une capture**.

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_production"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_production', 'production', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_production"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_production'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tFileInputExcel_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_production'"
```

**Vérification** : `SELECT * FROM staging.stg_production LIMIT 3;` et le nombre : **136 258**.

## D. Jobs JSON (3)

Le JSON se lit par chemins : chaque colonne du schéma a un **JsonPath** (son chemin dans le fichier). Pour `mouvement` et `gps`, il y a **plusieurs fichiers** : un `tFileList` les parcourt un par un.

**Forme du job à plusieurs fichiers** (diffère du squelette) :

```
tDBRow_1 ─► tDBRow_2 ─► tFileList_1 ──Iterate──► tFileInputJSON_1 ──row1──► tMap_1 ──► tDBOutput_1
                              │
                              └──OnSubjobOk──► tDBRow_3
tFileInputJSON_1 ──OnComponentError──► tDBRow_4
```

Le lien `Iterate` se crée par clic droit sur `tFileList_1` > Row > **Iterate**, vers `tFileInputJSON_1`. Le lien `OnSubjobOk` vers `tDBRow_3` part de **`tFileList_1`** (il se déclenche une fois que tous les fichiers sont lus).

**Réglages du `tFileList_1`** : Répertoire (*Directory*), Type de liste *Files*, Masque de fichier (*Filemask*), « Sensible à la casse » décoché (voir chaque job).

**Réglages du `tFileInputJSON_1`** (identiques pour les 3 jobs) :

| Réglage | Valeur |
|---|---|
| Lire par (*Read by*) | **JsonPath** |
| Nom du fichier JSON | `((String)globalMap.get("tFileList_1_CURRENT_FILEPATH"))` (pour `collier`, qui n'a qu'un fichier : son chemin direct) |
| Requête de boucle JsonPath (*Loop Jsonpath query*) | `"$[*]"` |
| Encodage (Paramètres avancés) | `UTF-8` |
| Tableau de correspondance | une ligne par colonne : nom de la colonne → son JsonPath (voir chaque job) |

Les valeurs `null` du fichier restent `null`. Tous les champs sont lus en `String`.

### `j_stg_mouvement` → `staging.stg_mouvement` (8 152 lignes attendues)

**Prérequis** : `sql/09_ajustements_staging.sql` exécuté (il aplatit `origine` et `destination`).

`tFileList_1` : Répertoire `context.path_generated + "/mouvements"`, Masque `"mouvements_*.json"` (3 fichiers : 2023, 2024, 2025).

| Colonne du schéma (`String`) | JsonPath |
|---|---|
| `id_mouvement` | `"id_mouvement"` |
| `id_exploitation` | `"id_exploitation"` |
| `espece` | `"espece"` |
| `nb_tetes` | `"nb_tetes"` |
| `type_mouvement` | `"type_mouvement"` |
| `date_depart` | `"date_depart"` |
| `date_arrivee` | `"date_arrivee"` |
| `origine_lieu` | `"origine.lieu"` |
| `origine_latitude` | `"origine.latitude"` |
| `origine_longitude` | `"origine.longitude"` |
| `destination_lieu` | `"destination.lieu"` |
| `destination_latitude` | `"destination.latitude"` |
| `destination_longitude` | `"destination.longitude"` |
| `distance_km` | `"distance_km"` |
| `id_transaction` | `"id_transaction"` |

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_mouvement"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_mouvement', 'mouvement', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_mouvement"
```

> **Job à plusieurs fichiers** : dans une boucle `tFileList`, les compteurs de Talend ne gardent que le **dernier fichier** (par exemple 2 779 au lieu de 8 152). Cette requête `tDBRow_3` compte donc les lignes **directement en base**.

**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'SUCCES', lignes_lues = (SELECT count(*) FROM staging.stg_mouvement), lignes_chargees = (SELECT count(*) FROM staging.stg_mouvement) WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_mouvement'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tFileInputJSON_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_mouvement'"
```

**Vérification** : `SELECT id_mouvement, type_mouvement, origine_lieu, destination_lieu, distance_km FROM staging.stg_mouvement LIMIT 3;`. Les lieux doivent être des noms (par exemple `Exploitation EXP-0024`), pas des coordonnées.

### `j_stg_collier` → `staging.stg_collier` (300 lignes attendues)

**Pas de `tFileList`** : c'est le squelette normal, avec `tFileInputJSON_1` en entrée. Fichier : `context.path_generated + "/gps/colliers.json"`. Schéma (`String`) et JsonPath (le nom de la colonne lui-même) : `id_collier, id_animal, id_exploitation, espece, date_pose`.

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_collier"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_collier', 'collier', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_collier"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tFileInputJSON_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tFileInputJSON_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_collier'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tFileInputJSON_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_collier'"
```

### `j_stg_gps` → `staging.stg_gps` (395 947 lignes attendues)

`tFileList_1` : Répertoire `context.path_generated + "/gps"`, Masque `"gps_20*.json"` (12 fichiers : **pas** `colliers.json`). Schéma (`String`) et JsonPath = le nom de la colonne : `id_collier, id_animal, id_exploitation, horodatage, latitude, longitude, vitesse_kmh, batterie_pct`. Durée : plusieurs minutes. Dans `tDBOutput_1`, vérifie bien **Commit every = 10000**.

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_gps"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_gps', 'gps', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_gps"
```

> **Job à plusieurs fichiers** : dans une boucle `tFileList`, les compteurs de Talend ne gardent que le **dernier fichier** (par exemple 2 779 au lieu de 8 152). Cette requête `tDBRow_3` compte donc les lignes **directement en base**.

**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'SUCCES', lignes_lues = (SELECT count(*) FROM staging.stg_gps), lignes_chargees = (SELECT count(*) FROM staging.stg_gps) WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_gps'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tFileInputJSON_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_gps'"
```

## E. Jobs XML (2) : un seul fichier `veterinaires_interventions.xml`

Même squelette que `j_stg_vente`, avec **`tFileInputXML_1`** en entrée. Chaque colonne a un **XPath** (son chemin dans le fichier), relatif à la boucle.

| Réglage de `tFileInputXML_1` | Valeur |
|---|---|
| Nom de fichier | `context.path_generated + "/veterinaires/veterinaires_interventions.xml"` |
| Requête XPath de boucle | voir chaque job |
| Tableau de correspondance | colonne → XPath (voir chaque job) |
| Limite | vide |
| Ignorer les espaces de noms | décoché |

L'attribut d'un élément s'écrit avec `@` (`@id`), un élément enfant avec son nom (`nom`), l'attribut d'un enfant avec `enfant/@attribut`.

### `j_stg_veterinaire` → `staging.stg_veterinaire` (24 lignes attendues)

Requête XPath de boucle : `"/reseau_veterinaire/veterinaires/veterinaire"`

| Colonne du schéma (`String`) | XPath |
|---|---|
| `id_veterinaire` | `"@id"` |
| `nom` | `"nom"` |
| `prenom` | `"prenom"` |
| `statut` | `"statut"` |
| `specialite` | `"specialite"` |
| `date_prise_poste` | `"date_prise_poste"` |
| `pcode_departement` | `"departement/@pcode"` |
| `departement` | `"departement"` |

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_veterinaire"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_veterinaire', 'veterinaire', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_veterinaire"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tFileInputXML_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tFileInputXML_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_veterinaire'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tFileInputXML_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_veterinaire'"
```

### `j_stg_intervention` → `staging.stg_intervention` (2 390 lignes attendues)

Requête XPath de boucle : `"/reseau_veterinaire/interventions/intervention"`

| Colonne du schéma (`String`) | XPath |
|---|---|
| `id_intervention` | `"@id"` |
| `id_exploitation` | `"exploitation"` |
| `id_veterinaire` | `"veterinaire"` |
| `espece` | `"espece"` |
| `code_maladie` | `"maladie/@code"` |
| `maladie` | `"maladie"` |
| `date_signalement` | `"date_signalement"` |
| `date_intervention` | `"date_intervention"` |
| `nb_animaux_malades` | `"nb_animaux_malades"` |
| `nb_animaux_traites` | `"nb_animaux_traites"` |
| `nb_deces` | `"nb_deces"` |
| `cout_medicaments` | `"cout_medicaments"` |
| `honoraires` | `"honoraires"` |
| `devise` | `"cout_medicaments/@devise"` |
| `compte_rendu` | `"compte_rendu"` |

`date_intervention` est **absent** pour quelques interventions (défaut volontaire) : Talend doit renvoyer `null`, pas faire échouer le job.

**`tMap_1`** : ouvre-le, supprime toutes les colonnes de la table de sortie, clique sur **Auto map !**, puis ajoute `batch_id` (expression `context.batch_id`, type **Long**) et `charge_le` (expression `TalendDate.getCurrentDate()`, type **Date**, modèle `"yyyy-MM-dd HH:mm:ss"`). Contrôle que **tout est en `String`** sauf ces deux colonnes.

**`tDBOutput_1`** : Type de BdD `PostgreSQL`, Type de propriété **Référentiel** > `cx_dwh`, **Schéma** `"staging"`, **Table** `"stg_intervention"`, Action sur les données `Insert`, Action sur la table `Par défaut`. Clique sur **Modifier le schéma** puis **Sync colonnes** et l'icône **Reset DB Types**. *Commit every* : `10000`. **Coche « Interrompre en cas d'erreur »** (*Die on error*) : sans elle, une insertion refusée n'arrête pas le job, qui se termine avec le code 0.

**`tDBRow_1`** (début du journal) :
```java
"INSERT INTO audit.etl_run_log (batch_id, nom_job, source, declencheur, mode_chargement, statut) VALUES (" + context.batch_id + ", 'j_stg_intervention', 'intervention', '" + context.declencheur + "', '" + context.mode_chargement + "', 'EN_COURS')"
```
**`tDBRow_2`** (vider la table) :
```java
"TRUNCATE staging.stg_intervention"
```
**`tDBRow_3`** (journal : succès) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = CASE WHEN " + ((Integer)globalMap.get("tFileInputXML_1_NB_LINE")) + " = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " THEN 'SUCCES' ELSE 'PARTIEL' END, lignes_lues = " + ((Integer)globalMap.get("tFileInputXML_1_NB_LINE")) + ", lignes_chargees = " + ((Integer)globalMap.get("tDBOutput_1_NB_LINE_INSERTED")) + " WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_intervention'"
```
**`tDBRow_4`** (journal : échec) :
```java
"UPDATE audit.etl_run_log SET fin = now(), statut = 'ECHEC', message_erreur = '" + String.valueOf(globalMap.get("tFileInputXML_1_ERROR_MESSAGE")).replace("'", "''") + "' WHERE batch_id = " + context.batch_id + " AND nom_job = 'j_stg_intervention'"
```

**Vérification** : `SELECT id_intervention, id_veterinaire, maladie, date_signalement, devise, left(compte_rendu, 60) FROM staging.stg_intervention LIMIT 3;`. Le compte rendu doit être une phrase en français avec ses accents.

## F. Ordre conseillé et durées

| Ordre | Job | Durée estimée |
|---|---|---|
| 1 | `j_stg_animal` | 45 min (premier job de base de données) |
| 2 | `j_stg_exploitation`, `j_stg_lot_volaille`, `j_stg_suivi_lot_semaine` | 15 min chacun |
| 3 | `j_stg_vaccination`, `j_stg_vaccin` | 30 min, puis 10 min |
| 4 | `j_stg_collier` | 40 min (premier JSON) |
| 5 | `j_stg_mouvement`, `j_stg_gps` | 30 min chacun |
| 6 | `j_stg_veterinaire`, `j_stg_intervention` | 40 min, puis 15 min |
| 7 | `j_stg_production` | 45 min |
| 8 | `j_master_staging` (voir `docs/07_guide_talend.md`, section 4) | 45 min |

Quand un job bloque, **ne cherche pas plus de 15 minutes** : envoie-moi la capture de l'erreur et du composant concerné.

## G. Erreurs fréquentes

| Symptôme | Cause probable |
|---|---|
| `dbType is null` à l'exécution | Cellules orange dans le schéma de `tDBOutput_1` : clique sur **Reset DB Types** |
| Toutes les colonnes `NULL` en base | Schéma de l'entrée vide ou nom de colonne différent du `tMap` (ou séparateur incorrect pour un CSV) |
| `relation "stg_..." does not exist` | **Schéma** de `tDBOutput_1` à `"staging"` oublié |
| `Invalid character constant` | Un guillemet manque dans une requête : recolle la requête entière |
| Valeurs décalées d'une colonne à l'autre | Ordre des colonnes du schéma différent de celui du fichier (CSV, Excel) |
| JSON : aucune ligne lue | Mauvais masque dans `tFileList_1`, ou boucle `"$[*]"` mal saisie |
| XML : lignes vides | XPath de boucle incorrect (respecte les majuscules et les underscores) |

