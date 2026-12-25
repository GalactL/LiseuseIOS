# Guide d'installation — Liseuse via AltStore Classic

Ce guide t'explique pas à pas comment télécharger **Liseuse** depuis GitHub Actions et l'installer (puis la rafraîchir) sur ton iPhone ou iPad avec **AltStore Classic**, **sans Mac** et **sans compte développeur Apple payant**.

---

## 1. Vue d'ensemble et prérequis

Avant de commencer, vérifie que tu disposes des éléments suivants :

- **iPhone ou iPad** sous **iOS 18.0 ou plus récent**.
- **PC Windows (10 ou 11)** avec :
  - **iTunes** et **iCloud** téléchargés directement depuis le site officiel d'Apple (ne pas utiliser les versions du Microsoft Store, car AltServer Windows en a besoin pour fonctionner).
  - **AltServer** installé et lancé sur le PC.
- **Un câble USB** (indispensable au moins pour la première installation et l'activation du mode développeur / la configuration initiale).
- **Le même réseau Wi-Fi** pour le PC Windows et l'iPhone/iPad (pour les installations et rafraîchissements sans fil par la suite).
- **Un compte Apple gratuit** (ton identifiant Apple habituel suffit ; aucun compte développeur payant n'est nécessaire).

> **Confidentialité & sécurité**
> Aucune donnée personnelle ni aucun mot de passe d'identifiant Apple n'est jamais stocké dans ce dépôt GitHub. Le fichier `Liseuse.ipa` produit par GitHub Actions est non signé : la signature est effectuée localement par **AltServer** / **AltStore** directement sur ton propre poste et ton appareil.

---

## 2. Pourquoi Liseuse est conçue pour AltStore Classic (limite des 3 App IDs)

Avec un compte Apple gratuit, Apple impose deux limites :
- **3 applications actives** maximum en même temps sur ton appareil (en comptant AltStore lui-même).
- **10 App IDs** maximum enregistrés sur une période de **7 jours**.

Pour respecter ces limites, **Liseuse** est construite comme une **cible unique sans extension iOS** (pas de *Share Extension* ni de *Widget*). Elle ne consomme donc qu'**1 seul App ID** : avec AltStore (1) et Liseuse (1) installés, il te reste **1 emplacement disponible** pour une autre application.

*(Tu peux tout de même importer des PDF depuis d'autres apps grâce à l'option iOS « Ouvrir dans Liseuse », gérée directement par l'application principale.)*

---

## 3. Étape 1 — Télécharger `Liseuse.ipa` depuis GitHub Actions

1. Ouvre le dépôt GitHub **`GalactL/LiseuseIOS`** dans ton navigateur.
2. Clique sur l'onglet **Actions**.
3. Dans la liste à gauche, sélectionne le workflow **`Build iOS AltStore (.ipa)`**.
4. Clique sur la **dernière exécution verte** (réussie).
   - *Si aucune exécution récente n'est disponible, clique sur le bouton **Run workflow** pour en lancer une manuellement.*
5. Descends jusqu'à la section **Artifacts**, puis clique sur **`Liseuse-ipa`** pour télécharger l'archive `.zip`.
6. **Décompresse** le fichier `.zip` pour récupérer **`Liseuse.ipa`**.

---

## 4. Étape 2 — Installer sur iPhone / iPad

Vérifie qu'**AltServer** est bien lancé sur ton PC Windows (icône en forme de losange dans la zone de notification, près de l'horloge).

### Option A — Depuis l'iPhone (recommandé une fois AltStore installé)

1. Transfère **`Liseuse.ipa`** dans l'app **Fichiers** de ton iPhone/iPad (ou télécharge-le et décompresse-le directement depuis Safari).
2. Assure-toi que ton PC Windows avec AltServer est allumé et connecté au **même Wi-Fi** (ou branche l'iPhone en USB).
3. Ouvre **AltStore** sur ton iPhone/iPad.
4. Va dans l'onglet **My Apps**.
5. Appuie sur le bouton **`+`** en haut à gauche.
6. Sélectionne **`Liseuse.ipa`**, puis laisse AltStore installer et signer l'application.

### Option B — Depuis Windows via AltServer

1. Branche ton iPhone/iPad au PC en USB (ou assure-toi qu'il est visible en Wi-Fi).
2. Maintiens la touche **`Maj` (Shift)** enfoncée et clique sur l'icône **AltServer** dans la zone de notification Windows.
3. Choisis **Sideload .ipa**.
4. Sélectionne ton **iPhone/iPad**.
5. Choisis le fichier **`Liseuse.ipa`**.
6. Saisis ton identifiant Apple (compte gratuit) et ton mot de passe si demandé pour lancer la signature locale.

### Première installation uniquement (iOS 18+)

Si c'est la première fois que tu installes une application via AltStore sur cet appareil :
- **Activer le Mode développeur** : ouvre **`Réglages > Confidentialité et sécurité > Mode développeur`**, active-le et redémarre l'iPhone/iPad lorsque c'est proposé.
- **Faire confiance au certificat** : si iOS indique que le développeur n'est pas approuvé, va dans **`Réglages > Général > VPN et gestion de l'appareil`**, sélectionne ton identifiant Apple, puis appuie sur **Faire confiance**.

---

## 5. Étape 3 — Rafraîchir l'application tous les 7 jours

Avec un compte Apple gratuit, les applications installées par sideloading expirent au bout de **7 jours**.

Pour garder Liseuse active :
1. Assure-toi qu'**AltServer** tourne sur ton PC Windows, connecté au **même Wi-Fi** que ton iPhone/iPad.
2. Ouvre **AltStore** sur ton iPhone/iPad.
3. Va dans l'onglet **My Apps** et appuie sur **Refresh All** (AltStore peut aussi le faire automatiquement en arrière-plan lorsque le PC et l'iPhone sont sur le même Wi-Fi).

> **Tes livres sont en sécurité**
> Rafraîchir Liseuse — ou installer une nouvelle version de **`Liseuse.ipa`** **par-dessus** l'application existante **sans la supprimer** — conserve tous tes livres importés, tes étagères, tes marque-pages et ta progression de lecture.

---

## 6. Dépannage rapide

- **AltServer introuvable en Wi-Fi**
  - Vérifie qu'AltServer est bien ouvert sur le PC Windows.
  - Vérifie que le **pare-feu Windows** autorise AltServer sur ton réseau privé.
  - Ouvre **iTunes**, branche ton iPhone/iPad en USB et vérifie que l'option **Synchroniser avec cet iPhone en Wi-Fi** est cochée (puis applique).
  - En cas de doute, branche simplement le **câble USB** pour l'installation ou le rafraîchissement.

- **Erreur de limite d'App IDs ou d'applications actives**
  - Avec un compte Apple gratuit, tu es limité à **3 applications actives** simultanément.
  - Dans **AltStore > My Apps**, désactive temporairement une autre application pour libérer un emplacement, puis réessaie d'installer Liseuse.
  - Si tu as dépassé les **10 App IDs sur 7 jours**, attends que les plus anciens expirent (tu peux voir leur date d'expiration dans **AltStore > My Apps > View App IDs**).

- **Mode développeur absent ou non activé (iOS 18+)**
  - L'option apparaît dans **`Réglages > Confidentialité et sécurité > Mode développeur`** uniquement après une première tentative d'installation d'une app via AltStore/AltServer.
  - Pense à bien redémarrer l'iPhone/iPad et à confirmer l'activation à l'écran d'accueil après le redémarrage.
