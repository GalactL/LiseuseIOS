use aes_gcm::{
    aead::{Aead, KeyInit, Payload},
    Aes256Gcm, Nonce,
};
use base64::{
    engine::general_purpose::{STANDARD as BASE64_STANDARD, URL_SAFE_NO_PAD as BASE64_URL_NO_PAD},
    Engine as _,
};
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use pbkdf2::pbkdf2_hmac;
use rand::{rngs::OsRng, RngCore};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use thiserror::Error;
use unicode_normalization::UnicodeNormalization;
use url::Url;
use zeroize::{Zeroize, ZeroizeOnDrop};

pub const PROTOCOL_VERSION: u32 = 1;
pub const KDF_ALGORITHM: &str = "pbkdf2-hmac-sha256";
pub const PRODUCTION_KDF_ITERATIONS: u32 = 600_000;
pub const MIN_KDF_ITERATIONS: u32 = 600_000;
pub const MAX_KDF_ITERATIONS: u32 = 10_000_000;
pub const KDF_DK_LEN: usize = 32;
pub const VAULT_SALT_LEN: usize = 32;
pub const AES_KEY_LEN: usize = 32;
pub const AES_NONCE_LEN: usize = 12;
pub const AES_TAG_LEN: usize = 16;
pub const AEAD_MIN_COMBINED_LEN: usize = AES_NONCE_LEN + AES_TAG_LEN;

pub const SENTINEL_INFO: &str = "liseuse:sync:v1:sentinel";
pub const RECORD_INFO: &str = "liseuse:sync:v1:record";
pub const BLOB_INFO: &str = "liseuse:sync:v1:blob";
pub const BLOB_ID_INFO: &str = "liseuse:sync:v1:blob-id";

pub const SENTINEL_AAD: &str = "liseuse:sync:v1:sentinel";
pub const SENTINEL_MAGIC: &str = "liseuse-sync-vault-v1";

type HmacSha256 = Hmac<Sha256>;

#[derive(Debug, Error)]
pub enum CryptoError {
    #[error("Clé secrète vide ou invalide")]
    EmptySecretKey,
    #[error("Sel de coffre invalide (32 octets requis)")]
    InvalidSaltLength,
    #[error("Paramètres KDF hors limites ({0})")]
    InvalidKdfParams(String),
    #[error("Échec de dérivation HKDF")]
    HkdfFailed,
    #[error("Chiffrement AEAD échoué")]
    EncryptFailed,
    #[error("Déchiffrement AEAD échoué ou données altérées")]
    DecryptFailed,
    #[error("Données chiffrées trop courtes")]
    CiphertextTooShort,
    #[error("Encodage Base64 invalide")]
    InvalidBase64,
    #[error("Clé secrète incorrecte")]
    SentinelMismatch,
    #[error("Paramètre blobId invalide: {0}")]
    InvalidBlobIdInput(String),
    #[error("URL de serveur de synchronisation invalide: {0}")]
    InvalidServerUrl(String),
    #[error("URI d'appairage invalide: {0}")]
    InvalidPairingUri(String),
}

#[derive(Clone, Zeroize, ZeroizeOnDrop)]
pub struct SyncSubkeys {
    pub sentinel_key: [u8; AES_KEY_LEN],
    pub record_key: [u8; AES_KEY_LEN],
    pub blob_key: [u8; AES_KEY_LEN],
    pub blob_id_key: [u8; AES_KEY_LEN],
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct SentinelPlaintext {
    pub v: u32,
    pub magic: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PairingBundle {
    pub v: u32,
    pub server_url: String,
    pub access_token: String,
    pub sync_secret_key: String,
}

pub fn generate_random_bytes<const N: usize>() -> [u8; N] {
    let mut buf = [0u8; N];
    OsRng.fill_bytes(&mut buf);
    buf
}

pub fn generate_sync_secret_key() -> String {
    let bytes = generate_random_bytes::<32>();
    BASE64_URL_NO_PAD.encode(bytes)
}

pub fn sha256_hex(data: &[u8]) -> String {
    let digest = Sha256::digest(data);
    hex::encode(digest)
}

pub fn is_valid_lowercase_hex_64(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

pub fn is_valid_lowercase_uuid(s: &str) -> bool {
    if s.len() != 36 {
        return false;
    }
    let bytes = s.as_bytes();
    for (idx, &b) in bytes.iter().enumerate() {
        if matches!(idx, 8 | 13 | 18 | 23) {
            if b != b'-' {
                return false;
            }
        } else if !matches!(b, b'0'..=b'9' | b'a'..=b'f') {
            return false;
        }
    }
    true
}

/// Trim leading/trailing ASCII whitespace (`0x20`, `0x09`, `0x0A`, `0x0C`, `0x0D`) and NFC-normalize.
pub fn normalize_sync_secret_key(secret: &str) -> String {
    secret
        .trim_matches(|c: char| matches!(c, ' ' | '\t' | '\n' | '\x0C' | '\r'))
        .nfc()
        .collect()
}

pub fn validate_kdf_params(algorithm: &str, iterations: u32, dk_len: usize) -> Result<(), CryptoError> {
    if algorithm != KDF_ALGORITHM {
        return Err(CryptoError::InvalidKdfParams(format!(
            "unsupported algorithm: {algorithm}"
        )));
    }
    if dk_len != KDF_DK_LEN {
        return Err(CryptoError::InvalidKdfParams(format!(
            "unsupported dkLen: {dk_len}"
        )));
    }
    if !(MIN_KDF_ITERATIONS..=MAX_KDF_ITERATIONS).contains(&iterations) {
        return Err(CryptoError::InvalidKdfParams(format!(
            "iterations out of bounds: {iterations}"
        )));
    }
    Ok(())
}

/// Production master key derivation enforcing `600_000 <= iterations <= 10_000_000`.
pub fn derive_master_key(
    sync_secret_key: &str,
    vault_salt: &[u8],
    iterations: u32,
) -> Result<[u8; AES_KEY_LEN], CryptoError> {
    validate_kdf_params(KDF_ALGORITHM, iterations, KDF_DK_LEN)?;
    derive_master_key_with_iterations(sync_secret_key, vault_salt, iterations)
}

/// Configurable iteration helper (used internally and for fast 1,000-iteration golden vector / unit tests).
pub fn derive_master_key_with_iterations(
    sync_secret_key: &str,
    vault_salt: &[u8],
    iterations: u32,
) -> Result<[u8; AES_KEY_LEN], CryptoError> {
    if iterations == 0 || iterations > MAX_KDF_ITERATIONS {
        return Err(CryptoError::InvalidKdfParams(format!(
            "invalid iterations: {iterations}"
        )));
    }
    if vault_salt.len() != VAULT_SALT_LEN {
        return Err(CryptoError::InvalidSaltLength);
    }
    let normalized = normalize_sync_secret_key(sync_secret_key);
    if normalized.is_empty() {
        return Err(CryptoError::EmptySecretKey);
    }
    let mut master_key = [0u8; AES_KEY_LEN];
    pbkdf2_hmac::<Sha256>(normalized.as_bytes(), vault_salt, iterations, &mut master_key);
    Ok(master_key)
}

pub fn derive_subkeys(
    master_key: &[u8; AES_KEY_LEN],
    vault_salt: &[u8],
) -> Result<SyncSubkeys, CryptoError> {
    if vault_salt.len() != VAULT_SALT_LEN {
        return Err(CryptoError::InvalidSaltLength);
    }
    let hk = Hkdf::<Sha256>::new(Some(vault_salt), master_key);
    let mut sentinel_key = [0u8; AES_KEY_LEN];
    let mut record_key = [0u8; AES_KEY_LEN];
    let mut blob_key = [0u8; AES_KEY_LEN];
    let mut blob_id_key = [0u8; AES_KEY_LEN];

    hk.expand(SENTINEL_INFO.as_bytes(), &mut sentinel_key)
        .map_err(|_| CryptoError::HkdfFailed)?;
    hk.expand(RECORD_INFO.as_bytes(), &mut record_key)
        .map_err(|_| CryptoError::HkdfFailed)?;
    hk.expand(BLOB_INFO.as_bytes(), &mut blob_key)
        .map_err(|_| CryptoError::HkdfFailed)?;
    hk.expand(BLOB_ID_INFO.as_bytes(), &mut blob_id_key)
        .map_err(|_| CryptoError::HkdfFailed)?;

    Ok(SyncSubkeys {
        sentinel_key,
        record_key,
        blob_key,
        blob_id_key,
    })
}

pub fn derive_blob_id(
    blob_id_key: &[u8; AES_KEY_LEN],
    kind: &str,
    sha256_hex_input: &str,
) -> Result<String, CryptoError> {
    if kind != "book" && kind != "thumbnail" {
        return Err(CryptoError::InvalidBlobIdInput(format!(
            "unsupported blob kind: {kind}"
        )));
    }
    if !is_valid_lowercase_hex_64(sha256_hex_input) {
        return Err(CryptoError::InvalidBlobIdInput(
            "sha256 must be 64 lowercase hex chars".into(),
        ));
    }
    let message = format!("{kind}:{sha256_hex_input}");
    let mut mac =
        <HmacSha256 as Mac>::new_from_slice(blob_id_key).map_err(|_| CryptoError::HkdfFailed)?;
    mac.update(message.as_bytes());
    let tag = mac.finalize().into_bytes();
    Ok(hex::encode(tag))
}

pub fn encode_base64_standard(data: &[u8]) -> String {
    BASE64_STANDARD.encode(data)
}

/// Strict RFC 4648 4-character-quantum standard Base64 decoder.
pub fn decode_base64_standard_strict(input: &str) -> Result<Vec<u8>, CryptoError> {
    if input.is_empty() || input.len() % 4 != 0 {
        return Err(CryptoError::InvalidBase64);
    }
    if !input
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/' | b'='))
    {
        return Err(CryptoError::InvalidBase64);
    }
    let decoded = BASE64_STANDARD
        .decode(input.as_bytes())
        .map_err(|_| CryptoError::InvalidBase64)?;
    // Re-encode check ensures canonical padding and zero trailing bits.
    if BASE64_STANDARD.encode(&decoded) != input {
        return Err(CryptoError::InvalidBase64);
    }
    Ok(decoded)
}

pub fn aead_seal_with_nonce(
    key: &[u8; AES_KEY_LEN],
    nonce_bytes: &[u8; AES_NONCE_LEN],
    plaintext: &[u8],
    aad: &[u8],
) -> Result<Vec<u8>, CryptoError> {
    let cipher = Aes256Gcm::new_from_slice(key).map_err(|_| CryptoError::EncryptFailed)?;
    let nonce = Nonce::from_slice(nonce_bytes);
    let ciphertext_and_tag = cipher
        .encrypt(
            nonce,
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| CryptoError::EncryptFailed)?;
    let mut combined = Vec::with_capacity(AES_NONCE_LEN + ciphertext_and_tag.len());
    combined.extend_from_slice(nonce_bytes);
    combined.extend_from_slice(&ciphertext_and_tag);
    Ok(combined)
}

pub fn aead_seal(
    key: &[u8; AES_KEY_LEN],
    plaintext: &[u8],
    aad: &[u8],
) -> Result<Vec<u8>, CryptoError> {
    let nonce = generate_random_bytes::<AES_NONCE_LEN>();
    aead_seal_with_nonce(key, &nonce, plaintext, aad)
}

pub fn aead_open(
    key: &[u8; AES_KEY_LEN],
    combined: &[u8],
    aad: &[u8],
) -> Result<Vec<u8>, CryptoError> {
    if combined.len() < AEAD_MIN_COMBINED_LEN {
        return Err(CryptoError::CiphertextTooShort);
    }
    let (nonce_bytes, ciphertext_and_tag) = combined.split_at(AES_NONCE_LEN);
    let cipher = Aes256Gcm::new_from_slice(key).map_err(|_| CryptoError::DecryptFailed)?;
    let nonce = Nonce::from_slice(nonce_bytes);
    cipher
        .decrypt(
            nonce,
            Payload {
                msg: ciphertext_and_tag,
                aad,
            },
        )
        .map_err(|_| CryptoError::DecryptFailed)
}

pub fn record_aad(entity_type: &str, entity_id: &str, change_id: &str) -> String {
    format!(
        "liseuse:sync:v1:record:{}:{}:{}",
        entity_type,
        entity_id.to_ascii_lowercase(),
        change_id.to_ascii_lowercase()
    )
}

pub fn blob_aad(blob_id: &str) -> String {
    format!("liseuse:sync:v1:blob:{}", blob_id.to_ascii_lowercase())
}

pub fn encrypt_sentinel(sentinel_key: &[u8; AES_KEY_LEN]) -> Result<String, CryptoError> {
    let plaintext = serde_json::to_vec(&SentinelPlaintext {
        v: PROTOCOL_VERSION,
        magic: SENTINEL_MAGIC.to_string(),
    })
    .map_err(|_| CryptoError::EncryptFailed)?;
    let combined = aead_seal(sentinel_key, &plaintext, SENTINEL_AAD.as_bytes())?;
    Ok(encode_base64_standard(&combined))
}

pub fn verify_sentinel(
    sentinel_key: &[u8; AES_KEY_LEN],
    sentinel_ciphertext_base64: &str,
) -> Result<(), CryptoError> {
    let combined = decode_base64_standard_strict(sentinel_ciphertext_base64)?;
    let plaintext = aead_open(sentinel_key, &combined, SENTINEL_AAD.as_bytes())
        .map_err(|_| CryptoError::SentinelMismatch)?;
    let parsed: SentinelPlaintext =
        serde_json::from_slice(&plaintext).map_err(|_| CryptoError::SentinelMismatch)?;
    if parsed.v != PROTOCOL_VERSION || parsed.magic != SENTINEL_MAGIC {
        return Err(CryptoError::SentinelMismatch);
    }
    Ok(())
}

/// Dedicated HTTPS-only validator for Liseuse Sync Server URLs (distinct from WebSources public-IP rule).
/// Rejects `http://`, `@`, `?`, `#`, whitespace, control chars, embedded credentials.
/// Normalizes scheme/host lowercase and strips trailing slashes.
pub fn validate_sync_server_url(raw: &str) -> Result<String, CryptoError> {
    let trimmed = raw.trim();
    if trimmed.len() < 9 || trimmed.len() > 2048 {
        return Err(CryptoError::InvalidServerUrl(
            "longueur d'URL invalide".into(),
        ));
    }
    if trimmed.bytes().any(|b| b <= 0x20 || b == 0x7F) {
        return Err(CryptoError::InvalidServerUrl(
            "espaces ou caractères de contrôle interdits".into(),
        ));
    }
    if trimmed.contains('@') || trimmed.contains('?') || trimmed.contains('#') {
        return Err(CryptoError::InvalidServerUrl(
            "caractères '@', '?' ou '#' interdits dans l'URL du serveur".into(),
        ));
    }
    let parsed = Url::parse(trimmed)
        .map_err(|e| CryptoError::InvalidServerUrl(format!("URL malformée: {e}")))?;
    if parsed.scheme() != "https" {
        return Err(CryptoError::InvalidServerUrl(
            "seul le protocole HTTPS est autorisé".into(),
        ));
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(CryptoError::InvalidServerUrl(
            "identifiants intégrés dans l'URL interdits".into(),
        ));
    }
    if parsed.query().is_some() || parsed.fragment().is_some() {
        return Err(CryptoError::InvalidServerUrl(
            "paramètres de requête ou fragments interdits".into(),
        ));
    }
    let host = parsed
        .host_str()
        .ok_or_else(|| CryptoError::InvalidServerUrl("hôte manquant".into()))?;
    if host.is_empty() {
        return Err(CryptoError::InvalidServerUrl("hôte vide".into()));
    }

    let mut normalized = parsed.to_string();
    while normalized.ends_with('/') {
        normalized.pop();
    }
    Ok(normalized)
}

pub fn validate_access_token(token: &str) -> Result<(), CryptoError> {
    if token.is_empty() || token.len() > 1024 {
        return Err(CryptoError::InvalidPairingUri(
            "accessToken vide ou trop long".into(),
        ));
    }
    if token.bytes().any(|b| b <= 0x20 || b == 0x7F) {
        return Err(CryptoError::InvalidPairingUri(
            "accessToken contient des espaces ou caractères de contrôle".into(),
        ));
    }
    Ok(())
}

pub fn encode_pairing_uri(bundle: &PairingBundle) -> Result<String, CryptoError> {
    if bundle.v != PROTOCOL_VERSION {
        return Err(CryptoError::InvalidPairingUri(
            "version non supportée".into(),
        ));
    }
    let normalized_url = validate_sync_server_url(&bundle.server_url)?;
    validate_access_token(&bundle.access_token)?;
    if bundle.sync_secret_key.is_empty()
        || bundle.sync_secret_key.len() > 1024
        || normalize_sync_secret_key(&bundle.sync_secret_key).is_empty()
    {
        return Err(CryptoError::EmptySecretKey);
    }

    let normalized_bundle = PairingBundle {
        v: PROTOCOL_VERSION,
        server_url: normalized_url,
        access_token: bundle.access_token.clone(),
        sync_secret_key: bundle.sync_secret_key.clone(),
    };
    let json = serde_json::to_vec(&normalized_bundle)
        .map_err(|e| CryptoError::InvalidPairingUri(e.to_string()))?;
    let payload = BASE64_URL_NO_PAD.encode(json);
    Ok(format!("liseuse-sync://pair?v=1&payload={payload}"))
}

pub fn decode_pairing_uri(uri: &str) -> Result<PairingBundle, CryptoError> {
    let trimmed = uri.trim();
    let parsed = Url::parse(trimmed)
        .map_err(|e| CryptoError::InvalidPairingUri(format!("URI malformée: {e}")))?;

    if parsed.scheme() != "liseuse-sync" {
        return Err(CryptoError::InvalidPairingUri(
            "schéma liseuse-sync requis".into(),
        ));
    }
    if parsed.host_str() != Some("pair") {
        return Err(CryptoError::InvalidPairingUri("hôte 'pair' requis".into()));
    }
    if !parsed.path().is_empty() && parsed.path() != "/" {
        return Err(CryptoError::InvalidPairingUri("chemin inattendu".into()));
    }

    let mut version_param: Option<String> = None;
    let mut payload_param: Option<String> = None;
    for (k, v) in parsed.query_pairs() {
        match k.as_ref() {
            "v" => version_param = Some(v.into_owned()),
            "payload" => payload_param = Some(v.into_owned()),
            _ => {}
        }
    }

    if version_param.as_deref() != Some("1") {
        return Err(CryptoError::InvalidPairingUri(
            "paramètre v=1 requis".into(),
        ));
    }

    let payload = payload_param.ok_or_else(|| {
        CryptoError::InvalidPairingUri("paramètre payload manquant".into())
    })?;

    if payload.is_empty()
        || !payload
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(CryptoError::InvalidPairingUri(
            "payload base64url non valide".into(),
        ));
    }
    if payload.len() % 4 == 1 {
        return Err(CryptoError::InvalidPairingUri(
            "longueur base64url impossible (len % 4 == 1)".into(),
        ));
    }

    let json_bytes = BASE64_URL_NO_PAD
        .decode(payload.as_bytes())
        .map_err(|_| CryptoError::InvalidPairingUri("échec décodage base64url".into()))?;

    let mut bundle: PairingBundle = serde_json::from_slice(&json_bytes)
        .map_err(|e| CryptoError::InvalidPairingUri(format!("JSON invalide: {e}")))?;

    if bundle.v != PROTOCOL_VERSION {
        return Err(CryptoError::InvalidPairingUri(
            "version du payload non supportée".into(),
        ));
    }

    bundle.server_url = validate_sync_server_url(&bundle.server_url)?;
    validate_access_token(&bundle.access_token)?;

    if bundle.sync_secret_key.is_empty()
        || bundle.sync_secret_key.len() > 1024
        || normalize_sync_secret_key(&bundle.sync_secret_key).is_empty()
    {
        return Err(CryptoError::EmptySecretKey);
    }

    Ok(bundle)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn load_golden_vectors() -> Value {
        let path = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../sync-protocol/test-vectors/crypto-v1.json");
        let raw = std::fs::read_to_string(&path)
            .unwrap_or_else(|e| panic!("Failed to read golden vectors at {:?}: {e}", path));
        serde_json::from_str(&raw).expect("valid JSON golden vectors")
    }

    #[test]
    fn golden_vectors_pbkdf2_fast_unicode_and_production() {
        let v = load_golden_vectors();

        // 1. Fast PBKDF2 (1,000 iterations)
        let fast = &v["pbkdf2"]["fast"];
        let salt = hex::decode(fast["vaultSaltHex"].as_str().unwrap()).unwrap();
        let key = derive_master_key_with_iterations(
            fast["syncSecretKey"].as_str().unwrap(),
            &salt,
            fast["iterations"].as_u64().unwrap() as u32,
        )
        .unwrap();
        assert_eq!(hex::encode(key), fast["masterKeyHex"].as_str().unwrap());

        // 2. Unicode NFC + ASCII whitespace trimming
        let uni = &v["pbkdf2"]["unicodeFast"];
        let uni_salt = hex::decode(uni["vaultSaltHex"].as_str().unwrap()).unwrap();
        let iters = uni["iterations"].as_u64().unwrap() as u32;
        let expected_uni = uni["masterKeyHex"].as_str().unwrap();

        let key_nfc = derive_master_key_with_iterations(
            uni["syncSecretKey"].as_str().unwrap(),
            &uni_salt,
            iters,
        )
        .unwrap();
        assert_eq!(hex::encode(key_nfc), expected_uni);

        let key_nfd_ws = derive_master_key_with_iterations(
            uni["nfdWithAsciiWhitespace"].as_str().unwrap(),
            &uni_salt,
            iters,
        )
        .unwrap();
        assert_eq!(hex::encode(key_nfd_ws), expected_uni);

        // 3. Production PBKDF2 (600,000 iterations)
        let prod = &v["pbkdf2"]["production"];
        let prod_salt = hex::decode(prod["vaultSaltHex"].as_str().unwrap()).unwrap();
        let prod_key = derive_master_key(
            prod["syncSecretKey"].as_str().unwrap(),
            &prod_salt,
            prod["iterations"].as_u64().unwrap() as u32,
        )
        .unwrap();
        assert_eq!(hex::encode(prod_key), prod["masterKeyHex"].as_str().unwrap());

        // 4. Bounds enforcement in production derive_master_key
        assert!(derive_master_key("secret", &prod_salt, 599_999).is_err());
        assert!(derive_master_key("secret", &prod_salt, 10_000_001).is_err());
    }

    #[test]
    fn golden_vectors_hkdf_and_blob_ids() {
        let v = load_golden_vectors();

        for section in ["fromFastMasterKey", "fromProductionMasterKey"] {
            let h = &v["hkdf"][section];
            let ikm: [u8; 32] = hex::decode(h["ikmHex"].as_str().unwrap())
                .unwrap()
                .try_into()
                .unwrap();
            let salt = hex::decode(h["saltHex"].as_str().unwrap()).unwrap();
            let subkeys = derive_subkeys(&ikm, &salt).unwrap();

            assert_eq!(
                hex::encode(subkeys.sentinel_key),
                h["sentinelKeyHex"].as_str().unwrap()
            );
            assert_eq!(
                hex::encode(subkeys.record_key),
                h["recordKeyHex"].as_str().unwrap()
            );
            assert_eq!(
                hex::encode(subkeys.blob_key),
                h["blobKeyHex"].as_str().unwrap()
            );
            assert_eq!(
                hex::encode(subkeys.blob_id_key),
                h["blobIdKeyHex"].as_str().unwrap()
            );
        }

        let blob_ids = &v["blobIds"];
        let key: [u8; 32] = hex::decode(blob_ids["keyHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        for kind in ["book", "thumbnail"] {
            let entry = &blob_ids[kind];
            let derived = derive_blob_id(
                &key,
                entry["kind"].as_str().unwrap(),
                entry["sha256Hex"].as_str().unwrap(),
            )
            .unwrap();
            assert_eq!(derived, entry["blobId"].as_str().unwrap());
        }
    }

    #[test]
    fn golden_vectors_aead_sentinel_record_blob_and_negatives() {
        let v = load_golden_vectors();

        // Sentinel
        let sent = &v["aead"]["sentinel"];
        let key: [u8; 32] = hex::decode(sent["keyHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let wrong_key: [u8; 32] = hex::decode(sent["wrongKeyHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let nonce: [u8; 12] = hex::decode(sent["nonceHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let aad = sent["aad"].as_str().unwrap().as_bytes();
        let pt = sent["plaintextUtf8"].as_str().unwrap().as_bytes();

        let sealed = aead_seal_with_nonce(&key, &nonce, pt, aad).unwrap();
        assert_eq!(hex::encode(&sealed), sent["combinedHex"].as_str().unwrap());
        assert_eq!(
            encode_base64_standard(&sealed),
            sent["combinedBase64"].as_str().unwrap()
        );
        verify_sentinel(&key, sent["combinedBase64"].as_str().unwrap()).unwrap();
        assert!(verify_sentinel(&wrong_key, sent["combinedBase64"].as_str().unwrap()).is_err());

        // Record
        let rec = &v["aead"]["record"];
        let rkey: [u8; 32] = hex::decode(rec["keyHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let rwrong: [u8; 32] = hex::decode(rec["wrongKeyHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let rnonce: [u8; 12] = hex::decode(rec["nonceHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let raad = record_aad(
            rec["entityType"].as_str().unwrap(),
            rec["entityId"].as_str().unwrap(),
            rec["changeId"].as_str().unwrap(),
        );
        assert_eq!(raad, rec["aad"].as_str().unwrap());
        let rpt = rec["plaintextUtf8"].as_str().unwrap().as_bytes();
        let rsealed = aead_seal_with_nonce(&rkey, &rnonce, rpt, raad.as_bytes()).unwrap();
        assert_eq!(
            encode_base64_standard(&rsealed),
            rec["combinedBase64"].as_str().unwrap()
        );
        let ropened = aead_open(&rkey, &rsealed, raad.as_bytes()).unwrap();
        assert_eq!(ropened, rpt);
        assert!(aead_open(&rwrong, &rsealed, raad.as_bytes()).is_err());
        assert!(
            aead_open(&rkey, &rsealed, rec["tamperedAad"].as_str().unwrap().as_bytes()).is_err()
        );
        let tampered_tag =
            decode_base64_standard_strict(rec["tamperedTagCombinedBase64"].as_str().unwrap())
                .unwrap();
        assert!(aead_open(&rkey, &tampered_tag, raad.as_bytes()).is_err());

        // Blob
        let blob = &v["aead"]["blob"];
        let bkey: [u8; 32] = hex::decode(blob["keyHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let bwrong: [u8; 32] = hex::decode(blob["wrongKeyHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let bnonce: [u8; 12] = hex::decode(blob["nonceHex"].as_str().unwrap())
            .unwrap()
            .try_into()
            .unwrap();
        let baad = blob_aad(blob["blobId"].as_str().unwrap());
        assert_eq!(baad, blob["aad"].as_str().unwrap());
        let bpt = hex::decode(blob["plaintextHex"].as_str().unwrap()).unwrap();
        assert_eq!(sha256_hex(&bpt), blob["plaintextSha256Hex"].as_str().unwrap());

        let bsealed = aead_seal_with_nonce(&bkey, &bnonce, &bpt, baad.as_bytes()).unwrap();
        assert_eq!(
            encode_base64_standard(&bsealed),
            blob["combinedBase64"].as_str().unwrap()
        );
        assert_eq!(
            sha256_hex(&bsealed),
            blob["combinedSha256Hex"].as_str().unwrap()
        );
        assert_eq!(aead_open(&bkey, &bsealed, baad.as_bytes()).unwrap(), bpt);
        assert!(aead_open(&bwrong, &bsealed, baad.as_bytes()).is_err());
        assert!(
            aead_open(&bkey, &bsealed, blob["tamperedAad"].as_str().unwrap().as_bytes()).is_err()
        );
    }

    #[test]
    fn golden_vectors_pairing_uri_and_all_invalid_uris() {
        let v = load_golden_vectors();
        let p = &v["pairing"];
        let expected_uri = p["uri"].as_str().unwrap();

        let decoded = decode_pairing_uri(expected_uri).unwrap();
        assert_eq!(decoded.v, 1);
        assert_eq!(
            decoded.server_url,
            p["bundle"]["serverUrl"].as_str().unwrap()
        );
        assert_eq!(
            decoded.access_token,
            p["bundle"]["accessToken"].as_str().unwrap()
        );
        assert_eq!(
            decoded.sync_secret_key,
            p["bundle"]["syncSecretKey"].as_str().unwrap()
        );

        let reencoded = encode_pairing_uri(&decoded).unwrap();
        assert_eq!(reencoded, expected_uri);

        for invalid in p["invalidUris"].as_array().unwrap() {
            let reason = invalid["reason"].as_str().unwrap();
            let bad_uri = invalid["uri"].as_str().unwrap();
            assert!(
                decode_pairing_uri(bad_uri).is_err(),
                "Expected invalid URI to be rejected for reason '{reason}': {bad_uri}"
            );
        }
    }
}
