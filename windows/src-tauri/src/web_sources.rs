use crate::epub::has_zip_header;
use crate::models::BookFormat;
use crate::vault::has_pdf_header;
use percent_encoding::{utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::time::Duration;
use thiserror::Error;
use url::Url;

pub const MAX_REDIRECTS: usize = 5;
pub const MAX_METADATA_BYTES: usize = 5 * 1024 * 1024;
pub const MAX_BOOK_DOWNLOAD_BYTES: usize = 250 * 1024 * 1024;

const PATH_SEGMENT_ENCODE_SET: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'_')
    .remove(b'.')
    .remove(b'~');

const BLOCKED_LOCAL_SUFFIXES: &[&str] = &[".localhost", ".local", ".internal", ".home.arpa"];
const DRM_REJECTION_MARKERS: &[&str] = &["encrypted", "lcp", "acsm", "drm", "_lcp", "protected"];

#[derive(Debug, Error, PartialEq, Eq)]
pub enum WebSourceError {
    #[error("URL invalide")]
    InvalidUrl,
    #[error("Les fragments (#) ne sont pas autorisés dans l'URL de la source")]
    FragmentNotAllowed,
    #[error("La longueur de l'URL doit être comprise entre 9 et 2048 caractères")]
    UrlLengthOutOfBounds,
    #[error("Seul le protocole HTTPS est autorisé")]
    NonHttpsUrl,
    #[error("Identifiants interdits dans l'URL")]
    CredentialsInUrl,
    #[error("Hôte local ou adresse réseau privée bloquée")]
    LocalOrPrivateHost,
    #[error("Domaine non autorisé : {0}")]
    BlockedDomain(String),
    #[error("Trop de redirections HTTP")]
    TooManyRedirects,
    #[error("Fichier trop volumineux (limite dépassée)")]
    FileTooLarge,
    #[error("Le fichier téléchargé n'est ni un PDF ni un EPUB valide")]
    InvalidBookMagicBytes,
    #[error("Requête de recherche vide")]
    EmptySearchQuery,
    #[error("Réponse serveur invalide (HTTP {0})")]
    InvalidServerResponse(u16),
    #[error("Réponse de recherche Internet Archive invalide")]
    InvalidSearchResponse,
    #[error("Erreur réseau : {0}")]
    Network(String),
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct RecommendedWebSourcePreset {
    pub id: String,
    pub name: String,
    pub short_description: String,
    #[serde(rename = "baseURLString")]
    pub base_url_string: String,
    pub allowed_hosts: Vec<String>,
}

pub fn recommended_french_sources() -> Vec<RecommendedWebSourcePreset> {
    vec![
        RecommendedWebSourcePreset {
            id: "beq".into(),
            name: "Bibliothèque électronique du Québec (BEQ)".into(),
            short_description:
                "Classiques francophones et littérature mondiale du domaine public en EPUB et PDF."
                    .into(),
            base_url_string: "https://beq.ebooksgratuits.com".into(),
            allowed_hosts: vec![
                "beq.ebooksgratuits.com".into(),
                "ebooksgratuits.com".into(),
            ],
        },
        RecommendedWebSourcePreset {
            id: "elg".into(),
            name: "Ebooks libres et gratuits (ELG)".into(),
            short_description:
                "Catalogue communautaire d'ouvrages francophones libres de droits sans DRM.".into(),
            base_url_string: "https://www.ebooksgratuits.com".into(),
            allowed_hosts: vec!["ebooksgratuits.com".into()],
        },
        RecommendedWebSourcePreset {
            id: "gallica".into(),
            name: "Gallica (BnF)".into(),
            short_description:
                "Bibliothèque numérique de la Bibliothèque nationale de France en accès libre."
                    .into(),
            base_url_string: "https://gallica.bnf.fr".into(),
            allowed_hosts: vec!["gallica.bnf.fr".into()],
        },
        RecommendedWebSourcePreset {
            id: "wikisource-fr".into(),
            name: "Wikisource francophone".into(),
            short_description:
                "Textes du domaine public vérifiés par la communauté avec export EPUB et PDF."
                    .into(),
            base_url_string: "https://fr.wikisource.org".into(),
            allowed_hosts: vec![
                "fr.wikisource.org".into(),
                "ws-export.wmcloud.org".into(),
            ],
        },
        RecommendedWebSourcePreset {
            id: "noslivres".into(),
            name: "Nos Livres".into(),
            short_description:
                "Catalogue unifié regroupant les principales bibliothèques francophones libres."
                    .into(),
            base_url_string: "https://noslivres.net".into(),
            allowed_hosts: vec![
                "noslivres.net".into(),
                "beq.ebooksgratuits.com".into(),
                "ebooksgratuits.com".into(),
                "gallica.bnf.fr".into(),
            ],
        },
    ]
}

// ============================================================================
// WebSourceURLValidator (1:1 parity with iOS URLSecurityValidator.swift)
// ============================================================================

pub struct WebSourceURLValidator;

impl WebSourceURLValidator {
    pub fn normalize_host(raw: &str) -> String {
        let mut host = raw.trim().to_ascii_lowercase();
        while host.ends_with('.') {
            host.pop();
        }
        if host.starts_with('[') && host.ends_with(']') && host.len() >= 2 {
            host = host[1..host.len() - 1].trim().to_string();
            while host.ends_with('.') {
                host.pop();
            }
        }
        host
    }

    pub fn parse_allowed_hosts_input(input: &str) -> Vec<String> {
        let mut out = Vec::new();
        let mut seen = HashSet::new();
        for token in input.split(|c: char| c.is_whitespace() || c == ',') {
            let trimmed = token.trim();
            if trimmed.is_empty() {
                continue;
            }
            let mut candidate = if trimmed.contains("://") {
                Url::parse(trimmed)
                    .ok()
                    .and_then(|u| u.host_str().map(|s| s.to_string()))
                    .unwrap_or_else(|| trimmed.to_string())
            } else {
                trimmed.split('/').next().unwrap_or(trimmed).to_string()
            };
            while let Some(stripped) = candidate.strip_prefix("*.") {
                candidate = stripped.to_string();
            }
            let norm = Self::normalize_host(&candidate);
            if !norm.is_empty() && seen.insert(norm.clone()) {
                out.push(norm);
            }
        }
        out
    }

    pub fn host_matches_allowed_hosts(host: &str, allowed_hosts: &[String]) -> bool {
        let norm_host = Self::normalize_host(host);
        if norm_host.is_empty() {
            return false;
        }
        for raw_allowed in allowed_hosts {
            let mut candidate = raw_allowed.trim();
            while let Some(stripped) = candidate.strip_prefix("*.") {
                candidate = stripped;
            }
            let allowed = Self::normalize_host(candidate);
            if allowed.is_empty() {
                continue;
            }
            if norm_host == allowed || norm_host.ends_with(&format!(".{allowed}")) {
                return true;
            }
        }
        false
    }

    pub fn is_local_or_private_host(raw_host: &str) -> bool {
        let trimmed = raw_host.trim();
        if trimmed.is_empty() {
            return true;
        }
        if trimmed.contains('%')
            || trimmed.contains('@')
            || trimmed.contains('/')
            || trimmed.contains('\\')
            || trimmed.chars().any(|c| c.is_whitespace() || c.is_control())
        {
            return true;
        }

        let host = Self::normalize_host(trimmed);
        if host.is_empty() {
            return true;
        }

        if host == "localhost" || BLOCKED_LOCAL_SUFFIXES.iter().any(|s| host.ends_with(s)) {
            return true;
        }

        // IPv6 literal
        if host.contains(':') {
            return match host.parse::<Ipv6Addr>() {
                Ok(ip6) => Self::is_private_or_reserved_ipv6(ip6),
                Err(_) => true,
            };
        }

        // Single-label host without dot (intranet name or single-integer IP)
        if !host.contains('.') {
            return true;
        }

        // Strict canonical dotted-quad IPv4
        if let Some(ip4) = Self::parse_canonical_ipv4(&host) {
            return Self::is_private_or_reserved_ipv4(ip4);
        }

        // Reject obfuscated IPv4 (octal 0177.0.0.1, hex 0x7f.0.0.1, shorthand 127.1, numeric TLD)
        if Self::looks_like_obfuscated_ipv4(&host) {
            return true;
        }

        if let Ok(ip4) = host.parse::<Ipv4Addr>() {
            return Self::is_private_or_reserved_ipv4(ip4);
        }

        false
    }

    pub fn validate_https_url(
        url_string: &str,
        allowed_hosts: Option<&[String]>,
    ) -> Result<Url, WebSourceError> {
        let trimmed = url_string.trim();
        if trimmed.is_empty() {
            return Err(WebSourceError::InvalidUrl);
        }

        // Check leading scheme before url::Url normalization
        if let Some(colon) = trimmed.find(':') {
            let raw_scheme = &trimmed[..colon];
            if !raw_scheme.is_empty()
                && raw_scheme.as_bytes()[0].is_ascii_alphabetic()
                && raw_scheme
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
                && !raw_scheme.eq_ignore_ascii_case("https")
            {
                return Err(WebSourceError::NonHttpsUrl);
            }
        }

        if let Some(after_scheme) = trimmed
            .find("://")
            .map(|idx| &trimmed[idx + 3..])
        {
            let authority_end = after_scheme
                .find(|c| matches!(c, '/' | '?' | '#'))
                .unwrap_or(after_scheme.len());
            let raw_authority = &after_scheme[..authority_end];
            if raw_authority.contains('@') {
                return Err(WebSourceError::CredentialsInUrl);
            }
            if raw_authority.contains('\\') {
                return Err(WebSourceError::InvalidUrl);
            }
            if raw_authority.starts_with('[') && raw_authority.contains('%') {
                return Err(WebSourceError::LocalOrPrivateHost);
            }
            let raw_host = extract_host_from_authority(raw_authority);
            if raw_host.is_empty() {
                return Err(WebSourceError::InvalidUrl);
            }
            if Self::is_local_or_private_host(raw_host) {
                return Err(WebSourceError::LocalOrPrivateHost);
            }
        } else {
            return Err(WebSourceError::InvalidUrl);
        }

        let parsed = Url::parse(trimmed).map_err(|_| WebSourceError::InvalidUrl)?;
        if parsed.scheme() != "https" {
            return Err(WebSourceError::NonHttpsUrl);
        }
        if !parsed.username().is_empty() || parsed.password().is_some() {
            return Err(WebSourceError::CredentialsInUrl);
        }
        let host = parsed.host_str().ok_or(WebSourceError::InvalidUrl)?;
        if host.is_empty() {
            return Err(WebSourceError::InvalidUrl);
        }
        if Self::is_local_or_private_host(host) {
            return Err(WebSourceError::LocalOrPrivateHost);
        }

        if let Some(allowed) = allowed_hosts {
            if !Self::host_matches_allowed_hosts(host, allowed) {
                return Err(WebSourceError::BlockedDomain(Self::normalize_host(host)));
            }
        }

        Ok(parsed)
    }

    /// Strict schema/v1.json `HttpsWebSourceUrl` validation for saved custom WebSources:
    /// forbids `#` fragments and enforces `9..=2048` URL length in addition to HTTPS + SSRF checks.
    pub fn validate_web_source_base_url(
        url_string: &str,
        allowed_hosts: Option<&[String]>,
    ) -> Result<Url, WebSourceError> {
        let trimmed = url_string.trim();
        if trimmed.contains('#') {
            return Err(WebSourceError::FragmentNotAllowed);
        }
        if !(9..=2048).contains(&trimmed.len()) {
            return Err(WebSourceError::UrlLengthOutOfBounds);
        }
        let parsed = Self::validate_https_url(trimmed, allowed_hosts)?;
        if parsed.fragment().is_some() {
            return Err(WebSourceError::FragmentNotAllowed);
        }
        if !(9..=2048).contains(&parsed.as_str().len()) {
            return Err(WebSourceError::UrlLengthOutOfBounds);
        }
        Ok(parsed)
    }

    pub fn is_private_or_reserved_ip(ip: IpAddr) -> bool {
        match ip {
            IpAddr::V4(v4) => Self::is_private_or_reserved_ipv4(v4),
            IpAddr::V6(v6) => Self::is_private_or_reserved_ipv6(v6),
        }
    }

    fn parse_canonical_ipv4(host: &str) -> Option<Ipv4Addr> {
        let parts: Vec<&str> = host.split('.').collect();
        if parts.len() != 4 {
            return None;
        }
        let mut octets = [0u8; 4];
        for (i, part) in parts.iter().enumerate() {
            if part.is_empty() || part.len() > 3 || !part.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            if part.len() > 1 && part.starts_with('0') {
                return None;
            }
            octets[i] = part.parse::<u8>().ok()?;
        }
        Some(Ipv4Addr::from(octets))
    }

    fn looks_like_obfuscated_ipv4(host: &str) -> bool {
        let parts: Vec<&str> = host.split('.').collect();
        if parts.is_empty() || parts.iter().any(|p| p.is_empty()) {
            return true;
        }
        if parts.len() <= 4 && parts.iter().all(|p| is_numeric_ipv4_component(p)) {
            return true;
        }
        if let Some(last) = parts.last() {
            if is_numeric_ipv4_component(last) {
                return true;
            }
        }
        false
    }

    fn is_private_or_reserved_ipv4(ip: Ipv4Addr) -> bool {
        let [a, b, c, _] = ip.octets();
        a == 0
            || a == 10
            || (a == 100 && (b & 0xC0) == 64)
            || a == 127
            || (a == 169 && b == 254)
            || (a == 172 && (b & 0xF0) == 16)
            || (a == 192 && b == 0 && c == 0)
            || (a == 192 && b == 0 && c == 2)
            || (a == 192 && b == 168)
            || (a == 198 && (b & 0xFE) == 18)
            || a >= 224
    }

    fn is_private_or_reserved_ipv6(ip: Ipv6Addr) -> bool {
        let bytes = ip.octets();
        if bytes[..12].iter().all(|&b| b == 0) {
            return true;
        }
        if (bytes[0] & 0xFE) == 0xFC {
            return true;
        }
        if bytes[0] == 0xFE && ((bytes[1] & 0xC0) == 0x80 || (bytes[1] & 0xC0) == 0xC0) {
            return true;
        }
        if bytes[0] == 0xFF {
            return true;
        }
        if bytes[0] == 0x01 && bytes[1] == 0x00 && bytes[2..8].iter().all(|&b| b == 0) {
            return true;
        }
        // ::ffff:0:0/96
        if bytes[..10].iter().all(|&b| b == 0) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            return Self::is_private_or_reserved_ipv4(Ipv4Addr::new(
                bytes[12], bytes[13], bytes[14], bytes[15],
            ));
        }
        // ::ffff:0:0:0/96
        if bytes[..8].iter().all(|&b| b == 0)
            && bytes[8] == 0xFF
            && bytes[9] == 0xFF
            && bytes[10] == 0x00
            && bytes[11] == 0x00
        {
            return Self::is_private_or_reserved_ipv4(Ipv4Addr::new(
                bytes[12], bytes[13], bytes[14], bytes[15],
            ));
        }
        // 64:ff9b::/96 (NAT64)
        if bytes[0] == 0x00
            && bytes[1] == 0x64
            && bytes[2] == 0xFF
            && bytes[3] == 0x9B
            && bytes[4..12].iter().all(|&b| b == 0)
        {
            return Self::is_private_or_reserved_ipv4(Ipv4Addr::new(
                bytes[12], bytes[13], bytes[14], bytes[15],
            ));
        }
        // 2002::/16 (6to4)
        if bytes[0] == 0x20 && bytes[1] == 0x02 {
            return Self::is_private_or_reserved_ipv4(Ipv4Addr::new(
                bytes[2], bytes[3], bytes[4], bytes[5],
            ));
        }
        false
    }
}

fn extract_host_from_authority(authority: &str) -> &str {
    if authority.starts_with('[') {
        if let Some(end) = authority.find(']') {
            return &authority[..=end];
        }
        return authority;
    }
    if let Some(colon) = authority.rfind(':') {
        let port = &authority[colon + 1..];
        if !port.is_empty() && port.bytes().all(|b| b.is_ascii_digit()) {
            return &authority[..colon];
        }
    }
    authority
}

fn is_numeric_ipv4_component(comp: &str) -> bool {
    if comp.is_empty() {
        return false;
    }
    if let Some(hex_part) = comp.strip_prefix("0x").or_else(|| comp.strip_prefix("0X")) {
        return !hex_part.is_empty() && hex_part.bytes().all(|b| b.is_ascii_hexdigit());
    }
    comp.bytes().all(|b| b.is_ascii_digit())
}

// ============================================================================
// Secure HTTPS Fetcher & Book Downloader (cookie-free, redirect-capped, SSRF-safe)
// ============================================================================

pub fn validate_public_socket_addrs(addrs: &[SocketAddr]) -> Result<(), WebSourceError> {
    if addrs.is_empty() {
        return Err(WebSourceError::LocalOrPrivateHost);
    }
    for addr in addrs {
        if WebSourceURLValidator::is_private_or_reserved_ip(addr.ip()) {
            return Err(WebSourceError::LocalOrPrivateHost);
        }
    }
    Ok(())
}

async fn resolve_and_validate_public_addrs(
    url: &Url,
) -> Result<(String, Vec<SocketAddr>), WebSourceError> {
    let raw_host = url.host_str().ok_or(WebSourceError::InvalidUrl)?;
    let host_clean = raw_host
        .strip_prefix('[')
        .and_then(|s| s.strip_suffix(']'))
        .unwrap_or(raw_host);
    let port = url.port_or_known_default().unwrap_or(443);

    // Fail CLOSED on DNS resolution error or empty address list
    let addrs: Vec<SocketAddr> = tokio::net::lookup_host((host_clean, port))
        .await
        .map_err(|e| WebSourceError::Network(format!("Résolution DNS impossible : {e}")))?
        .collect();

    validate_public_socket_addrs(&addrs)?;
    Ok((host_clean.to_string(), addrs))
}

fn build_ephemeral_https_client_pinned(
    host: &str,
    addrs: &[SocketAddr],
) -> Result<reqwest::Client, WebSourceError> {
    let mut builder = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(60))
        .user_agent("Liseuse-Windows/1.0");

    // Pin DNS resolution to the exact validated public SocketAddrs for this hop
    // to eliminate TTL=0 DNS-rebinding TOCTOU races.
    if host.parse::<IpAddr>().is_err() {
        builder = builder.resolve_to_addrs(host, addrs);
    }

    builder
        .build()
        .map_err(|e| WebSourceError::Network(e.to_string()))
}

fn append_chunk_bounded(
    buf: &mut Vec<u8>,
    chunk: &[u8],
    max_bytes: usize,
) -> Result<(), WebSourceError> {
    if buf.len().saturating_add(chunk.len()) > max_bytes {
        return Err(WebSourceError::FileTooLarge);
    }
    buf.extend_from_slice(chunk);
    Ok(())
}

pub async fn secure_https_get(
    start_url: &str,
    allowed_hosts: Option<&[String]>,
    max_bytes: usize,
) -> Result<(Vec<u8>, Url), WebSourceError> {
    let mut current_url = WebSourceURLValidator::validate_https_url(start_url, allowed_hosts)?;

    for _hop in 0..=MAX_REDIRECTS {
        let (host, pinned_addrs) = resolve_and_validate_public_addrs(&current_url).await?;
        let client = build_ephemeral_https_client_pinned(&host, &pinned_addrs)?;

        let mut resp = client
            .get(current_url.clone())
            .send()
            .await
            .map_err(|e| WebSourceError::Network(e.to_string()))?;

        let status = resp.status();
        if status.is_redirection() {
            let loc = resp
                .headers()
                .get(reqwest::header::LOCATION)
                .and_then(|v| v.to_str().ok())
                .ok_or(WebSourceError::InvalidUrl)?;
            let next_url = current_url
                .join(loc)
                .map_err(|_| WebSourceError::InvalidUrl)?;
            current_url =
                WebSourceURLValidator::validate_https_url(next_url.as_str(), allowed_hosts)?;
            continue;
        }

        if !status.is_success() {
            return Err(WebSourceError::InvalidServerResponse(status.as_u16()));
        }

        if let Some(cl) = resp.content_length() {
            if cl as usize > max_bytes {
                return Err(WebSourceError::FileTooLarge);
            }
        }

        // Stream response incrementally so chunked responses without Content-Length
        // cannot allocate unbounded RAM before max_bytes is enforced.
        let mut body = Vec::new();
        while let Some(chunk) = resp
            .chunk()
            .await
            .map_err(|e| WebSourceError::Network(e.to_string()))?
        {
            append_chunk_bounded(&mut body, &chunk, max_bytes)?;
        }

        return Ok((body, current_url));
    }

    Err(WebSourceError::TooManyRedirects)
}

pub fn validate_book_magic_bytes(bytes: &[u8]) -> Result<BookFormat, WebSourceError> {
    if has_pdf_header(bytes) {
        return Ok(BookFormat::Pdf);
    }
    if has_zip_header(bytes) {
        return Ok(BookFormat::Epub);
    }
    Err(WebSourceError::InvalidBookMagicBytes)
}

pub async fn download_book_from_https_url(
    url_string: &str,
    allowed_hosts: Option<&[String]>,
) -> Result<(Vec<u8>, BookFormat, String), WebSourceError> {
    let (bytes, final_url) =
        secure_https_get(url_string, allowed_hosts, MAX_BOOK_DOWNLOAD_BYTES).await?;
    let format = validate_book_magic_bytes(&bytes)?;
    let filename = final_url
        .path_segments()
        .and_then(|mut s| s.next_back())
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .unwrap_or_else(|| format!("livre.{}", format.file_extension()));
    Ok((bytes, format, filename))
}

// ============================================================================
// Internet Archive Connector (1:1 parity with InternetArchiveConnector.swift)
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WebBookDownloadOption {
    pub format: BookFormat,
    pub url: String,
    pub file_size_bytes: Option<i64>,
    pub file_name: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WebBookSearchResult {
    pub id: String,
    #[serde(rename = "sourceID")]
    pub source_id: String,
    pub title: String,
    pub author: Option<String>,
    pub year: Option<String>,
    pub language: Option<String>,
    pub download_options: Vec<WebBookDownloadOption>,
}

pub struct InternetArchiveConnector;

impl InternetArchiveConnector {
    pub const CONNECTOR_ID: &'static str = "internet-archive";

    fn allowed_hosts() -> Vec<String> {
        vec!["archive.org".to_string()]
    }

    pub fn build_search_url(
        query: &str,
        french_only: bool,
        rows: usize,
    ) -> Result<Url, WebSourceError> {
        let sanitized = sanitize_lucene_query(query);
        if sanitized.is_empty() {
            return Err(WebSourceError::EmptySearchQuery);
        }

        let mut parts = vec![
            format!("({sanitized})"),
            "mediatype:(texts)".to_string(),
            "(format:EPUB OR format:\"Text PDF\" OR format:PDF)".to_string(),
        ];
        if french_only {
            parts.push("language:(fre OR French)".to_string());
        }
        let q = parts.join(" AND ");
        let clamped_rows = rows.clamp(1, 50).to_string();

        let mut url =
            Url::parse("https://archive.org/advancedsearch.php").map_err(|_| WebSourceError::InvalidUrl)?;
        url.query_pairs_mut()
            .append_pair("q", &q)
            .append_pair("fl[]", "identifier")
            .append_pair("fl[]", "title")
            .append_pair("fl[]", "creator")
            .append_pair("fl[]", "year")
            .append_pair("fl[]", "language")
            .append_pair("fl[]", "format")
            .append_pair("rows", &clamped_rows)
            .append_pair("page", "1")
            .append_pair("output", "json");

        let allowed = Self::allowed_hosts();
        WebSourceURLValidator::validate_https_url(url.as_str(), Some(&allowed))
    }

    pub async fn search(
        query: &str,
        french_only: bool,
        rows: usize,
    ) -> Result<Vec<WebBookSearchResult>, WebSourceError> {
        let url = Self::build_search_url(query, french_only, rows)?;
        let allowed = Self::allowed_hosts();
        let (bytes, _) = secure_https_get(url.as_str(), Some(&allowed), MAX_METADATA_BYTES).await?;
        Self::parse_search_response(&bytes)
    }

    pub async fn resolve_download_options(
        identifier: &str,
    ) -> Result<Vec<WebBookDownloadOption>, WebSourceError> {
        let trimmed = identifier.trim();
        if !is_safe_ia_identifier(trimmed) {
            return Err(WebSourceError::InvalidUrl);
        }
        let encoded = utf8_percent_encode(trimmed, PATH_SEGMENT_ENCODE_SET).to_string();
        let meta_url = format!("https://archive.org/metadata/{encoded}");
        let allowed = Self::allowed_hosts();
        let (bytes, _) = secure_https_get(&meta_url, Some(&allowed), MAX_METADATA_BYTES).await?;
        Self::parse_metadata_files(&bytes, trimmed)
    }

    pub fn parse_search_response(bytes: &[u8]) -> Result<Vec<WebBookSearchResult>, WebSourceError> {
        let parsed: serde_json::Value =
            serde_json::from_slice(bytes).map_err(|_| WebSourceError::InvalidSearchResponse)?;
        let docs = parsed
            .get("response")
            .and_then(|r| r.get("docs"))
            .and_then(|d| d.as_array())
            .ok_or(WebSourceError::InvalidSearchResponse)?;

        let mut results = Vec::new();
        let mut seen = HashSet::new();
        for doc in docs {
            let Some(raw_id) = doc.get("identifier").and_then(|v| v.as_str()) else {
                continue;
            };
            let id = raw_id.trim();
            if !is_safe_ia_identifier(id) || !seen.insert(id.to_string()) {
                continue;
            }
            let Some(title) = flexible_json_string(doc.get("title"), " — ") else {
                continue;
            };
            let author = flexible_json_string(doc.get("creator"), ", ");
            let year = flexible_json_first(doc.get("year"));
            let language = flexible_json_string(doc.get("language"), ", ");

            results.push(WebBookSearchResult {
                id: id.to_string(),
                source_id: Self::CONNECTOR_ID.to_string(),
                title,
                author,
                year,
                language,
                download_options: Vec::new(),
            });
        }
        Ok(results)
    }

    pub fn parse_metadata_files(
        bytes: &[u8],
        identifier: &str,
    ) -> Result<Vec<WebBookDownloadOption>, WebSourceError> {
        let trimmed_id = identifier.trim();
        if !is_safe_ia_identifier(trimmed_id) {
            return Err(WebSourceError::InvalidUrl);
        }
        let parsed: serde_json::Value =
            serde_json::from_slice(bytes).map_err(|_| WebSourceError::InvalidSearchResponse)?;
        let files = parsed
            .get("files")
            .and_then(|f| f.as_array())
            .ok_or(WebSourceError::InvalidSearchResponse)?;

        let allowed = Self::allowed_hosts();
        let mut epub_candidates: Vec<(i32, WebBookDownloadOption)> = Vec::new();
        let mut pdf_candidates: Vec<(i32, WebBookDownloadOption)> = Vec::new();

        for file in files {
            let Some(raw_name) = file.get("name").and_then(|v| v.as_str()).map(str::trim) else {
                continue;
            };
            if !is_safe_metadata_file_path(raw_name) {
                continue;
            }
            let is_private = match file.get("private") {
                Some(serde_json::Value::Bool(b)) => *b,
                Some(serde_json::Value::String(s)) => s.trim().eq_ignore_ascii_case("true"),
                _ => false,
            };
            if is_private {
                continue;
            }

            let raw_format = file
                .get("format")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .unwrap_or("");
            let lower_name = raw_name.to_ascii_lowercase();
            let lower_format = raw_format.to_ascii_lowercase();

            if contains_drm_marker(&lower_name) || contains_drm_marker(&lower_format) {
                continue;
            }

            let size_bytes = flexible_json_first(file.get("size")).and_then(|s| s.parse::<i64>().ok());

            if lower_name.ends_with(".epub")
                || (lower_format == "epub" && !lower_name.ends_with(".pdf"))
            {
                if let Ok(dl_url) = build_ia_download_url(trimmed_id, raw_name, &allowed) {
                    let mut rank = 0;
                    if lower_format != "epub" {
                        rank += 10;
                    }
                    if lower_name.contains("_images") {
                        rank += 20;
                    }
                    if size_bytes.unwrap_or(0) > MAX_BOOK_DOWNLOAD_BYTES as i64 {
                        rank += 100;
                    }
                    epub_candidates.push((
                        rank,
                        WebBookDownloadOption {
                            format: BookFormat::Epub,
                            url: dl_url.to_string(),
                            file_size_bytes: size_bytes,
                            file_name: raw_name.to_string(),
                        },
                    ));
                }
            } else if lower_name.ends_with(".pdf") {
                if let Ok(dl_url) = build_ia_download_url(trimmed_id, raw_name, &allowed) {
                    let mut rank = match lower_format.as_str() {
                        "text pdf" => 0,
                        "additional text pdf" => 10,
                        "standard luratech pdf" => 20,
                        "pdf" => 30,
                        _ => 50,
                    };
                    if size_bytes.unwrap_or(0) > MAX_BOOK_DOWNLOAD_BYTES as i64 {
                        rank += 100;
                    }
                    pdf_candidates.push((
                        rank,
                        WebBookDownloadOption {
                            format: BookFormat::Pdf,
                            url: dl_url.to_string(),
                            file_size_bytes: size_bytes,
                            file_name: raw_name.to_string(),
                        },
                    ));
                }
            }
        }

        let mut best = Vec::new();
        if let Some((_, opt)) = select_best_option(epub_candidates) {
            best.push(opt);
        }
        if let Some((_, opt)) = select_best_option(pdf_candidates) {
            best.push(opt);
        }
        Ok(best)
    }
}

fn select_best_option(
    candidates: Vec<(i32, WebBookDownloadOption)>,
) -> Option<(i32, WebBookDownloadOption)> {
    candidates.into_iter().min_by(|(ra, a), (rb, b)| {
        ra.cmp(rb)
            .then_with(|| {
                a.file_size_bytes
                    .unwrap_or(i64::MAX)
                    .cmp(&b.file_size_bytes.unwrap_or(i64::MAX))
            })
            .then_with(|| a.file_name.len().cmp(&b.file_name.len()))
    })
}

fn build_ia_download_url(
    identifier: &str,
    file_name: &str,
    allowed: &[String],
) -> Result<Url, WebSourceError> {
    let enc_id = utf8_percent_encode(identifier, PATH_SEGMENT_ENCODE_SET).to_string();
    let mut enc_segments = Vec::new();
    for seg in file_name.split('/') {
        if seg.is_empty() || seg == "." || seg == ".." {
            return Err(WebSourceError::InvalidUrl);
        }
        enc_segments.push(utf8_percent_encode(seg, PATH_SEGMENT_ENCODE_SET).to_string());
    }
    let url_str = format!(
        "https://archive.org/download/{enc_id}/{}",
        enc_segments.join("/")
    );
    WebSourceURLValidator::validate_https_url(&url_str, Some(allowed))
}

fn is_safe_ia_identifier(id: &str) -> bool {
    !id.is_empty()
        && !id.contains('/')
        && !id.contains('\\')
        && !id.contains("..")
        && !id.contains('?')
        && !id.contains('#')
        && !id.chars().any(|c| c.is_whitespace() || c.is_control())
}

fn is_safe_metadata_file_path(path: &str) -> bool {
    !path.is_empty()
        && !path.starts_with('/')
        && !path.contains('\\')
        && !path.contains('?')
        && !path.contains('#')
        && !path
            .split('/')
            .any(|seg| seg.is_empty() || seg == "." || seg == "..")
}

fn contains_drm_marker(text: &str) -> bool {
    DRM_REJECTION_MARKERS.iter().any(|m| text.contains(m))
}

fn sanitize_lucene_query(query: &str) -> String {
    query
        .chars()
        .map(|c| {
            if c.is_control() || c == '\\' || c == '"' {
                ' '
            } else {
                c
            }
        })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn flexible_json_string(val: Option<&serde_json::Value>, sep: &str) -> Option<String> {
    let items: Vec<String> = match val? {
        serde_json::Value::String(s) => vec![s.trim().to_string()],
        serde_json::Value::Number(n) => vec![n.to_string()],
        serde_json::Value::Array(arr) => arr
            .iter()
            .filter_map(|v| match v {
                serde_json::Value::String(s) => Some(s.trim().to_string()),
                serde_json::Value::Number(n) => Some(n.to_string()),
                _ => None,
            })
            .collect(),
        _ => Vec::new(),
    };
    let non_empty: Vec<String> = items.into_iter().filter(|s| !s.is_empty()).collect();
    if non_empty.is_empty() {
        None
    } else {
        Some(non_empty.join(sep))
    }
}

fn flexible_json_first(val: Option<&serde_json::Value>) -> Option<String> {
    match val? {
        serde_json::Value::String(s) => {
            let t = s.trim();
            if t.is_empty() { None } else { Some(t.to_string()) }
        }
        serde_json::Value::Number(n) => Some(n.to_string()),
        serde_json::Value::Array(arr) => arr.iter().find_map(|v| flexible_json_first(Some(v))),
        _ => None,
    }
}

pub fn is_likely_book_download_url(url: &Url) -> bool {
    let lower_path = url.path().to_ascii_lowercase();
    lower_path.ends_with(".pdf") || lower_path.ends_with(".epub")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn url_validator_blocks_http_credentials_ssrf_private_ips_and_obfuscations() {
        // Valid public HTTPS
        assert!(WebSourceURLValidator::validate_https_url("https://gallica.bnf.fr/ark:/12148/bpt6k", None).is_ok());
        assert!(WebSourceURLValidator::validate_https_url(
            "https://beq.ebooksgratuits.com/pdf/verne.pdf",
            Some(&["ebooksgratuits.com".to_string()])
        )
        .is_ok());

        // Plaintext HTTP rejected
        assert_eq!(
            WebSourceURLValidator::validate_https_url("http://gallica.bnf.fr/book.pdf", None),
            Err(WebSourceError::NonHttpsUrl)
        );
        assert_eq!(
            WebSourceURLValidator::validate_https_url("file:///etc/passwd", None),
            Err(WebSourceError::NonHttpsUrl)
        );

        // Credentials rejected
        assert_eq!(
            WebSourceURLValidator::validate_https_url("https://user:pass@gallica.bnf.fr/", None),
            Err(WebSourceError::CredentialsInUrl)
        );

        // Domain allowlist enforced
        assert!(matches!(
            WebSourceURLValidator::validate_https_url(
                "https://evil.example/book.pdf",
                Some(&["gallica.bnf.fr".to_string()])
            ),
            Err(WebSourceError::BlockedDomain(_))
        ));

        // SSRF / loopback / RFC1918 / link-local / CGNAT / .local / IPv6 / obfuscated IPv4
        let blocked_urls = [
            "https://localhost/book.pdf",
            "https://foo.local/book.pdf",
            "https://printer.internal/book.pdf",
            "https://router.home.arpa/book.pdf",
            "https://intranet/book.pdf",
            "https://127.0.0.1/book.pdf",
            "https://127.1/book.pdf",
            "https://0177.0.0.1/book.pdf",
            "https://0x7f.0.0.1/book.pdf",
            "https://10.0.0.1/book.pdf",
            "https://172.16.5.1/book.pdf",
            "https://192.168.1.1/book.pdf",
            "https://169.254.169.254/latest/meta-data/",
            "https://100.64.0.1/book.pdf",
            "https://[::1]/book.pdf",
            "https://[fe80::1]/book.pdf",
            "https://[fc00::1]/book.pdf",
            "https://[::ffff:127.0.0.1]/book.pdf",
            "https://[::ffff:10.0.0.1]/book.pdf",
            "https://[fe80::1%25eth0]/book.pdf",
        ];

        for u in blocked_urls {
            let res = WebSourceURLValidator::validate_https_url(u, None);
            assert!(
                matches!(res, Err(WebSourceError::LocalOrPrivateHost) | Err(WebSourceError::InvalidUrl)),
                "Expected SSRF URL to be blocked: {u}, got: {res:?}"
            );
        }
    }

    #[test]
    fn internet_archive_metadata_filters_drm_and_ranks_clean_formats() {
        let meta = br#"{
            "files": [
                {"name": "book_encrypted.epub", "format": "Encrypted EPUB", "size": "1000"},
                {"name": "book_lcp.pdf", "format": "PDF", "size": "1000"},
                {"name": "book_private.epub", "format": "EPUB", "size": "1000", "private": "true"},
                {"name": "book_clean.epub", "format": "EPUB", "size": "450000"},
                {"name": "book_scan.pdf", "format": "PDF", "size": "900000"},
                {"name": "book_text.pdf", "format": "Text PDF", "size": "1200000"}
            ]
        }"#;

        let options = InternetArchiveConnector::parse_metadata_files(meta, "verne_80_jours").unwrap();
        assert_eq!(options.len(), 2);
        assert_eq!(options[0].format, BookFormat::Epub);
        assert_eq!(options[0].file_name, "book_clean.epub");
        assert_eq!(options[1].format, BookFormat::Pdf);
        assert_eq!(options[1].file_name, "book_text.pdf");
    }

    #[test]
    fn recommended_french_sources_match_ios_presets() {
        let presets = recommended_french_sources();
        assert_eq!(presets.len(), 5);
        let ids: Vec<&str> = presets.iter().map(|p| p.id.as_str()).collect();
        assert_eq!(ids, vec!["beq", "elg", "gallica", "wikisource-fr", "noslivres"]);
        for preset in presets {
            assert!(WebSourceURLValidator::validate_web_source_base_url(
                &preset.base_url_string,
                Some(&preset.allowed_hosts)
            )
            .is_ok());
        }
    }

    #[test]
    fn web_source_base_url_rejects_fragments_and_out_of_bounds_lengths() {
        // Fragment forbidden by HttpsWebSourceUrl schema/v1.json
        assert_eq!(
            WebSourceURLValidator::validate_web_source_base_url(
                "https://gallica.bnf.fr/#top",
                None
            ),
            Err(WebSourceError::FragmentNotAllowed)
        );
        assert_eq!(
            WebSourceURLValidator::validate_web_source_base_url(
                "https://gallica.bnf.fr/catalogue?q=verne#sec",
                None
            ),
            Err(WebSourceError::FragmentNotAllowed)
        );

        // Query string without fragment is allowed
        assert!(WebSourceURLValidator::validate_web_source_base_url(
            "https://gallica.bnf.fr/catalogue?q=verne",
            None
        )
        .is_ok());

        // Length < 9 rejected
        assert_eq!(
            WebSourceURLValidator::validate_web_source_base_url("https://", None),
            Err(WebSourceError::UrlLengthOutOfBounds)
        );

        // Length > 2048 rejected
        let too_long = format!("https://gallica.bnf.fr/{}", "a".repeat(2030));
        assert_eq!(
            WebSourceURLValidator::validate_web_source_base_url(&too_long, None),
            Err(WebSourceError::UrlLengthOutOfBounds)
        );
    }

    #[test]
    fn dns_validation_fails_closed_on_empty_or_private_addrs_and_chunk_cap_enforced() {
        // Empty DNS result fails closed
        assert_eq!(
            validate_public_socket_addrs(&[]),
            Err(WebSourceError::LocalOrPrivateHost)
        );

        // Mixed public + private fails closed
        let mixed: Vec<SocketAddr> = vec![
            "93.184.216.34:443".parse().unwrap(),
            "127.0.0.1:443".parse().unwrap(),
        ];
        assert_eq!(
            validate_public_socket_addrs(&mixed),
            Err(WebSourceError::LocalOrPrivateHost)
        );

        // RFC1918 fails closed
        let private: Vec<SocketAddr> = vec!["192.168.1.10:443".parse().unwrap()];
        assert_eq!(
            validate_public_socket_addrs(&private),
            Err(WebSourceError::LocalOrPrivateHost)
        );

        // Pure public passes
        let public: Vec<SocketAddr> = vec!["93.184.216.34:443".parse().unwrap()];
        assert!(validate_public_socket_addrs(&public).is_ok());

        // Incremental chunk streaming size cap
        let mut buf = Vec::new();
        append_chunk_bounded(&mut buf, &[1u8; 64], 100).unwrap();
        assert_eq!(buf.len(), 64);
        assert_eq!(
            append_chunk_bounded(&mut buf, &[2u8; 37], 100),
            Err(WebSourceError::FileTooLarge)
        );
        // Buffer was not grown past the limit
        assert_eq!(buf.len(), 64);
    }
}
