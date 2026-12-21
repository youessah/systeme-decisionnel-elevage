# Guide des visuels du tableau de bord Power BI

Ce document décrit chaque page et chaque visuel présents dans `bi/Elevage_BI.pbix`.

## Page 1 · Synthèse

### 1.1 (sans titre) (`slicer`)
- **Type de visuel** : `slicer`
- **Données affichées** : Values: `bi d_region.region`

### 1.2 (sans titre) (`slicer`)
- **Type de visuel** : `slicer`
- **Données affichées** : Values: `bi d_espece.espece`

### 1.3 (sans titre) (`slicer`)
- **Type de visuel** : `slicer`
- **Données affichées** : Values: `d_annee.annee`

### 1.4 Effectif du cheptel (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I01 Effectif cheptel]`

### 1.5 Taux de mortalite % (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I02 Taux de mortalite %]`

### 1.6 Couverture vaccinal% (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I03 Couverture vaccinale %]`

### 1.7 Production laitiere (litres) (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I04 Production laitiere (litres)]`

### 1.8  Prix moyen au kilo (XAF) (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I05 Prix moyen au kilo (XAF)]`

### 1.9 (sans titre) (`lineChart`)
- **Type de visuel** : `lineChart`
- **Données affichées** : Category: `bi v_cheptel_mensuel.mois`, Y: `_Mesures[I01 Effectif cheptel]`

### 1.10 Détail annuel par Region (`pivotTable`)
- **Type de visuel** : `pivotTable`
- **Données affichées** : Rows: `bi d_region.region`, Values: `_Mesures[I01 Effectif cheptel]`, Values: `_Mesures[I02 Taux de mortalite %]`, Values: `_Mesures[I03 Couverture vaccinale %]`, Values: `_Mesures[I05 Prix moyen au kilo (XAF)]`, Values: `_Mesures[I04 Production laitiere (litres)]`

### 1.11 (sans titre) (`clusteredColumnChart`)
- **Type de visuel** : `clusteredColumnChart`
- **Données affichées** : Category: `bi v_production_mensuelle.mois`, Y: `_Mesures[I04 Production laitiere (litres)]`

### 1.12 (sans titre) (`pageNavigator`)
- **Type de visuel** : `pageNavigator`
- **Données affichées** : aucun champ lié (visuel décoratif, bouton ou texte)

## Page 2 · Cheptel et production

### 2.1 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_cheptel_mensuel.espece`, Y: `_Mesures[I06 Cheptel par espece]`

### 2.2 Taux de croissance % (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I07 Taux de croissance %]`

### 2.3 Taux de reproduction % (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I09 Taux de reproduction %]`

### 2.4 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_abattage_mensuel.espece`, Y: `_Mesures[I10 Poids moyen a l'abattage (kg)]`

### 2.5 (sans titre) (`clusteredColumnChart`)
- **Type de visuel** : `clusteredColumnChart`
- **Données affichées** : Category: `bi v_cheptel_annuel.annee`, Series: `bi v_cheptel_annuel.espece`, Y: `_Mesures[I08 Naissances par an]`

### 2.6 Détail annuel (`tableEx`)
- **Type de visuel** : `tableEx`
- **Données affichées** : Values: `Agg(bi v_cheptel_annuel.annee)`, Values: `bi v_cheptel_annuel.region`, Values: `bi v_cheptel_annuel.espece`, Values: `Agg(bi v_cheptel_annuel.effectif_fin_annee)`, Values: `Agg(bi v_cheptel_annuel.naissances)`, Values: `Agg(bi v_cheptel_annuel.taux_mortalite_pct)`, Values: `Agg(bi v_cheptel_annuel.deces)`, Values: `Agg(bi v_cheptel_annuel.taux_croissance_pct)`, Values: `Agg(bi v_cheptel_annuel.taux_reproduction_pct)`

## Page 3 · Santé animale

### 3.1 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_foyers_semestre.maladie`, Series: `bi v_foyers_semestre.origine`, Y: `_Mesures[I11 Foyers de maladies]`

### 3.2  Taux de morbidite mensuel % (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I12 Taux de morbidite mensuel %]`

### 3.3  Delai d''intervention (h) (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I13 Delai d'intervention (h)]`

### 3.4  Cout des traitements (XAF) (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I14 Cout des traitements (XAF)]`

### 3.5 10 exploitations les plus à risque, janvier 2025 (`tableEx`)
- **Type de visuel** : `tableEx`
- **Données affichées** : Values: `Agg(bi v_ml_risque_sanitaire.exploitation_sk)`, Values: `bi v_ml_risque_sanitaire.nom_exploitation`, Values: `bi v_ml_risque_sanitaire.region`, Values: `Agg(bi v_ml_risque_sanitaire.proba_risque)`, Values: `bi v_ml_risque_sanitaire.classe_risque`, Values: `bi v_ml_risque_sanitaire.facteurs_cles`

### 3.6 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi d_region.region`, Y: `_Mesures[I13 Delai d'intervention (h)]`

### 3.7 Taux de rappel vaccinal % (`cardVisual`)
- **Type de visuel** : `cardVisual`
- **Données affichées** : Data: `_Mesures[I15 Taux de rappel vaccinal %]`

### 3.8 Résumés automatiques par région (`tableEx`)
- **Type de visuel** : `tableEx`
- **Données affichées** : Values: `bi v_nlp_resume_foyers.region`, Values: `bi v_nlp_resume_foyers.periode_debut`, Values: `bi v_nlp_resume_foyers.resume`

### 3.9 Répartition du risque (`donutChart`)
- **Type de visuel** : `donutChart`
- **Données affichées** : Category: `bi v_ml_risque_sanitaire.classe_risque`, Y: `Agg(bi v_ml_risque_sanitaire.exploitation_sk)`

### 3.10 Symptômes les plus relevés (extraction automatique) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_nlp_symptomes.symptome`, Y: `Agg(bi v_nlp_symptomes.mentions_presentes)`

## Page 4 · Marchés

### 4.1 (sans titre) (`lineChart`)
- **Type de visuel** : `lineChart`
- **Données affichées** : Category: `bi v_releve_prix_mensuel.mois`, Series: `bi v_releve_prix_mensuel.espece`, Y: `_Mesures[I16 Prix par espece (XAF/kg)]`

### 4.2 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_vente_mensuelle.mois`, Series: `bi v_vente_mensuelle.espece`, Y: `_Mesures[I17 Volume vendu (kg)]`

### 4.3 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_marge_mensuelle.region`, Y: `_Mesures[I18 Marge de l'eleveur (XAF)]`

### 4.4 (sans titre) (`clusteredColumnChart`)
- **Type de visuel** : `clusteredColumnChart`
- **Données affichées** : Category: `bi v_abattage_mensuel.mois`, Y: `_Mesures[I19 Abattages par mois]`

### 4.5 Part des ventes exportées (`gauge`)
- **Type de visuel** : `gauge`
- **Données affichées** : Y: `_Mesures[I20 Part des ventes exportees %]`

### 4.6 Prix réel et prévu 2025 (intervalle à 90 %) (`lineChart`)
- **Type de visuel** : `lineChart`
- **Données affichées** : Category: `bi v_prix_reel_et_prevu.mois`, Y: `Agg(bi v_prix_reel_et_prevu.prix_kg_xaf)`, Y: `Agg(bi v_prix_reel_et_prevu.borne_haute)`, Y: `Agg(bi v_prix_reel_et_prevu.borne_basse)`

### 4.7 Volumes vendus, réels et prévus (kg) » (`clusteredBarChart`)
- **Type de visuel** : `clusteredBarChart`
- **Données affichées** : Category: `bi v_prix_reel_et_prevu.mois`, Series: `bi v_prix_reel_et_prevu.nature`, Y: `Agg(bi v_prix_reel_et_prevu.volume_kg)`

## Page 5 · Alimentation et environnement

### 5.1 (sans titre) (`clusteredColumnChart`)
- **Type de visuel** : `clusteredColumnChart`
- **Données affichées** : Category: `bi v_alimentation_mensuelle.mois`, Y: `_Mesures[I21 Consommation de fourrage (kg)]`

### 5.2 (sans titre) (`lineChart`)
- **Type de visuel** : `lineChart`
- **Données affichées** : Category: `bi v_cout_alimentation_animal.mois`, Series: `bi v_cout_alimentation_animal.espece`, Y: `_Mesures[I22 Cout d'alimentation par animal et par mois (XAF)]`

### 5.3 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_environnement_mensuel.departement`, Y: `_Mesures[I23 Indice de paturage (NDVI)]`

### 5.4 Anomalies détectées (`tableEx`)
- **Type de visuel** : `tableEx`
- **Données affichées** : Values: `bi v_ml_anomalies_gps.id_collier`, Values: `bi v_ml_anomalies_gps.jour`, Values: `bi v_ml_anomalies_gps.region`, Values: `bi v_ml_anomalies_gps.type_suppose`, Values: `Agg(bi v_ml_anomalies_gps.score_anomalie)`

### 5.5 (sans titre) (`clusteredColumnChart`)
- **Type de visuel** : `clusteredColumnChart`
- **Données affichées** : Category: `bi v_transhumance_mensuelle.mois`, Y: `_Mesures[I24 Distance de transhumance moyenne (km)]`

### 5.6 (sans titre) (`barChart`)
- **Type de visuel** : `barChart`
- **Données affichées** : Category: `bi v_environnement_mensuel.departement`, Y: `_Mesures[I25 Jours de stress thermique]`

### 5.7 Type d''anomalie (`donutChart`)
- **Type de visuel** : `donutChart`
- **Données affichées** : Category: `bi v_ml_anomalies_gps.type_suppose`, Y: `Agg(bi v_ml_anomalies_gps.id_collier)`

## Page 6 · Page 1

### 6.1 (sans titre) (`tableEx`)
- **Type de visuel** : `tableEx`
- **Données affichées** : Values: `bi v_ml_metriques.modele`, Values: `bi v_ml_metriques.metrique`, Values: `Agg(bi v_ml_metriques.valeur)`

### 6.2 (sans titre) (`columnChart`)
- **Type de visuel** : `columnChart`
- **Données affichées** : Category: `bi v_qualite_rejets.nb_lignes`, Series: `bi v_qualite_rejets.action`, Y: `Agg(bi v_qualite_rejets.source)`
