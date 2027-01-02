# Serveur de synchronisation Liseuse (auto-hébergé, chiffrement de bout en bout)

Ce dossier contient le serveur de synchronisation personnel de **Liseuse** (protocole v1), pensé pour être déployé simplement sur un VPS Linux avec **Docker Compose** et **HTTPS automatique (Let's Encrypt via Caddy)**.

## Sécurité et zéro-connaissance

- **Chiffrement de bout en bout (E2EE)** : vos livres (PDF/EPUB), couvertures, titres, auteurs, positions de lecture, marque-pages et statistiques sont chiffrés sur votre iPhone/iPad et votre PC Windows **avant** d'être envoyés au VPS.
- **Deux secrets distincts** :
  1. **`LISEUSE_ACCESS_TOKEN`** (configuré sur le VPS) : jeton d'accès qui protège l'API HTTP contre les inconnus.
  2. **Clé secrète de chiffrement** (créée dans l'application Liseuse) : sert à chiffrer/déchiffrer vos données localement. **Elle ne quitte jamais vos appareils et n'est jamais enregistrée sur le VPS.**

---

## Prérequis

- Un VPS Linux (Ubuntu, Debian, etc.) avec **Docker** et **Docker Compose** (`docker compose version`).
- Un nom de domaine ou sous-domaine (par exemple `sync.votredomaine.fr`).
- Les ports **80** et **443** ouverts dans le pare-feu du VPS (indispensables pour que Caddy obtienne automatiquement le certificat HTTPS Let's Encrypt).

---

## Installation étape par étape

### 1. Configurer le DNS de votre domaine

Chez votre hébergeur DNS, créez un enregistrement pour votre sous-domaine :

- **Type `A`** : `sync.votredomaine.fr` → adresse IPv4 publique de votre VPS.
- *(Optionnel)* **Type `AAAA`** : `sync.votredomaine.fr` → adresse IPv6 de votre VPS.

Attendez quelques minutes que la propagation DNS soit active.

### 2. Copier les fichiers sur votre VPS

Connectez-vous en SSH à votre VPS, puis récupérez le dossier `sync-server/` (via `git clone` ou copie directe) et placez-vous dedans :

```bash
cd sync-server
```

### 3. Générer un jeton d'accès robuste

Générez un jeton aléatoire de 64 caractères (minimum 32 caractères exigés en production) :

```bash
openssl rand -hex 32
```

*(Alternative sans OpenSSL : `node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"`)*

Conservez ce jeton : vous le collerez dans `.env` sur le VPS ainsi que dans **Réglages → Synchronisation** dans Liseuse.

### 4. Créer `.env` et `Caddyfile`

Copiez les modèles fournis :

```bash
cp .env.example .env
cp Caddyfile.example Caddyfile
chmod 600 .env
```

Ouvrez `.env` avec votre éditeur préféré (`nano .env`) et renseignez :

```env
SYNC_DOMAIN=sync.votredomaine.fr
LISEUSE_ACCESS_TOKEN=<collez_ici_le_jeton_genere_a_l_etape_3>
```

Les autres variables (`MAX_BLOB_BYTES`, `RATE_LIMIT_*`, `ORPHAN_BLOB_GRACE_SECONDS`) disposent déjà de valeurs par défaut sûres et n'ont généralement pas besoin d'être modifiées.

### 5. Démarrer le serveur avec Docker Compose

```bash
docker compose up -d --build
```

Caddy va automatiquement demander et installer un certificat TLS Let's Encrypt pour `SYNC_DOMAIN`, puis relayer le trafic HTTPS vers `liseuse-sync` sur le réseau interne Docker (le port `8787` n'est jamais exposé publiquement).

### 6. Vérifier que le serveur répond en HTTPS

Depuis votre ordinateur ou le VPS :

```bash
curl https://sync.votredomaine.fr/v1/health
```

Réponse attendue :

```json
{"status":"ok","protocolVersion":1}
```

Vous pouvez maintenant ouvrir **Liseuse** (sur iOS ou Windows), aller dans **Réglages → Synchronisation**, et saisir :
- **Adresse du serveur** : `https://sync.votredomaine.fr`
- **Jeton d'accès** : la valeur de `LISEUSE_ACCESS_TOKEN`
- **Clé secrète de chiffrement** : laissez Liseuse la générer lors de la première configuration (ou saisissez votre phrase secrète), puis sauvegardez-la précieusement dans votre gestionnaire de mots de passe.

---

## Exploitation courante

### Consulter les journaux

```bash
docker compose logs -f
```

Aucun jeton ni donnée en clair n'est inscrit dans les journaux.

### Sauvegarder vos données

Toutes les données (base SQLite `sync.db` + fichiers chiffrés dans `blobs/`) vivent dans le volume Docker `liseuse_data` et sont déjà chiffrées de bout en bout. Pour créer une archive de sauvegarde propre :

```bash
docker compose stop liseuse-sync
docker run --rm \
  -v sync-server_liseuse_data:/data:ro \
  -v "$(pwd)":/backup \
  alpine tar czf "/backup/liseuse-sync-backup-$(date +%Y%m%d).tar.gz" -C /data .
docker compose start liseuse-sync
```

*(Vérifiez le nom exact du volume avec `docker volume ls | grep liseuse_data` si votre dossier ne s'appelle pas `sync-server`.)*

### Mettre à jour le serveur

```bash
git pull
docker compose up -d --build
```

### Développement et tests locaux (Node.js 24+)

```bash
pnpm install
pnpm run typecheck
pnpm run build
pnpm test
```
