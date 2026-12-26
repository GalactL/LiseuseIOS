# Liseuse — Aperçu interactif iPhone sous Windows

Cet outil lance un aperçu interactif iPhone de **Liseuse** directement dans votre navigateur Windows, **100 % localement** (aucun fichier EPUB ou PDF n’est envoyé sur Internet).

## Démarrage en un clic (Windows)

1. Assurez-vous que **Node.js (LTS)** est installé sur votre PC ([nodejs.org](https://nodejs.org/)).
2. Double-cliquez sur **`Lancer-Liseuse-Preview.bat`**.
3. Lors du premier lancement, les dépendances locales sont installées automatiquement, puis votre navigateur s’ouvre sur `http://127.0.0.1:4173`.
4. Fermez la fenêtre console (ou appuyez sur `Ctrl+C`) lorsque vous avez terminé.

## Commandes développeur

Depuis le dossier `preview/` :

```powershell
npm install
npm run dev      # Serveur local sur http://127.0.0.1:4173
npm test         # Suite de tests unitaires Vitest
npm run build    # Vérification TypeScript + build de production
```

## Synchronisation 1:1 avec SwiftUI

Les couleurs éditoriales, thèmes de lecture (`Papier`, `Sépia`, `Nuit`), limites typographiques EPUB et gabarits iPhone sont centralisés dans **`src/tokens/editorialTokens.ts`**, en miroir exact de `Liseuse/Sources/Theme/EditorialTheme.swift` et des feuilles de réglages SwiftUI. Toute retouche graphique validée dans l’aperçu peut ainsi être reportée directement dans l’application iOS.
