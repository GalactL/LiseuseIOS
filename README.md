# Liseuse

Liseuse **EPUB et PDF** minimaliste, chiffrée et 100 % locale pour **iPhone / iPad (iOS 18.0+)** et **Windows**, avec synchronisation chiffrée de bout en bout (E2EE) optionnelle sur votre propre serveur VPS. Aucune télémétrie, cible iOS unique (1 seul App ID).

## Fonctionnalités

- **Application iOS 18+ (SwiftUI)** : interface Liquid Glass, bibliothèque locale chiffrée, lecteur EPUB & PDF façon Kindle (*Papier*, *Sépia*, *Nuit*), dictionnaire hors-ligne, statistiques locales et sources web sécurisées.
- **Application Windows (Tauri / Rust + React)** : même bibliothèque locale chiffrée et expérience de lecture sur bureau, distribuée en installateurs `.exe` (NSIS) et `.msi`.
- **Synchronisation E2EE auto-hébergée (optionnelle)** : serveur léger (`sync-server/`) déployable sur votre propre VPS via Docker, sans accès en clair à vos livres ni à votre progression.

---

## Prérequis pour l'installation sur iOS

- Un iPhone ou iPad sous **iOS 18.0 ou supérieur**.
- Un **compte Apple gratuit** (aucun compte Apple Developer payant n'est nécessaire).

---

## Méthode 1 — Installer le fichier `.ipa` (sideloading)

Les versions stables (`vX.Y.Z`) publient un fichier `Liseuse.ipa` non signé dans les [releases GitHub](https://github.com/GalactL/LiseuseIOS/releases/latest) *(les builds de test au fil de `main` sont disponibles sur la pré-version `dev`)* :

1. Téléchargez **`Liseuse.ipa`** depuis la [dernière release GitHub](https://github.com/GalactL/LiseuseIOS/releases/latest).
2. Installez le fichier avec votre outil de sideloading préféré :
   - **Sideloadly** (Windows / macOS) : branchez l'iPhone/iPad, glissez `Liseuse.ipa` dans Sideloadly, saisissez votre identifiant Apple et cliquez sur **Start**.
   - **SideStore** (iPhone / iPad) : dans l'onglet *My Apps*, appuyez sur **`+`** et sélectionnez `Liseuse.ipa`.

### Première ouverture sur iPhone / iPad

Lors de la toute première installation hors App Store, iOS demande deux autorisations système :

1. **Activer le Mode développeur** :
   - Ouvrez **Réglages → Confidentialité et sécurité → Mode développeur**.
   - Activez l'option puis confirmez le redémarrage de l'appareil.
2. **Faire confiance au certificat de signature** *(si iOS affiche « Développeur d'entreprise / non approuvé »)* :
   - Ouvrez **Réglages → Général → VPN et gestion de l'appareil**.
   - Touchez votre identifiant Apple sous *App de développement*, puis **Faire confiance**.

### Renouvellement tous les 7 jours (compte Apple gratuit)

Avec un compte Apple gratuit, les applications installées par sideloading expirent au bout de **7 jours** :

- Renouvelez la signature au moins une fois par semaine via **Sideloadly** (auto-refresh Wi-Fi ou USB) ou **SideStore** (*My Apps → Refresh All*).
- Le renouvellement et les mises à jour **conservent intacte toute votre bibliothèque chiffrée**, vos marque-pages et vos statistiques (ne désinstallez pas l'application avant de rafraîchir).

---

## Méthode 2 — Compiler et installer depuis Xcode (macOS)

Pour compiler directement depuis les sources sur un Mac :

- **Prérequis** : macOS avec **Xcode 26+** (ou Xcode 16+) et **XcodeGen** (`brew install xcodegen`).

```bash
git clone https://github.com/GalactL/LiseuseIOS.git
cd LiseuseIOS
xcodegen generate --spec project.yml
open Liseuse.xcodeproj
```

1. Dans Xcode, sélectionnez la cible **Liseuse** → onglet **Signing & Capabilities** → choisissez votre **Team** (compte Apple personnel) et adaptez le *Bundle Identifier* si nécessaire.
2. Branchez votre iPhone/iPad (iOS 18.0+), sélectionnez-le comme destination puis lancez avec **`⌘R`**.

---

## Installation sur Windows

### Méthode 1 — Installer depuis GitHub Releases (recommandée)

Les versions stables (`vX.Y.Z`) publient des installateurs Windows (`.exe` NSIS et `.msi`) dans les [releases GitHub](https://github.com/GalactL/LiseuseIOS/releases/latest) *(et sur la pré-version `dev` pour les builds de test de `main`)*. Téléchargez l'installateur et lancez-le.

### Méthode 2 — Compiler en local (Windows 10/11)

- **Prérequis** : **Node.js 20+**, **pnpm**, **Rust** (`rustup`) et **WebView2**.

```bash
cd windows
pnpm install
pnpm tauri build
```

---

## Serveur de synchronisation VPS (optionnel)

Pour synchroniser votre bibliothèque chiffrée de bout en bout entre iOS et Windows via votre propre VPS Linux (Docker Compose + HTTPS automatique Caddy), suivez le guide dédié : [sync-server/README.md](sync-server/README.md).

---

## Structure du dépôt et branches

- **`Liseuse/` & `LiseuseTests/`** : application iOS 18+ et tests unitaires / captures d'écran.
- **`windows/`** : application desktop Windows (Tauri + React + Rust).
- **`sync-server/` & `sync-protocol/`** : serveur de synchronisation E2EE auto-hébergé et spécification/vecteurs cryptographiques partagés.
- **`main`** : branche principale unique réunissant iOS, Windows et le serveur de synchronisation, avec pipelines CI filtrés par dossier (build de `Liseuse.ipa`, installateurs Windows, tests et vérification Docker).
- **`windows-simulation`** : branche séparée contenant l'ancien simulateur web iPhone de développement (`preview/`).
- **Convention de développement** : branches courtes nommées `ios/<sujet>`, `win/<sujet>` ou `sync/<sujet>`, mergées dans `main` puis supprimées.
- **Versioning & Releases** : versions stables SemVer unifiées (`vX.Y.Z`, iOS + Windows ensemble) publiées à la demande via le workflow **Publish Release**, plus une pré-version glissante `dev` mise à jour automatiquement à chaque push sur `main`. Le serveur de synchronisation (`sync-server/`) est versionné indépendamment selon le protocole `v1`.
