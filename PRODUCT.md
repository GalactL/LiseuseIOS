# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

- **Utilisateur principal** : usage personnel (et cercle proche) — lecteurs quotidiens de romans (EPUB) et de documents/livres PDF.
- **Situations d'usage** : lecture prolongée en soirée ou en faible luminosité, trajets, consultation hors-ligne sur iPhone et iPad, et continuité de lecture sur PC Windows.

## Product Purpose

Offrir une liseuse personnelle **EPUB et PDF** privée, chiffrée et hors-ligne d'abord, qui transforme la lecture de livres numériques et de PDF sur iPhone, iPad et Windows en une expérience calme et confortable, sans dépendre d'écosystèmes fermés ni de services cloud tiers.

Le produit réussit lorsqu'un lecteur peut importer ses livres en quelques secondes, reprendre sa lecture exactement où il s'était arrêté d'un appareil à l'autre, lire longtemps y compris la nuit sans fatigue visuelle, et conserver une maîtrise totale et chiffrée de sa bibliothèque.

## Positioning

- **Vie privée par architecture et contrôle total** : coffre-fort local chiffré AES-GCM (clé non synchronisée, sauvegardes cloud exclues), zéro télémétrie, zéro publicité, zéro compte tiers ; synchronisation multi-appareils strictement auto-hébergée et chiffrée de bout en bout (zero-knowledge E2EE sur VPS personnel).
- **Écosystème personnel multi-appareils à parité sans App Store payant** : application iOS native à cible unique distribuée en `.ipa` (sideloading Sideloadly / SideStore avec compte Apple gratuit, zéro dépendance Swift tierce), fonctionnant à parité avec une application desktop **Windows** et un serveur de synchronisation VPS auto-hébergé.
- **Double maîtrise EPUB & PDF orientée confort de lecture prolongée** : lecture fidèle des PDF (recadrage automatique des marges, double page iPad paysage) et mode texte fluide (reflow), lecture EPUB assainie, outils intégrés hors-ligne (dictionnaire, temps restant estimé, protection visuelle, maintien d'écran) et acquisition via sources web HTTPS en liste blanche.

## Operating Context

- **Écosystème à parité (monorepo sur `main`)** :
  - **iOS (iPhone & iPad, iOS 18.0+)** (`Liseuse/`).
  - **Windows desktop** (`windows/`, Tauri / Rust + React) et **serveur de synchronisation VPS Linux auto-hébergé** (`sync-server/`, contrat partagé dans `sync-protocol/`).
- **Workflows principaux** :
  - *Acquisition* : import local (Fichiers, « Ouvrir dans Liseuse », glisser-déposer Windows), import par URL HTTPS directe, recherche/téléchargement depuis des sources publiques autorisées (Internet Archive, catalogues francophones du domaine public : BEQ, Ebooks libres et gratuits, Gallica/BnF, Wikisource FR, Nos Livres) et sites HTTPS ajoutés par l'utilisateur via un navigateur intégré cloisonné sans cookies.
  - *Organisation* : étagères personnalisées, favoris, statuts (`À lire`, `En cours`, `En pause`, `Terminé`), détection de doublons SHA-256 (avec import intentionnel possible), édition des métadonnées, actions par lot.
  - *Lecture* : reprise exacte de position, sommaire hiérarchique, marque-pages, historique de sauts, curseur de chapitres/pages, recherche plein texte avec surbrillance, temps de lecture restant estimé, dictionnaire hors-ligne (iOS), verrouillage d'orientation (iOS), maintien de l'écran allumé, statistiques locales (temps actif, séries).
  - *Synchronisation* : synchronisation E2EE des livres, couvertures, métadonnées, positions de lecture, étagères, marque-pages, sources personnalisées et séances de lecture ; isolation stricte des préférences d'affichage et de confort par appareil ; choix entre *Libérer l'espace sur cet appareil* (éviction locale) et *Supprimer partout* (en préservant les statistiques historiques).
- **Distribution iOS** : sideloading via **Sideloadly** ou **SideStore** depuis le fichier `Liseuse.ipa` non signé généré automatiquement dans GitHub Releases (aucun Mac local requis, renouvellement hebdomadaire avec compte Apple gratuit sans perte de données).

## Capabilities and Constraints

- **Contraintes techniques iOS (existant)** : Swift / SwiftUI iOS 18.0+, iPhone & iPad (`TARGETED_DEVICE_FAMILY: 1,2`, sans Mac Catalyst), génération de projet via XcodeGen (`project.yml`), cible unique sans App Extensions (respect de la limite des 3 App IDs d'un compte Apple gratuit en sideloading), **zéro dépendance Swift tierce**.
- **Invariants de sécurité & confidentialité** : chiffrement au repos AES-256-GCM (`CryptoKit`), clé maître stockée dans le Keychain (`ThisDeviceOnly`), `URLFileProtection.complete`, exclusion des sauvegardes iCloud/iTunes, aucun fichier déchiffré persistant sur disque, transport HTTPS strict (`NSAllowsArbitraryLoads = false`), navigateur intégré éphémère verrouillé sur `allowedHosts`, rejet des PDF chiffrés par mot de passe et des fichiers DRM.
- **Contraintes de synchronisation** : tolérance totale au hors-ligne, fusion non destructive lors de l'appairage d'appareils déjà peuplés, résolution explicite en cas de divergence hors-ligne, zéro perte de données sur les coffres iOS existants.
- **Langues** : français (`fr`) par défaut ; localisation multilingue (anglais en plus du français) prévue à terme.
- **Terminologie produit (FR)** : *Bibliothèque*, *Sources*, *Statistiques*, *Réglages*, *Étagères*, *Sommaire*, *Marque-pages*, *Mode Kindle fluide*, *En pause*, *Libérer l'espace sur cet appareil*, *Supprimer partout*.
- **Hors périmètre confirmé** : comptes multi-utilisateurs ou bibliothèques partagées, lecteur web côté serveur, annotations manuscrites / surlignages persistants, OCR sur PDF scannés, contournement de DRM, clients macOS / Linux / Android, synchronisation iCloud/CloudKit ou cloud tiers.
- **Décisions encore ouvertes** : calendrier et périmètre exacts de la localisation anglaise.

## Brand Commitments

- **Nom et identifiant** : `Liseuse` (`com.galactl.liseuse`, dépôt `GalactL/LiseuseIOS`).
- **Voix et ton** : sobre, direct, factuel, en français courant, sans discours marketing ; messages d'état, d'erreur et de sécurité clairs et actionnables.
- **Actifs existants** : icône d'application dans `Liseuse/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`.
- **Continuité d'identité** : l'application iOS dispose déjà d'une identité d'interface implémentée dans `Liseuse/Sources/Theme/` ; la parité d'identité entre iOS et Windows est requise par la spécification multi-appareils.

## Evidence on Hand

- **Code et tests iOS** : `Liseuse/`, `LiseuseTests/`, `LiseuseUITests/`.
- **Documentation produit et installation** : `README.md`, `docs/TELECHARGER-ET-METTRE-A-JOUR-IPA.md`.
- **Spécifications d'ingénierie acceptées** : `docs/engineering/specs/2026-12-25-ios-pdf-liseuse.md`, `docs/engineering/specs/2027-01-01-windows-app-and-vps-sync.md`, et specs complémentaires dans `docs/engineering/specs/`.
- **Fixture de test du domaine public** : `LiseuseUITests/Fixtures/tour-du-monde-80-jours-public-domain.epub`.
- **Absences à ne jamais fabriquer** : aucun témoignage utilisateur, aucune mention presse, aucun chiffre d'utilisation ou benchmark public, aucune fiche App Store officielle ni tarification.

## Product Principles

1. **Lecture d'abord, zéro distraction** : l'interface s'efface au profit du livre ; chaque commande sert la continuité de lecture.
2. **Confidentialité par architecture** : les livres et statistiques restent locaux et chiffrés par défaut ; aucune télémétrie ni cloud tiers, et une synchronisation exclusivement auto-hébergée de bout en bout.
3. **Confort de lecture prolongée et nocturne** : la protection visuelle, la lisibilité en faible luminosité et le confort des longues sessions sont un pilier central du produit.
4. **Résilience hors-ligne et intégrité du coffre** : lecture, import et statistiques fonctionnent sans réseau ; les mises à jour `.ipa`, la synchronisation et l'éviction locale préservent toujours les données de l'utilisateur.
5. **Souveraineté multi-appareils sans friction** : fonctionner sur iOS par sideloading avec un compte Apple gratuit tout en offrant une expérience équivalente sur Windows.

## Accessibility & Inclusion

- **Confort visuel et nocturne** : filtre de protection visuelle ajustable (intensité et planification), modes de lecture adaptés aux environnements sombres, maintien de l'écran allumé pendant la lecture.
- **Accessibilité système iOS** : prise en charge de Dynamic Type (`dynamicTypeSize`), réduction des animations (`accessibilityReduceMotion`), réduction de la transparence (`accessibilityReduceTransparency` + réglage dédié), et option de police optimisée pour la lisibilité / dyslexie.
- **Inclusion linguistique** : français clair par défaut, avec ouverture prévue vers le multilingue (anglais à terme).
