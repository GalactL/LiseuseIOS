use crate::crypto::sha256_hex;
use base64::{engine::general_purpose::STANDARD as BASE64_STANDARD, Engine as _};
use percent_encoding::percent_decode_str;
use regex::Regex;
use roxmltree::{Document, Node};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::io::{Cursor, Read};
use std::sync::OnceLock;
use thiserror::Error;
use zip::ZipArchive;

const MAX_XML_BYTES: usize = 5 * 1024 * 1024;
const MAX_CHAPTER_BYTES: usize = 10 * 1024 * 1024;
const MAX_RESOURCE_BYTES: usize = 20 * 1024 * 1024;
const MAX_OUTLINE_DEPTH: usize = 12;
const MAX_OUTLINE_NODES: usize = 5_000;

#[derive(Debug, Error)]
pub enum EpubError {
    #[error("Archive EPUB vide ou invalide")]
    InvalidArchive,
    #[error("Structure EPUB corrompue: {0}")]
    Corrupted(String),
    #[error("Aucun chapitre lisible dans l'EPUB")]
    EmptySpine,
    #[error("Index de chapitre hors limites: {0}")]
    ChapterOutOfBounds(usize),
    #[error("Ressource trop volumineuse dans l'EPUB")]
    ResourceTooLarge,
}

#[derive(Debug, Clone)]
pub struct EpubValidationSummary {
    pub title: Option<String>,
    pub author: Option<String>,
    pub chapter_count: i32,
    pub cover_image_bytes: Option<Vec<u8>>,
    pub sha256: String,
    pub file_size_bytes: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct EpubChapterInfo {
    pub index: usize,
    pub id_ref: String,
    pub archive_path: String,
    pub title: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct EpubOutlineItem {
    pub id: String,
    pub title: String,
    pub level: usize,
    pub chapter_index: usize,
    pub fragment: Option<String>,
    pub children: Vec<EpubOutlineItem>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ParsedEpubPackage {
    pub title: Option<String>,
    pub author: Option<String>,
    pub chapters: Vec<EpubChapterInfo>,
    pub outline: Vec<EpubOutlineItem>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SanitizedEpubChapter {
    pub index: usize,
    pub title: String,
    pub html: String,
    pub plain_text: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct EpubSearchMatch {
    pub chapter_index: usize,
    pub chapter_title: String,
    pub excerpt: String,
    pub match_offset: usize,
}

#[derive(Debug, Clone)]
struct ManifestItem {
    id: String,
    archive_path: String,
    media_type: String,
    properties: Option<String>,
}

#[derive(Debug, Clone)]
struct ParsedOpf {
    title: Option<String>,
    author: Option<String>,
    cover_meta_id: Option<String>,
    manifest_items: Vec<ManifestItem>,
    spine_idrefs: Vec<String>,
    spine_toc_id: Option<String>,
}

#[derive(Debug, Clone)]
struct RawOutlineNode {
    title: String,
    href: Option<String>,
    children: Vec<RawOutlineNode>,
}

pub fn has_zip_header(data: &[u8]) -> bool {
    data.len() >= 4 && data[0] == 0x50 && data[1] == 0x4B && (data[2] == 0x03 || data[2] == 0x05)
}

pub fn normalize_archive_path(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') || trimmed.contains('\\') {
        return None;
    }
    if trimmed.starts_with('/') {
        return None;
    }
    let mut stack: Vec<&str> = Vec::new();
    for seg in trimmed.split('/') {
        if seg.is_empty() || seg == "." {
            continue;
        }
        if seg == ".." {
            stack.pop()?;
        } else {
            stack.push(seg);
        }
    }
    if stack.is_empty() {
        return None;
    }
    Some(stack.join("/"))
}

fn has_uri_scheme(path: &str) -> bool {
    let first = path.split('/').next().unwrap_or("");
    if let Some(colon) = first.find(':') {
        let scheme = &first[..colon];
        !scheme.is_empty()
            && scheme.as_bytes()[0].is_ascii_alphabetic()
            && scheme
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
    } else {
        false
    }
}

pub fn resolve_relative_archive_path(href: &str, base_archive_path: &str) -> Option<String> {
    let without_fragment = href.split('#').next().unwrap_or(href);
    let without_query = without_fragment.split('?').next().unwrap_or(without_fragment);
    let trimmed = without_query.trim();
    if trimmed.is_empty()
        || trimmed.starts_with('/')
        || trimmed.contains('\\')
        || trimmed.contains('\0')
        || has_uri_scheme(trimmed)
    {
        return None;
    }
    let decoded = percent_decode_str(trimmed)
        .decode_utf8()
        .map(|s| s.into_owned())
        .unwrap_or_else(|_| trimmed.to_string());
    if decoded.is_empty()
        || decoded.starts_with('/')
        || decoded.contains('\\')
        || decoded.contains('\0')
        || has_uri_scheme(&decoded)
    {
        return None;
    }
    let parent = if let Some(norm_base) = normalize_archive_path(base_archive_path) {
        if let Some(idx) = norm_base.rfind('/') {
            norm_base[..idx].to_string()
        } else {
            String::new()
        }
    } else {
        String::new()
    };
    let combined = if parent.is_empty() {
        decoded
    } else {
        format!("{parent}/{decoded}")
    };
    normalize_archive_path(&combined)
}

fn extract_fragment(href: &str) -> Option<String> {
    let (_, frag) = href.split_once('#')?;
    let trimmed = frag.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return None;
    }
    let decoded = percent_decode_str(trimmed)
        .decode_utf8()
        .map(|s| s.into_owned())
        .unwrap_or_else(|_| trimmed.to_string());
    let cleaned = decoded.trim();
    if cleaned.is_empty() || cleaned.contains('\0') {
        None
    } else {
        Some(cleaned.to_string())
    }
}

struct ZipLookup {
    exact_map: HashMap<String, usize>,
}

impl ZipLookup {
    fn build(archive: &mut ZipArchive<Cursor<&[u8]>>) -> Self {
        let mut exact_map = HashMap::with_capacity(archive.len());
        for i in 0..archive.len() {
            if let Ok(entry) = archive.by_index_raw(i) {
                if let Some(norm) = normalize_archive_path(entry.name()) {
                    exact_map.entry(norm).or_insert(i);
                }
            }
        }
        Self { exact_map }
    }

    fn contains(&self, path: &str) -> bool {
        normalize_archive_path(path)
            .map(|p| self.exact_map.contains_key(&p))
            .unwrap_or(false)
    }

    fn read_bytes(
        &self,
        archive: &mut ZipArchive<Cursor<&[u8]>>,
        path: &str,
        max_bytes: usize,
    ) -> Result<Vec<u8>, EpubError> {
        let norm = normalize_archive_path(path).ok_or(EpubError::InvalidArchive)?;
        let &idx = self
            .exact_map
            .get(&norm)
            .ok_or_else(|| EpubError::Corrupted(format!("entrée manquante: {norm}")))?;
        let entry = archive.by_index(idx).map_err(|_| EpubError::InvalidArchive)?;
        if entry.size() as usize > max_bytes {
            return Err(EpubError::ResourceTooLarge);
        }
        let mut buf = Vec::new();
        let mut limited = entry.take((max_bytes + 1) as u64);
        limited
            .read_to_end(&mut buf)
            .map_err(|_| EpubError::InvalidArchive)?;
        if buf.len() > max_bytes {
            return Err(EpubError::ResourceTooLarge);
        }
        Ok(buf)
    }
}

fn collapse_whitespace(s: &str) -> Option<String> {
    let collapsed = s.split_whitespace().collect::<Vec<_>>().join(" ");
    if collapsed.is_empty() {
        None
    } else {
        Some(collapsed)
    }
}

fn parse_container_opf_path(xml: &str) -> Option<String> {
    let doc = Document::parse(xml).ok()?;
    for node in doc.descendants() {
        if node.is_element() && node.tag_name().name().eq_ignore_ascii_case("rootfile") {
            if let Some(full_path) = node.attribute("full-path") {
                if !full_path.trim().is_empty() {
                    return Some(full_path.trim().to_string());
                }
            }
        }
    }
    None
}

fn parse_opf(xml: &str, opf_path: &str) -> Result<ParsedOpf, EpubError> {
    let doc = Document::parse(xml)
        .map_err(|e| EpubError::Corrupted(format!("OPF XML invalide: {e}")))?;

    let mut title: Option<String> = None;
    let mut author: Option<String> = None;
    let mut cover_meta_id: Option<String> = None;
    let mut manifest_items: Vec<ManifestItem> = Vec::new();
    let mut spine_idrefs: Vec<String> = Vec::new();
    let mut spine_toc_id: Option<String> = None;

    for node in doc.descendants().filter(|n| n.is_element()) {
        let name = node.tag_name().name();
        if name.eq_ignore_ascii_case("title") && title.is_none() {
            if let Some(t) = node.text().and_then(collapse_whitespace) {
                title = Some(t);
            }
        } else if name.eq_ignore_ascii_case("creator") && author.is_none() {
            if let Some(a) = node.text().and_then(collapse_whitespace) {
                author = Some(a);
            }
        } else if name.eq_ignore_ascii_case("meta") {
            if node
                .attribute("name")
                .map(|n| n.eq_ignore_ascii_case("cover"))
                .unwrap_or(false)
            {
                if let Some(c) = node.attribute("content").and_then(collapse_whitespace) {
                    cover_meta_id = Some(c);
                }
            }
        } else if name.eq_ignore_ascii_case("item") {
            let parent_is_manifest = node
                .parent_element()
                .map(|p| p.tag_name().name().eq_ignore_ascii_case("manifest"))
                .unwrap_or(false);
            if parent_is_manifest {
                if let (Some(id), Some(href)) = (node.attribute("id"), node.attribute("href")) {
                    if let Some(archive_path) = resolve_relative_archive_path(href, opf_path) {
                        let media_type = node
                            .attribute("media-type")
                            .unwrap_or("application/octet-stream")
                            .trim()
                            .to_string();
                        let properties = node.attribute("properties").map(|s| s.trim().to_string());
                        manifest_items.push(ManifestItem {
                            id: id.trim().to_string(),
                            archive_path,
                            media_type,
                            properties,
                        });
                    }
                }
            }
        } else if name.eq_ignore_ascii_case("spine") {
            if let Some(toc) = node.attribute("toc") {
                spine_toc_id = Some(toc.trim().to_string());
            }
            for child in node.children().filter(|c| c.is_element()) {
                if child.tag_name().name().eq_ignore_ascii_case("itemref") {
                    if let Some(idref) = child.attribute("idref") {
                        let linear = child.attribute("linear").unwrap_or("yes");
                        if !linear.eq_ignore_ascii_case("no") {
                            spine_idrefs.push(idref.trim().to_string());
                        }
                    }
                }
            }
        }
    }

    Ok(ParsedOpf {
        title,
        author,
        cover_meta_id,
        manifest_items,
        spine_idrefs,
        spine_toc_id,
    })
}

fn collect_node_text(node: Node<'_, '_>) -> String {
    let mut out = String::new();
    for desc in node.descendants() {
        if desc.is_text() {
            if let Some(t) = desc.text() {
                out.push_str(t);
                out.push(' ');
            }
        }
    }
    collapse_whitespace(&out).unwrap_or_default()
}

fn parse_nav_list(ol: Node<'_, '_>, depth: usize) -> Vec<RawOutlineNode> {
    if depth > MAX_OUTLINE_DEPTH {
        return Vec::new();
    }
    let mut out = Vec::new();
    for child in ol.children().filter(|n| n.is_element()) {
        if !child.tag_name().name().eq_ignore_ascii_case("li") {
            continue;
        }
        let mut title = String::new();
        let mut href: Option<String> = None;
        let mut children = Vec::new();

        for sub in child.children().filter(|n| n.is_element()) {
            let tag = sub.tag_name().name();
            if tag.eq_ignore_ascii_case("a") && title.is_empty() {
                title = collect_node_text(sub);
                href = sub.attribute("href").map(|s| s.to_string());
            } else if tag.eq_ignore_ascii_case("span") && title.is_empty() {
                title = collect_node_text(sub);
            } else if tag.eq_ignore_ascii_case("ol") {
                children.extend(parse_nav_list(sub, depth + 1));
            }
        }
        if !title.is_empty() || !children.is_empty() {
            out.push(RawOutlineNode {
                title,
                href,
                children,
            });
        }
    }
    out
}

fn parse_epub3_nav(xml: &str) -> Vec<RawOutlineNode> {
    let Ok(doc) = Document::parse(xml) else {
        return Vec::new();
    };
    let mut fallback_nav: Option<Node<'_, '_>> = None;
    for node in doc.descendants().filter(|n| n.is_element()) {
        if node.tag_name().name().eq_ignore_ascii_case("nav") {
            let is_toc = node.attributes().any(|a| {
                a.name().eq_ignore_ascii_case("type")
                    && a.value().split_whitespace().any(|tok| tok.eq_ignore_ascii_case("toc"))
            });
            if is_toc {
                if let Some(ol) = node
                    .descendants()
                    .find(|n| n.is_element() && n.tag_name().name().eq_ignore_ascii_case("ol"))
                {
                    return parse_nav_list(ol, 0);
                }
            } else if fallback_nav.is_none() {
                fallback_nav = Some(node);
            }
        }
    }
    if let Some(nav) = fallback_nav {
        if let Some(ol) = nav
            .descendants()
            .find(|n| n.is_element() && n.tag_name().name().eq_ignore_ascii_case("ol"))
        {
            return parse_nav_list(ol, 0);
        }
    }
    Vec::new()
}

fn parse_ncx_navpoints(parent: Node<'_, '_>, depth: usize) -> Vec<RawOutlineNode> {
    if depth > MAX_OUTLINE_DEPTH {
        return Vec::new();
    }
    let mut out = Vec::new();
    for child in parent.children().filter(|n| n.is_element()) {
        if !child.tag_name().name().eq_ignore_ascii_case("navPoint") {
            continue;
        }
        let mut title = String::new();
        let mut href: Option<String> = None;
        for sub in child.children().filter(|n| n.is_element()) {
            let tag = sub.tag_name().name();
            if tag.eq_ignore_ascii_case("navLabel") {
                title = collect_node_text(sub);
            } else if tag.eq_ignore_ascii_case("content") {
                href = sub.attribute("src").map(|s| s.to_string());
            }
        }
        let children = parse_ncx_navpoints(child, depth + 1);
        if !title.is_empty() || !children.is_empty() {
            out.push(RawOutlineNode {
                title,
                href,
                children,
            });
        }
    }
    out
}

fn parse_ncx(xml: &str) -> Vec<RawOutlineNode> {
    let Ok(doc) = Document::parse(xml) else {
        return Vec::new();
    };
    if let Some(nav_map) = doc
        .descendants()
        .find(|n| n.is_element() && n.tag_name().name().eq_ignore_ascii_case("navMap"))
    {
        return parse_ncx_navpoints(nav_map, 0);
    }
    Vec::new()
}

fn collect_titles_by_path(
    nodes: &[RawOutlineNode],
    base_path: &str,
    out: &mut HashMap<String, String>,
) {
    for node in nodes {
        if let Some(href) = &node.href {
            if let Some(path) = resolve_relative_archive_path(href, base_path) {
                if let Some(title) = collapse_whitespace(&node.title) {
                    out.entry(path).or_insert(title);
                }
            }
        }
        collect_titles_by_path(&node.children, base_path, out);
    }
}

fn build_outline_items(
    nodes: &[RawOutlineNode],
    base_path: &str,
    chapter_index_by_path: &HashMap<String, usize>,
    level: usize,
    prefix: &str,
    count: &mut usize,
) -> Vec<EpubOutlineItem> {
    if level > MAX_OUTLINE_DEPTH || *count >= MAX_OUTLINE_NODES {
        return Vec::new();
    }
    let mut items = Vec::new();
    for (idx, node) in nodes.iter().enumerate() {
        if *count >= MAX_OUTLINE_NODES {
            break;
        }
        let id = format!("{prefix}.{idx}");
        let children = build_outline_items(
            &node.children,
            base_path,
            chapter_index_by_path,
            level + 1,
            &id,
            count,
        );
        let resolved_idx = node
            .href
            .as_deref()
            .and_then(|h| resolve_relative_archive_path(h, base_path))
            .and_then(|p| chapter_index_by_path.get(&p).copied())
            .or_else(|| children.first().map(|c| c.chapter_index));

        if let Some(chapter_index) = resolved_idx {
            let title = collapse_whitespace(&node.title)
                .unwrap_or_else(|| format!("Section {}", chapter_index + 1));
            let fragment = node.href.as_deref().and_then(extract_fragment);
            *count += 1;
            items.push(EpubOutlineItem {
                id,
                title,
                level,
                chapter_index,
                fragment,
                children,
            });
        } else {
            items.extend(children);
        }
    }
    items
}

struct LoadedEpub {
    package: ParsedEpubPackage,
    cover_archive_path: Option<String>,
    manifest_by_path: HashMap<String, ManifestItem>,
}

fn load_epub_internal(data: &[u8]) -> Result<(LoadedEpub, ZipLookup), EpubError> {
    if !has_zip_header(data) {
        return Err(EpubError::InvalidArchive);
    }
    let mut archive = ZipArchive::new(Cursor::new(data)).map_err(|_| EpubError::InvalidArchive)?;
    let lookup = ZipLookup::build(&mut archive);

    let container_bytes = lookup.read_bytes(&mut archive, "META-INF/container.xml", MAX_XML_BYTES)?;
    let container_xml = String::from_utf8_lossy(&container_bytes);
    let raw_opf_path = parse_container_opf_path(&container_xml)
        .ok_or_else(|| EpubError::Corrupted("container.xml sans rootfile".into()))?;
    let opf_path = resolve_relative_archive_path(&raw_opf_path, "")
        .ok_or_else(|| EpubError::Corrupted("chemin OPF invalide".into()))?;

    let opf_bytes = lookup.read_bytes(&mut archive, &opf_path, MAX_XML_BYTES)?;
    let opf_xml = String::from_utf8_lossy(&opf_bytes);
    let parsed_opf = parse_opf(&opf_xml, &opf_path)?;

    let mut manifest_by_id: HashMap<String, ManifestItem> = HashMap::new();
    let mut manifest_by_path: HashMap<String, ManifestItem> = HashMap::new();
    for item in &parsed_opf.manifest_items {
        manifest_by_id
            .entry(item.id.clone())
            .or_insert_with(|| item.clone());
        manifest_by_path
            .entry(item.archive_path.clone())
            .or_insert_with(|| item.clone());
    }

    // Cover detection
    let cover_archive_path = parsed_opf
        .manifest_items
        .iter()
        .find(|m| {
            m.properties
                .as_deref()
                .map(|p| p.split_whitespace().any(|tok| tok == "cover-image"))
                .unwrap_or(false)
        })
        .or_else(|| {
            parsed_opf
                .cover_meta_id
                .as_deref()
                .and_then(|cid| manifest_by_id.get(cid))
        })
        .or_else(|| {
            parsed_opf.manifest_items.iter().find(|m| {
                m.media_type.starts_with("image/")
                    && (m.id.to_ascii_lowercase().contains("cover")
                        || m.archive_path.to_ascii_lowercase().contains("cover"))
            })
        })
        .filter(|m| m.media_type.starts_with("image/") && lookup.contains(&m.archive_path))
        .map(|m| m.archive_path.clone());

    // TOC extraction
    let mut titles_by_path: HashMap<String, String> = HashMap::new();
    let mut epub3_nav: Option<(String, Vec<RawOutlineNode>)> = None;
    let mut epub2_ncx: Option<(String, Vec<RawOutlineNode>)> = None;

    if let Some(nav_item) = parsed_opf.manifest_items.iter().find(|m| {
        m.properties
            .as_deref()
            .map(|p| p.split_whitespace().any(|tok| tok == "nav"))
            .unwrap_or(false)
    }) {
        if let Ok(bytes) = lookup.read_bytes(&mut archive, &nav_item.archive_path, MAX_XML_BYTES) {
            let nodes = parse_epub3_nav(&String::from_utf8_lossy(&bytes));
            if !nodes.is_empty() {
                collect_titles_by_path(&nodes, &nav_item.archive_path, &mut titles_by_path);
                epub3_nav = Some((nav_item.archive_path.clone(), nodes));
            }
        }
    }

    let ncx_item = parsed_opf
        .spine_toc_id
        .as_deref()
        .and_then(|id| manifest_by_id.get(id))
        .or_else(|| {
            parsed_opf
                .manifest_items
                .iter()
                .find(|m| m.media_type.eq_ignore_ascii_case("application/x-dtbncx+xml"))
        });

    if let Some(ncx) = ncx_item {
        if let Ok(bytes) = lookup.read_bytes(&mut archive, &ncx.archive_path, MAX_XML_BYTES) {
            let nodes = parse_ncx(&String::from_utf8_lossy(&bytes));
            if !nodes.is_empty() {
                collect_titles_by_path(&nodes, &ncx.archive_path, &mut titles_by_path);
                epub2_ncx = Some((ncx.archive_path.clone(), nodes));
            }
        }
    }

    let mut chapters = Vec::new();
    let mut chapter_index_by_path = HashMap::new();
    for idref in &parsed_opf.spine_idrefs {
        if let Some(item) = manifest_by_id.get(idref) {
            if !lookup.contains(&item.archive_path) {
                continue;
            }
            let idx = chapters.len();
            let title = titles_by_path
                .get(&item.archive_path)
                .cloned()
                .unwrap_or_else(|| format!("Chapitre {}", idx + 1));
            chapter_index_by_path
                .entry(item.archive_path.clone())
                .or_insert(idx);
            chapters.push(EpubChapterInfo {
                index: idx,
                id_ref: idref.clone(),
                archive_path: item.archive_path.clone(),
                title,
            });
        }
    }

    if chapters.is_empty() {
        return Err(EpubError::EmptySpine);
    }

    let outline = if let Some((base, nodes)) = epub3_nav {
        let mut count = 0;
        let items = build_outline_items(
            &nodes,
            &base,
            &chapter_index_by_path,
            0,
            "nav",
            &mut count,
        );
        if items.is_empty() {
            fallback_spine_outline(&chapters)
        } else {
            items
        }
    } else if let Some((base, nodes)) = epub2_ncx {
        let mut count = 0;
        let items = build_outline_items(
            &nodes,
            &base,
            &chapter_index_by_path,
            0,
            "ncx",
            &mut count,
        );
        if items.is_empty() {
            fallback_spine_outline(&chapters)
        } else {
            items
        }
    } else {
        fallback_spine_outline(&chapters)
    };

    let package = ParsedEpubPackage {
        title: parsed_opf.title,
        author: parsed_opf.author,
        chapters,
        outline,
    };

    Ok((
        LoadedEpub {
            package,
            cover_archive_path,
            manifest_by_path,
        },
        lookup,
    ))
}

fn fallback_spine_outline(chapters: &[EpubChapterInfo]) -> Vec<EpubOutlineItem> {
    chapters
        .iter()
        .map(|c| EpubOutlineItem {
            id: format!("spine.{}", c.index),
            title: c.title.clone(),
            level: 0,
            chapter_index: c.index,
            fragment: None,
            children: Vec::new(),
        })
        .collect()
}

pub fn parse_epub_summary(data: &[u8]) -> Result<EpubValidationSummary, EpubError> {
    let (loaded, lookup) = load_epub_internal(data)?;
    let cover_image_bytes = if let Some(cover_path) = &loaded.cover_archive_path {
        let mut archive =
            ZipArchive::new(Cursor::new(data)).map_err(|_| EpubError::InvalidArchive)?;
        lookup
            .read_bytes(&mut archive, cover_path, MAX_RESOURCE_BYTES)
            .ok()
    } else {
        None
    };

    Ok(EpubValidationSummary {
        title: loaded.package.title,
        author: loaded.package.author,
        chapter_count: loaded.package.chapters.len() as i32,
        cover_image_bytes,
        sha256: sha256_hex(data),
        file_size_bytes: data.len() as i64,
    })
}

pub fn parse_epub_package(data: &[u8]) -> Result<ParsedEpubPackage, EpubError> {
    let (loaded, _) = load_epub_internal(data)?;
    Ok(loaded.package)
}

pub fn load_sanitized_chapter(
    data: &[u8],
    chapter_index: usize,
) -> Result<SanitizedEpubChapter, EpubError> {
    let (loaded, lookup) = load_epub_internal(data)?;
    let chapter = loaded
        .package
        .chapters
        .get(chapter_index)
        .ok_or(EpubError::ChapterOutOfBounds(chapter_index))?;

    let mut archive = ZipArchive::new(Cursor::new(data)).map_err(|_| EpubError::InvalidArchive)?;
    let raw_bytes = lookup.read_bytes(&mut archive, &chapter.archive_path, MAX_CHAPTER_BYTES)?;
    let raw_html = String::from_utf8_lossy(&raw_bytes).into_owned();

    // Inline local CSS stylesheets referenced via <link rel="stylesheet" href="...">
    let mut inlined_css_blocks = Vec::new();
    let link_re = link_stylesheet_regex();
    for cap in link_re.captures_iter(&raw_html) {
        if let Some(href_match) = cap.get(1) {
            if let Some(css_path) =
                resolve_relative_archive_path(href_match.as_str(), &chapter.archive_path)
            {
                if let Ok(css_bytes) = lookup.read_bytes(&mut archive, &css_path, MAX_XML_BYTES) {
                    let css_text = String::from_utf8_lossy(&css_bytes);
                    inlined_css_blocks.push(sanitize_css(&css_text));
                }
            }
        }
    }

    // Sanitize HTML & inline local safe images as data URLs
    let mut sanitized = sanitize_html(&raw_html);
    sanitized = inline_local_images(
        &sanitized,
        &chapter.archive_path,
        &loaded.manifest_by_path,
        &lookup,
        &mut archive,
    );

    if !inlined_css_blocks.is_empty() {
        let combined_css = inlined_css_blocks.join("\n");
        sanitized = format!("<style>{combined_css}</style>\n{sanitized}");
    }

    let plain_text = extract_plain_text(&sanitized);

    Ok(SanitizedEpubChapter {
        index: chapter.index,
        title: chapter.title.clone(),
        html: sanitized,
        plain_text,
    })
}

pub fn search_epub(data: &[u8], query: &str) -> Result<Vec<EpubSearchMatch>, EpubError> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    let needle = trimmed.to_lowercase();
    let (loaded, lookup) = load_epub_internal(data)?;
    let mut archive = ZipArchive::new(Cursor::new(data)).map_err(|_| EpubError::InvalidArchive)?;
    let mut matches = Vec::new();

    for chapter in &loaded.package.chapters {
        if let Ok(raw_bytes) =
            lookup.read_bytes(&mut archive, &chapter.archive_path, MAX_CHAPTER_BYTES)
        {
            let raw_html = String::from_utf8_lossy(&raw_bytes);
            let sanitized = sanitize_html(&raw_html);
            let plain = extract_plain_text(&sanitized);
            let lower = plain.to_lowercase();

            let mut search_from = 0;
            let mut per_chapter_hits = 0;
            while let Some(pos) = lower[search_from..].find(&needle) {
                let abs_pos = search_from + pos;
                let excerpt = build_excerpt(&plain, abs_pos, needle.len());
                matches.push(EpubSearchMatch {
                    chapter_index: chapter.index,
                    chapter_title: chapter.title.clone(),
                    excerpt,
                    match_offset: abs_pos,
                });
                per_chapter_hits += 1;
                if per_chapter_hits >= 20 || matches.len() >= 200 {
                    break;
                }
                search_from = abs_pos + needle.len().max(1);
                while search_from < lower.len() && !lower.is_char_boundary(search_from) {
                    search_from += 1;
                }
            }
            if matches.len() >= 200 {
                break;
            }
        }
    }

    Ok(matches)
}

fn build_excerpt(plain: &str, byte_offset: usize, match_len: usize) -> String {
    let mut start = byte_offset.saturating_sub(60);
    while start > 0 && !plain.is_char_boundary(start) {
        start -= 1;
    }
    let mut end = (byte_offset + match_len + 80).min(plain.len());
    while end < plain.len() && !plain.is_char_boundary(end) {
        end += 1;
    }
    let mut snippet = plain[start..end].trim().to_string();
    if start > 0 {
        snippet = format!("…{snippet}");
    }
    if end < plain.len() {
        snippet.push('…');
    }
    snippet
}

// ============================================================================
// Strict HTML & CSS Sanitizer
// ============================================================================

fn css_import_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r#"(?is)@import\s+(?:url\(\s*)?["']?\s*(?:https?:|//|javascript:|vbscript:|file:|ftp:|data:)[^;]*;?"#,
        )
        .unwrap()
    })
}

fn css_url_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r#"(?is)url\(\s*["']?\s*(?:https?:|//|javascript:|vbscript:|file:|ftp:|data:text/html)[^)]*\)"#,
        )
        .unwrap()
    })
}

fn css_expression_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"(?is)expression\s*\([^)]*\)"#).unwrap())
}

fn link_stylesheet_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r#"(?is)<link\b[^>]*\bhref\s*=\s*["']([^"']+)["'][^>]*>"#).unwrap()
    })
}

fn img_src_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r#"(?is)(<(?:img|image)\b[^>]*\b(?:src|href|xlink:href)\s*=\s*)(["'])([^"']+)(["'])"#)
            .unwrap()
    })
}

pub fn sanitize_css(css: &str) -> String {
    let mut current = css.to_string();
    for _ in 0..8 {
        let next = css_import_regex().replace_all(&current, "").into_owned();
        let next = css_url_regex().replace_all(&next, "none").into_owned();
        let next = css_expression_regex().replace_all(&next, "none").into_owned();
        if next == current {
            return next;
        }
        current = next;
    }
    String::new()
}

fn decode_basic_entities(raw: &str) -> String {
    let mut s = raw
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&nbsp;", " ");

    // Decode simple numeric entities like &#106; or &#x6a; used to obfuscate javascript:
    static NUM_ENTITY: OnceLock<Regex> = OnceLock::new();
    let re = NUM_ENTITY
        .get_or_init(|| Regex::new(r"&#(?:x([0-9a-fA-F]{1,6})|([0-9]{1,7}));?").unwrap());
    s = re
        .replace_all(&s, |caps: &regex::Captures<'_>| {
            let code = if let Some(hex_m) = caps.get(1) {
                u32::from_str_radix(hex_m.as_str(), 16).ok()
            } else if let Some(dec_m) = caps.get(2) {
                dec_m.as_str().parse::<u32>().ok()
            } else {
                None
            };
            code.and_then(char::from_u32)
                .map(|c| c.to_string())
                .unwrap_or_default()
        })
        .into_owned();
    s
}

fn normalized_uri_for_inspection(raw: &str) -> String {
    let decoded = decode_basic_entities(raw);
    decoded
        .chars()
        .filter(|c| !c.is_control() && !c.is_whitespace())
        .collect::<String>()
        .to_ascii_lowercase()
}

fn is_dangerous_script_uri(raw: &str) -> bool {
    let norm = normalized_uri_for_inspection(raw);
    norm.starts_with("javascript:")
        || norm.starts_with("vbscript:")
        || norm.starts_with("data:text/html")
        || norm.starts_with("data:application/xhtml")
        || norm.starts_with("data:image/svg+xml")
}

fn is_external_or_disallowed_subresource_uri(raw: &str) -> bool {
    let norm = normalized_uri_for_inspection(raw);
    if is_dangerous_script_uri(raw) {
        return true;
    }
    if norm.starts_with("http:")
        || norm.starts_with("https:")
        || norm.starts_with("//")
        || norm.starts_with("ftp:")
        || norm.starts_with("file:")
        || norm.starts_with("ws:")
        || norm.starts_with("wss:")
    {
        return true;
    }
    if norm.starts_with("data:") {
        let allowed_img = norm.starts_with("data:image/png;base64,")
            || norm.starts_with("data:image/jpeg;base64,")
            || norm.starts_with("data:image/jpg;base64,")
            || norm.starts_with("data:image/gif;base64,")
            || norm.starts_with("data:image/webp;base64,")
            || norm.starts_with("data:image/avif;base64,");
        return !allowed_img;
    }
    false
}

/// Strictly strips `<script>`, `<iframe>`, `<object>`, `<embed>`, `<applet>`, `<form>`, `<base>`,
/// dangerous `<meta>`/`<link>`, inline `on*` handlers, `srcdoc`, `javascript:`/`data:text/html`,
/// and external `http://`/`https://` subresource URLs.
pub fn sanitize_html(raw_html: &str) -> String {
    let mut current = raw_html.to_string();
    for _ in 0..4 {
        let next = sanitize_html_pass(&current);
        if next == current {
            return next;
        }
        current = next;
    }
    current.replace('<', "&lt;")
}

fn sanitize_html_pass(html: &str) -> String {
    let forbidden_containers: HashSet<&str> = ["script", "iframe", "object", "applet", "form"]
        .into_iter()
        .collect();
    let forbidden_void: HashSet<&str> = ["embed", "base"].into_iter().collect();

    let mut out = String::with_capacity(html.len());
    let bytes = html.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        let Some(rel_lt) = html[i..].find('<') else {
            out.push_str(&html[i..]);
            break;
        };
        let lt = i + rel_lt;
        out.push_str(&html[i..lt]);

        if lt + 1 >= len {
            out.push_str("&lt;");
            break;
        }

        // Comments <!-- ... -->
        if html[lt..].starts_with("<!--") {
            if let Some(end_rel) = html[lt + 4..].find("-->") {
                i = lt + 4 + end_rel + 3;
                continue;
            } else {
                break;
            }
        }

        // Processing instructions <?...?>
        if bytes[lt + 1] == b'?' {
            if let Some(end_rel) = html[lt + 2..].find('>') {
                i = lt + 2 + end_rel + 1;
                continue;
            } else {
                break;
            }
        }

        // Declarations <!...>
        if bytes[lt + 1] == b'!' {
            if let Some(end_rel) = html[lt + 2..].find('>') {
                let decl = &html[lt..lt + 2 + end_rel + 1];
                if decl.to_ascii_lowercase().starts_with("<!doctype ") && !decl[2..].contains('<') {
                    out.push_str(decl);
                }
                i = lt + 2 + end_rel + 1;
                continue;
            } else {
                break;
            }
        }

        // Find end of tag respecting quotes
        let Some(gt) = find_tag_end(html, lt) else {
            out.push_str("&lt;");
            i = lt + 1;
            continue;
        };

        let raw_tag = &html[lt..=gt];
        let inner = raw_tag[1..raw_tag.len() - 1].trim();
        if inner.is_empty() {
            i = gt + 1;
            continue;
        }

        // Closing tag
        if let Some(rest) = inner.strip_prefix('/') {
            let name = rest.split_whitespace().next().unwrap_or("");
            let lower = name.to_ascii_lowercase();
            if is_valid_tag_name(name)
                && !forbidden_containers.contains(lower.as_str())
                && !forbidden_void.contains(lower.as_str())
                && lower != "link"
            {
                out.push_str("</");
                out.push_str(name);
                out.push('>');
            }
            i = gt + 1;
            continue;
        }

        // Opening tag
        let name_end = inner
            .find(|c: char| c.is_whitespace() || c == '/')
            .unwrap_or(inner.len());
        let tag_name = &inner[..name_end];
        if !is_valid_tag_name(tag_name) {
            out.push_str("&lt;");
            i = lt + 1;
            continue;
        }
        let lower_name = tag_name.to_ascii_lowercase();
        let self_closing = inner.ends_with('/');

        if forbidden_containers.contains(lower_name.as_str()) {
            if self_closing {
                i = gt + 1;
                continue;
            }
            if let Some(after_close) = find_closing_tag_end(html, gt + 1, &lower_name) {
                i = after_close;
                continue;
            } else {
                break;
            }
        }

        if forbidden_void.contains(lower_name.as_str()) || lower_name == "link" {
            i = gt + 1;
            continue;
        }

        if lower_name == "style" {
            if self_closing {
                i = gt + 1;
                continue;
            }
            if let Some((body_end, after_close)) = find_closing_tag_bounds(html, gt + 1, "style") {
                let css_body = sanitize_css(&html[gt + 1..body_end]);
                out.push_str("<style>");
                out.push_str(&css_body.replace('<', "\\3C "));
                out.push_str("</style>");
                i = after_close;
                continue;
            } else {
                let css_body = sanitize_css(&html[gt + 1..]);
                out.push_str("<style>");
                out.push_str(&css_body.replace('<', "\\3C "));
                out.push_str("</style>");
                break;
            }
        }

        // Sanitize attributes on normal tag
        let attr_str = inner[name_end..].trim().trim_end_matches('/').trim();
        let attrs = parse_html_attributes(attr_str);

        if lower_name == "meta" {
            let blocked_meta = attrs.iter().any(|(k, v)| {
                k.eq_ignore_ascii_case("http-equiv")
                    && v.as_deref()
                        .map(|val| {
                            let n = normalized_uri_for_inspection(val);
                            n == "refresh"
                                || n == "content-security-policy"
                                || n == "set-cookie"
                        })
                        .unwrap_or(false)
            });
            if blocked_meta {
                i = gt + 1;
                continue;
            }
        }

        out.push('<');
        out.push_str(tag_name);
        for (attr_name, attr_val) in attrs {
            if !is_valid_attr_name(&attr_name) {
                continue;
            }
            let lower_attr = attr_name.to_ascii_lowercase();
            // Strip all inline event handlers on* and srcdoc
            if lower_attr.starts_with("on") || lower_attr == "srcdoc" {
                continue;
            }

            if lower_attr == "href" || lower_attr == "xlink:href" {
                if let Some(val) = attr_val {
                    if is_dangerous_script_uri(&val) {
                        out.push(' ');
                        out.push_str(&attr_name);
                        out.push_str("=\"#\"");
                        continue;
                    }
                    if lower_name != "a" && is_external_or_disallowed_subresource_uri(&val) {
                        continue;
                    }
                    write_escaped_attr(&mut out, &attr_name, &val);
                } else {
                    out.push(' ');
                    out.push_str(&attr_name);
                }
                continue;
            }

            if matches!(
                lower_attr.as_str(),
                "src" | "poster" | "data" | "background" | "formaction" | "action" | "ping"
            ) {
                if let Some(val) = attr_val {
                    if is_external_or_disallowed_subresource_uri(&val) {
                        continue;
                    }
                    write_escaped_attr(&mut out, &attr_name, &val);
                }
                continue;
            }

            if lower_attr == "srcset" {
                if let Some(val) = attr_val {
                    let filtered: Vec<&str> = val
                        .split(',')
                        .map(|s| s.trim())
                        .filter(|entry| {
                            let url_part = entry.split_whitespace().next().unwrap_or("");
                            !url_part.is_empty()
                                && !is_external_or_disallowed_subresource_uri(url_part)
                        })
                        .collect();
                    if !filtered.is_empty() {
                        write_escaped_attr(&mut out, &attr_name, &filtered.join(", "));
                    }
                }
                continue;
            }

            if lower_attr == "style" {
                if let Some(val) = attr_val {
                    let cleaned = sanitize_css(&decode_basic_entities(&val));
                    if !cleaned.trim().is_empty() {
                        write_escaped_attr(&mut out, &attr_name, &cleaned);
                    }
                }
                continue;
            }

            if let Some(val) = attr_val {
                write_escaped_attr(&mut out, &attr_name, &val);
            } else {
                out.push(' ');
                out.push_str(&attr_name);
            }
        }

        if self_closing {
            out.push_str(" />");
        } else {
            out.push('>');
        }
        i = gt + 1;
    }

    out
}

fn write_escaped_attr(out: &mut String, name: &str, value: &str) {
    out.push(' ');
    out.push_str(name);
    out.push_str("=\"");
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("&quot;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            _ => out.push(ch),
        }
    }
    out.push('"');
}

fn find_tag_end(html: &str, start: usize) -> Option<usize> {
    let bytes = html.as_bytes();
    let mut i = start + 1;
    let mut quote: Option<u8> = None;
    while i < bytes.len() {
        let b = bytes[i];
        if let Some(q) = quote {
            if b == q {
                quote = None;
            }
        } else if b == b'"' || b == b'\'' {
            quote = Some(b);
        } else if b == b'>' {
            return Some(i);
        }
        i += 1;
    }
    None
}

fn find_closing_tag_bounds(html: &str, start: usize, lower_tag: &str) -> Option<(usize, usize)> {
    let lower_slice = html[start..].to_ascii_lowercase();
    let pattern = format!("</{lower_tag}");
    let mut offset = 0;
    while let Some(pos) = lower_slice[offset..].find(&pattern) {
        let abs = start + offset + pos;
        let after_name = abs + pattern.len();
        if let Some(next_b) = html.as_bytes().get(after_name) {
            if *next_b == b'>' {
                return Some((abs, after_name + 1));
            }
            if next_b.is_ascii_whitespace() || *next_b == b'/' {
                if let Some(gt_rel) = html[after_name..].find('>') {
                    return Some((abs, after_name + gt_rel + 1));
                }
            }
        }
        offset += pos + pattern.len();
    }
    None
}

fn find_closing_tag_end(html: &str, start: usize, lower_tag: &str) -> Option<usize> {
    find_closing_tag_bounds(html, start, lower_tag).map(|(_, after)| after)
}

fn is_valid_tag_name(name: &str) -> bool {
    !name.is_empty()
        && name.as_bytes()[0].is_ascii_alphabetic()
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b':' | b'_'))
}

fn is_valid_attr_name(name: &str) -> bool {
    !name.is_empty()
        && name.as_bytes()[0].is_ascii_alphabetic()
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b':' | b'_' | b'.'))
}

fn parse_html_attributes(input: &str) -> Vec<(String, Option<String>)> {
    let mut attrs = Vec::new();
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        while i < len && (bytes[i].is_ascii_whitespace() || bytes[i] == b'/') {
            i += 1;
        }
        if i >= len {
            break;
        }
        let name_start = i;
        while i < len
            && !bytes[i].is_ascii_whitespace()
            && bytes[i] != b'='
            && bytes[i] != b'/'
        {
            i += 1;
        }
        let name = input[name_start..i].to_string();
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i < len && bytes[i] == b'=' {
            i += 1;
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if i >= len {
                attrs.push((name, Some(String::new())));
                break;
            }
            if bytes[i] == b'"' || bytes[i] == b'\'' {
                let q = bytes[i];
                i += 1;
                let val_start = i;
                while i < len && bytes[i] != q {
                    i += 1;
                }
                let val = input[val_start..i].to_string();
                if i < len {
                    i += 1;
                }
                attrs.push((name, Some(val)));
            } else {
                let val_start = i;
                while i < len && !bytes[i].is_ascii_whitespace() {
                    i += 1;
                }
                let val = input[val_start..i].to_string();
                attrs.push((name, Some(val)));
            }
        } else {
            attrs.push((name, None));
        }
    }
    attrs
}

fn inline_local_images(
    sanitized_html: &str,
    chapter_path: &str,
    manifest_by_path: &HashMap<String, ManifestItem>,
    lookup: &ZipLookup,
    archive: &mut ZipArchive<Cursor<&[u8]>>,
) -> String {
    img_src_regex()
        .replace_all(sanitized_html, |caps: &regex::Captures<'_>| {
            let prefix = &caps[1];
            let q1 = &caps[2];
            let src = &caps[3];
            let q2 = &caps[4];

            if src.starts_with("data:") {
                return caps[0].to_string();
            }

            if let Some(resolved) = resolve_relative_archive_path(src, chapter_path) {
                let mime = manifest_by_path
                    .get(&resolved)
                    .map(|m| m.media_type.as_str())
                    .unwrap_or_else(|| guess_image_mime(&resolved));
                if matches!(
                    mime,
                    "image/png"
                        | "image/jpeg"
                        | "image/jpg"
                        | "image/gif"
                        | "image/webp"
                        | "image/avif"
                ) {
                    if let Ok(bytes) = lookup.read_bytes(archive, &resolved, MAX_RESOURCE_BYTES) {
                        let b64 = BASE64_STANDARD.encode(&bytes);
                        return format!("{prefix}{q1}data:{mime};base64,{b64}{q2}");
                    }
                }
            }
            caps[0].to_string()
        })
        .into_owned()
}

fn guess_image_mime(path: &str) -> &'static str {
    let lower = path.to_ascii_lowercase();
    if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg"
    } else if lower.ends_with(".gif") {
        "image/gif"
    } else if lower.ends_with(".webp") {
        "image/webp"
    } else if lower.ends_with(".avif") {
        "image/avif"
    } else {
        "application/octet-stream"
    }
}

pub fn extract_plain_text(html: &str) -> String {
    static STYLE_RE: OnceLock<Regex> = OnceLock::new();
    static TAG_RE: OnceLock<Regex> = OnceLock::new();
    let without_style = STYLE_RE
        .get_or_init(|| Regex::new(r"(?is)<style\b[^>]*>.*?</style>").unwrap())
        .replace_all(html, " ");
    let without_tags = TAG_RE
        .get_or_init(|| Regex::new(r"(?s)<[^>]+>").unwrap())
        .replace_all(&without_style, " ");
    let decoded = decode_basic_entities(&without_tags);
    collapse_whitespace(&decoded).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::SimpleFileOptions;

    pub fn build_test_epub_bytes(chapter_html: &str) -> Vec<u8> {
        let mut buf = Cursor::new(Vec::new());
        {
            let mut zip = zip::ZipWriter::new(&mut buf);
            let opts = SimpleFileOptions::default();

            zip.start_file("mimetype", opts).unwrap();
            zip.write_all(b"application/epub+zip").unwrap();

            zip.start_file("META-INF/container.xml", opts).unwrap();
            zip.write_all(
                br#"<?xml version="1.0"?>
                <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
                  <rootfiles>
                    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
                  </rootfiles>
                </container>"#,
            )
            .unwrap();

            zip.start_file("OEBPS/content.opf", opts).unwrap();
            zip.write_all(
                br#"<?xml version="1.0" encoding="utf-8"?>
                <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
                  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                    <dc:title>Le Tour du monde en 80 jours</dc:title>
                    <dc:creator>Jules Verne</dc:creator>
                  </metadata>
                  <manifest>
                    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
                    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
                    <item id="img1" href="cover.png" media-type="image/png" properties="cover-image"/>
                  </manifest>
                  <spine>
                    <itemref idref="ch1"/>
                  </spine>
                </package>"#,
            )
            .unwrap();

            zip.start_file("OEBPS/nav.xhtml", opts).unwrap();
            zip.write_all(
                br#"<?xml version="1.0" encoding="utf-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
                  <body>
                    <nav epub:type="toc">
                      <ol>
                        <li><a href="ch1.xhtml#start">Chapitre Premier</a></li>
                      </ol>
                    </nav>
                  </body>
                </html>"#,
            )
            .unwrap();

            zip.start_file("OEBPS/ch1.xhtml", opts).unwrap();
            zip.write_all(chapter_html.as_bytes()).unwrap();

            // Minimal valid 1x1 PNG
            let png_bytes: &[u8] = &[
                137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0,
                1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 10, 73, 68, 65, 84, 120, 156, 99, 0,
                1, 0, 0, 5, 0, 1, 13, 10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
            ];
            zip.start_file("OEBPS/cover.png", opts).unwrap();
            zip.write_all(png_bytes).unwrap();

            zip.finish().unwrap();
        }
        buf.into_inner()
    }

    #[test]
    fn epub_parser_extracts_metadata_toc_cover_and_searches() {
        let html = r#"<html xmlns="http://www.w3.org/1999/xhtml"><body>
            <h1 id="start">Chapitre Premier</h1>
            <p>Phileas Fogg habitait Savile Row à Londres.</p>
            <img src="cover.png" alt="Couverture"/>
        </body></html>"#;
        let data = build_test_epub_bytes(html);

        let summary = parse_epub_summary(&data).unwrap();
        assert_eq!(summary.title.as_deref(), Some("Le Tour du monde en 80 jours"));
        assert_eq!(summary.author.as_deref(), Some("Jules Verne"));
        assert_eq!(summary.chapter_count, 1);
        assert!(summary.cover_image_bytes.is_some());

        let pkg = parse_epub_package(&data).unwrap();
        assert_eq!(pkg.chapters.len(), 1);
        assert_eq!(pkg.chapters[0].title, "Chapitre Premier");
        assert_eq!(pkg.outline.len(), 1);
        assert_eq!(pkg.outline[0].fragment.as_deref(), Some("start"));

        let ch = load_sanitized_chapter(&data, 0).unwrap();
        assert!(ch.html.contains("data:image/png;base64,"));
        assert!(ch.plain_text.contains("Phileas Fogg"));

        let hits = search_epub(&data, "Phileas").unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].chapter_index, 0);
        assert!(hits[0].excerpt.contains("Phileas Fogg"));
    }

    #[test]
    fn epub_sanitizer_strips_scripts_handlers_forms_and_external_loads() {
        let malicious = r#"<html><head>
            <meta http-equiv="refresh" content="0;url=https://evil.example"/>
            <link rel="stylesheet" href="https://evil.example/a.css"/>
            <style>
                @import url("https://evil.example/track.css");
                body { background: url(https://evil.example/px.gif); width: expression(alert(1)); color: #111; }
            </style>
        </head><body>
            <script>alert('xss')</script>
            <iframe src="https://evil.example/frame"></iframe>
            <object data="https://evil.example/obj"></object>
            <embed src="https://evil.example/emb"/>
            <form action="https://evil.example/steal"><input type="text"/></form>
            <p onclick="evil()" onmouseover="evil2()">Texte sûr</p>
            <a href="javascript:alert(1)">Lien malveillant</a>
            <a href="&#x6a;avascript:alert(2)">Lien encodé</a>
            <img src="https://evil.example/tracker.png" onerror="alert(3)"/>
            <img src="data:text/html;base64,PHNjcmlwdD4="/>
            <img src="cover.png"/>
        </body></html>"#;

        let data = build_test_epub_bytes(malicious);
        let ch = load_sanitized_chapter(&data, 0).unwrap();
        let lower = ch.html.to_ascii_lowercase();

        assert!(!lower.contains("<script"));
        assert!(!lower.contains("alert("));
        assert!(!lower.contains("<iframe"));
        assert!(!lower.contains("<object"));
        assert!(!lower.contains("<embed"));
        assert!(!lower.contains("<form"));
        assert!(!lower.contains("onclick"));
        assert!(!lower.contains("onmouseover"));
        assert!(!lower.contains("onerror"));
        assert!(!lower.contains("javascript:"));
        assert!(!lower.contains("https://evil.example"));
        assert!(!lower.contains("data:text/html"));
        assert!(!lower.contains("http-equiv"));
        assert!(ch.html.contains("Texte sûr"));
        assert!(ch.html.contains("data:image/png;base64,"));
    }
}
