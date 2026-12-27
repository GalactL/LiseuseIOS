# Liseuse

Liseuse **EPUB et PDF** minimaliste, chiffrée et 100 % locale pour iPhone et iPad (**iOS 18.0+**), conçue pour **AltStore Classic** (cible unique, 1 seul App ID, aucune télémétrie).

## Fonctionnalités

- **Interface iOS Liquid Glass** : barre d'onglets flottante navigable par balayage, synchronisation clair/sombre, mode *verre réduit* et filtre de protection visuelle.
- **Bibliothèque locale chiffrée** : import depuis *Fichiers* ou *Partager*, étagères personnalisées, sélection multiple, favoris, filtres et miniatures stockés uniquement sur l'appareil.
- **Lecteur EPUB & PDF façon Kindle** : thèmes *Papier*, *Sépia* et *Nuit*, réglages typographiques (EPUB), recadrage des marges (PDF), mode double page sur iPad en paysage, double-tap pour le HUD et reprise exacte.
- **Confort de lecture** : dictionnaire hors-ligne intégré, temps de lecture restant estimé (masquable en un geste), marque-pages, sommaire hiérarchique, recherche plein texte avec surbrillance et statistiques locales (temps actif et série de jours).
- **Sources web sécurisées** : accès rapide aux catalogues publics (ex. Internet Archive) et sites HTTPS autorisés dans un navigateur cloisonné.

---

## Prérequis pour l'installation sur iOS

- Un iPhone ou iPad sous **iOS 18.0 ou supérieur**.
- Un **compte Apple gratuit** (aucun compte Apple Developer payant n'est nécessaire).

---

## Méthode 1 (recommandée) — Installer via AltStore Classic

Ajoutez la source officielle **une seule fois** dans **AltStore Classic** pour installer Liseuse et recevoir les futures mises à jour en 1 tap :

```text
https://raw.githubusercontent.com/GalactL/LiseuseIOS/altstore/altstore-source.json
```

### Étapes

1. **Installer AltStore Classic** sur votre iPhone ou iPad :
   - Sur **Windows ou macOS** : installez [AltServer](https://altstore.io/) sur votre ordinateur, connectez votre iPhone/iPad en USB et installez AltStore Classic.
   - En **Union européenne** : si vous utilisez déjà **AltStore PAL**, vous pouvez installer **AltStore Classic** directement depuis AltStore PAL (ou via AltServer sur ordinateur).
2. Ouvrez **AltStore Classic** sur votre iPhone/iPad.
3. Allez dans l'onglet **Sources** → appuyez sur **`+`** en haut à droite.
4. Collez l'URL de la source ci-dessus et validez.
5. Touchez **Liseuse** puis **Install** (connectez-vous avec votre identifiant Apple si AltStore le demande pour signer l'application localement).

---

## Méthode 2 — Installer manuellement le fichier `.ipa`

Chaque mise à jour publiée sur `main` génère automatiquement un fichier `Liseuse.ipa` non signé prêt pour le sideloading :

1. Téléchargez **`Liseuse.ipa`** depuis la [dernière release GitHub](https://github.com/GalactL/LiseuseIOS/releases/latest).
2. Installez le fichier avec votre outil préféré :
   - **AltStore Classic** : dans *My Apps*, appuyez sur **`+`** en haut à gauche et sélectionnez `Liseuse.ipa`.
   - **SideStore** : même principe depuis l'onglet *My Apps* → **`+`**.
   - **Sideloadly** (Windows / macOS) : branchez l'iPhone/iPad, glissez `Liseuse.ipa` dans Sideloadly et cliquez sur **Start**.

---

## Première ouverture sur iPhone / iPad

Lors de la toute première installation hors App Store, iOS demande deux autorisations système :

1. **Activer le Mode développeur** :
   - Ouvrez **Réglages → Confidentialité et sécurité → Mode développeur**.
   - Activez l'option puis confirmez le redémarrage de l'appareil.
2. **Faire confiance au certificat de signature** *(si iOS affiche « Développeur d'entreprise / non approuvé »)* :
   - Ouvrez **Réglages → Général → VPN et gestion de l'appareil**.
   - Touchez votre identifiant Apple sous *App de développement*, puis **Faire confiance**.

---

## Renouvellement tous les 7 jours (compte Apple gratuit)

Avec un compte Apple gratuit, les applications installées par sideloading expirent au bout de **7 jours** :

- Ouvrez **AltStore Classic → My Apps → Refresh All** au moins une fois par semaine (en Wi-Fi avec AltServer lancé sur votre ordinateur, ou via Remote AltServer sur AltStore Classic 2.3+).
- Le renouvellement et les mises à jour **conservent intacte toute votre bibliothèque chiffrée**, vos marque-pages et vos statistiques (ne désinstallez pas l'application avant de rafraîchir).

---

## Méthode 3 — Compiler et installer depuis Xcode (macOS)

Pour compiler directement depuis les sources sur un Mac :

- **Prérequis** : macOS avec **Xcode 16+** et **XcodeGen** (`brew install xcodegen`).

```bash
git clone https://github.com/GalactL/LiseuseIOS.git
cd LiseuseIOS
xcodegen generate --spec project.yml
open Liseuse.xcodeproj
```

1. Dans Xcode, sélectionnez la cible **Liseuse** → onglet **Signing & Capabilities** → choisissez votre **Team** (compte Apple personnel) et adaptez le *Bundle Identifier* si nécessaire.
2. Branchez votre iPhone/iPad (iOS 18.0+), sélectionnez-le comme destination puis lancez avec **`⌘R`**.

---

## Branches du dépôt

- **`main`** : code source de l'application iOS uniquement et pipeline de build/publication automatique du fichier `Liseuse.ipa` (les captures d'écran iOS restent disponibles à la demande via le workflow manuel *Capture iOS Screenshots (Manual)*).
- **`windows-simulation`** : simulateur interactif de l'application pour Windows 11 (`preview/`).
- **`altstore`** : flux `altstore-source.json` mis à jour automatiquement pour AltStore Classic.
