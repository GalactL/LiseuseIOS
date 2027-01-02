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
const MAX_CHAPTER_OUTPUT_BYTES: usize = 16 * 1024 * 1024;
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
    load_sanitized_chapter_with_budget(data, chapter_index, MAX_CHAPTER_OUTPUT_BYTES)
}

fn load_sanitized_chapter_with_budget(
    data: &[u8],
    chapter_index: usize,
    max_output_bytes: usize,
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

    // Sanitize HTML first using strict tag/attribute/scheme allowlist
    let mut sanitized = sanitize_html(&raw_html);
    if sanitized.len() > max_output_bytes {
        return Err(EpubError::ResourceTooLarge);
    }

    // Inline local CSS stylesheets ONLY when <link> explicitly has rel="stylesheet" (case-insensitive token)
    let mut seen_css_paths: HashSet<String> = HashSet::new();
    let mut inlined_css_blocks: Vec<String> = Vec::new();
    let mut css_bytes_used: usize = 0;
    let css_budget = max_output_bytes.saturating_sub(sanitized.len());

    for raw_href in extract_stylesheet_link_hrefs(&raw_html) {
        if let Some(css_path) = resolve_relative_archive_path(&raw_href, &chapter.archive_path) {
            if !seen_css_paths.insert(css_path.clone()) {
                continue;
            }
            let remaining = css_budget.saturating_sub(css_bytes_used);
            if remaining == 0 {
                break;
            }
            if let Ok(css_bytes) =
                lookup.read_bytes(&mut archive, &css_path, MAX_XML_BYTES.min(remaining))
            {
                let css_text = String::from_utf8_lossy(&css_bytes);
                let cleaned_css = sanitize_css(&css_text);
                if !cleaned_css.trim().is_empty() && cleaned_css.len() <= remaining {
                    css_bytes_used += cleaned_css.len() + 1;
                    inlined_css_blocks.push(cleaned_css);
                }
            }
        }
    }

    // Compute remaining budget for inlined images (accounting for <style> wrapper)
    let style_prefix = if !inlined_css_blocks.is_empty() {
        let combined_css = inlined_css_blocks.join("\n");
        // Defense-in-depth: sanitize_css already escapes all '<' as '\3C ', guarantee no raw '<'
        let safe_css = combined_css.replace('<', "\\3C ");
        format!("<style>{safe_css}</style>\n")
    } else {
        String::new()
    };

    let image_budget = max_output_bytes.saturating_sub(style_prefix.len());
    let mut asset_cache: HashMap<String, Option<String>> = HashMap::new();
    sanitized = inline_local_images_bounded(
        &sanitized,
        &chapter.archive_path,
        &loaded.manifest_by_path,
        &lookup,
        &mut archive,
        &mut asset_cache,
        image_budget,
    );

    if !style_prefix.is_empty() {
        sanitized = format!("{style_prefix}{sanitized}");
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
// Strict Allowlist HTML & CSS Sanitizer
// ============================================================================

fn css_expression_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"(?is)expression\s*\([^)]*\)"#).unwrap())
}

fn css_legacy_behavior_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r#"(?is)(?:-moz-binding|behavior)\s*:[^;{}]*"#).unwrap())
}

fn img_src_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r#"(?is)(<(?:img|image)\b[^>]*\b(?:src|href|xlink:href)\s*=\s*)(["'])([^"']*)(["'])"#)
            .unwrap()
    })
}

/// Extracts `href` values ONLY from `<link>` tags outside comments/scripts/styles that
/// explicitly declare `rel="stylesheet"` (case-insensitive whitespace-separated token).
fn extract_stylesheet_link_hrefs(raw_html: &str) -> Vec<String> {
    let mut hrefs = Vec::new();
    let bytes = raw_html.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        let Some(rel_lt) = raw_html[i..].find('<') else {
            break;
        };
        let lt = i + rel_lt;
        if lt + 1 >= len {
            break;
        }
        if raw_html[lt..].starts_with("<!--") {
            if let Some(end_rel) = raw_html[lt + 4..].find("-->") {
                i = lt + 4 + end_rel + 3;
                continue;
            } else {
                break;
            }
        }
        let Some(gt) = find_tag_end(raw_html, lt) else {
            i = lt + 1;
            continue;
        };
        let inner = raw_html[lt + 1..gt].trim();
        if inner.is_empty() || inner.starts_with('/') || inner.starts_with('!') || inner.starts_with('?') {
            i = gt + 1;
            continue;
        }
        let name_end = inner
            .find(|c: char| c.is_whitespace() || c == '/')
            .unwrap_or(inner.len());
        let tag_lower = inner[..name_end].to_ascii_lowercase();
        let self_closing = inner.ends_with('/');

        if matches!(tag_lower.as_str(), "script" | "style" | "iframe" | "template") && !self_closing {
            if let Some(after_close) = find_closing_tag_end(raw_html, gt + 1, &tag_lower) {
                i = after_close;
                continue;
            } else {
                break;
            }
        }

        if tag_lower == "link" {
            let attr_str = inner[name_end..].trim().trim_end_matches('/').trim();
            let attrs = parse_html_attributes(attr_str);
            let mut is_stylesheet = false;
            let mut href_val: Option<String> = None;
            for (k, v) in attrs {
                if k.eq_ignore_ascii_case("rel") {
                    if let Some(raw_rel) = v {
                        let decoded_rel = decode_html5_entities(&raw_rel);
                        if decoded_rel
                            .split_whitespace()
                            .any(|tok| tok.eq_ignore_ascii_case("stylesheet"))
                        {
                            is_stylesheet = true;
                        }
                    }
                } else if k.eq_ignore_ascii_case("href") {
                    if let Some(raw_href) = v {
                        href_val = Some(decode_html5_entities(&raw_href));
                    }
                }
            }
            if is_stylesheet {
                if let Some(h) = href_val {
                    hrefs.push(h);
                }
            }
        }

        i = gt + 1;
    }

    hrefs
}

/// Strips all CSS comments (`/* ... */`, including unclosed comments to EOF).
fn strip_css_comments(input: &str) -> String {
    let mut current = input.to_string();
    for _ in 0..8 {
        let mut out = String::with_capacity(current.len());
        let mut i = 0;
        let bytes = current.as_bytes();
        let mut quote: Option<u8> = None;
        let mut changed = false;

        while i < bytes.len() {
            let b = bytes[i];
            if let Some(q) = quote {
                out.push(b as char);
                if b == b'\\' && i + 1 < bytes.len() {
                    i += 1;
                    out.push(bytes[i] as char);
                } else if b == q {
                    quote = None;
                }
                i += 1;
                continue;
            }
            if b == b'"' || b == b'\'' {
                quote = Some(b);
                out.push(b as char);
                i += 1;
                continue;
            }
            if b == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                changed = true;
                out.push(' ');
                if let Some(end_rel) = current[i + 2..].find("*/") {
                    i = i + 2 + end_rel + 2;
                } else {
                    // Unclosed comment: drop to EOF
                    break;
                }
                continue;
            }
            let ch = current[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
        current = out;
        if !changed {
            break;
        }
    }
    current
}

/// Decodes CSS backslash escapes (`\HHHHHH[ \t\r\n\f]?` and `\<char>`) so obfuscated
/// `@\69mport`, `\75rl(...)`, `ht\74ps://`, and `</\73tyle>` cannot bypass inspection.
fn decode_css_escapes(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut chars = input.chars().peekable();

    while let Some(ch) = chars.next() {
        if ch != '\\' {
            out.push(ch);
            continue;
        }
        let Some(&next) = chars.peek() else {
            break;
        };
        // Escaped line continuation
        if next == '\n' || next == '\x0c' {
            chars.next();
            continue;
        }
        if next == '\r' {
            chars.next();
            if chars.peek() == Some(&'\n') {
                chars.next();
            }
            continue;
        }
        if next.is_ascii_hexdigit() {
            let mut hex = String::with_capacity(6);
            while hex.len() < 6 {
                if let Some(&h) = chars.peek() {
                    if h.is_ascii_hexdigit() {
                        hex.push(h);
                        chars.next();
                        continue;
                    }
                }
                break;
            }
            // CSS consumes one optional trailing whitespace after hex escape
            if let Some(&ws) = chars.peek() {
                if ws == ' ' || ws == '\t' || ws == '\n' || ws == '\x0c' {
                    chars.next();
                } else if ws == '\r' {
                    chars.next();
                    if chars.peek() == Some(&'\n') {
                        chars.next();
                    }
                }
            }
            let code = u32::from_str_radix(&hex, 16).unwrap_or(0);
            let decoded = if code == 0 || code > 0x10_FFFF {
                '\u{FFFD}'
            } else {
                char::from_u32(code).unwrap_or('\u{FFFD}')
            };
            out.push(decoded);
        } else {
            chars.next();
            out.push(next);
        }
    }

    out
}

/// Removes ALL CSS `@import` rules (regardless of scheme/target), respecting quotes and parens.
fn strip_css_at_imports(css: &str) -> String {
    let mut out = String::with_capacity(css.len());
    let bytes = css.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        if bytes[i] == b'@'
            && css[i..].len() >= 7
            && css[i..i + 7].eq_ignore_ascii_case("@import")
        {
            let next_after = bytes.get(i + 7).copied();
            let is_boundary = next_after
                .map(|b| !b.is_ascii_alphanumeric() && b != b'-' && b != b'_')
                .unwrap_or(true);
            if is_boundary {
                i += 7;
                let mut quote: Option<u8> = None;
                let mut paren_depth: usize = 0;
                while i < len {
                    let b = bytes[i];
                    if let Some(q) = quote {
                        if b == q {
                            quote = None;
                        }
                        i += 1;
                        continue;
                    }
                    if b == b'"' || b == b'\'' {
                        quote = Some(b);
                        i += 1;
                        continue;
                    }
                    if b == b'(' {
                        paren_depth += 1;
                        i += 1;
                        continue;
                    }
                    if b == b')' {
                        paren_depth = paren_depth.saturating_sub(1);
                        i += 1;
                        continue;
                    }
                    if paren_depth == 0 && b == b';' {
                        i += 1;
                        break;
                    }
                    if paren_depth == 0 && b == b'}' {
                        break;
                    }
                    i += 1;
                }
                continue;
            }
        }
        let ch = css[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }

    out
}

/// Replaces every CSS `url(...)` with `none` unless it is a strict allowlisted
/// `data:image/(png|jpeg|jpg|gif|webp|avif);base64,...` URI.
fn sanitize_css_urls(css: &str) -> String {
    let mut out = String::with_capacity(css.len());
    let bytes = css.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        let prev_is_ident = out
            .bytes()
            .last()
            .map(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
            .unwrap_or(false);

        if !prev_is_ident
            && i + 3 < len
            && css[i..i + 3].eq_ignore_ascii_case("url")
        {
            let mut j = i + 3;
            while j < len && bytes[j].is_ascii_whitespace() {
                j += 1;
            }
            if j < len && bytes[j] == b'(' {
                let content_start = j + 1;
                let mut k = content_start;
                let mut quote: Option<u8> = None;
                let mut found_close = false;
                while k < len {
                    let b = bytes[k];
                    if let Some(q) = quote {
                        if b == q {
                            quote = None;
                        }
                        k += 1;
                        continue;
                    }
                    if b == b'"' || b == b'\'' {
                        quote = Some(b);
                        k += 1;
                        continue;
                    }
                    if b == b')' {
                        found_close = true;
                        break;
                    }
                    k += 1;
                }
                let raw_inner = css[content_start..k].trim();
                let unquoted = if (raw_inner.starts_with('"') && raw_inner.ends_with('"') && raw_inner.len() >= 2)
                    || (raw_inner.starts_with('\'') && raw_inner.ends_with('\'') && raw_inner.len() >= 2)
                {
                    raw_inner[1..raw_inner.len() - 1].trim()
                } else {
                    raw_inner
                };

                if let Some(safe_data_uri) = canonical_allowlisted_raster_data_uri(unquoted) {
                    out.push_str("url(\"");
                    out.push_str(&safe_data_uri);
                    out.push_str("\")");
                } else {
                    out.push_str("none");
                }

                i = if found_close { k + 1 } else { len };
                continue;
            }
        }

        let ch = css[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }

    out
}

pub fn sanitize_css(css: &str) -> String {
    let mut current = css.to_string();
    for _ in 0..6 {
        let no_comments = strip_css_comments(&current);
        let unescaped = decode_css_escapes(&no_comments);
        let no_imports = strip_css_at_imports(&unescaped);
        let safe_urls = sanitize_css_urls(&no_imports);
        let no_expr = css_expression_regex()
            .replace_all(&safe_urls, "none")
            .into_owned();
        let next = css_legacy_behavior_regex()
            .replace_all(&no_expr, "")
            .into_owned();
        if next == current {
            // Escape EVERY '<' as '\3C ' so raw '</style>' breakout is structurally impossible
            return next.replace('<', "\\3C ");
        }
        current = next;
    }
    // Fixpoint did not converge -> fail closed
    String::new()
}

fn lookup_named_html5_entity(name: &str) -> Option<&'static str> {
    match name {
        // Case-sensitive accented/typographic entities first
        "OElig" => Some("Œ"),
        "oelig" => Some("œ"),
        "AElig" => Some("Æ"),
        "aelig" => Some("æ"),
        "Ccedil" => Some("Ç"),
        "ccedil" => Some("ç"),
        "Eacute" => Some("É"),
        "eacute" => Some("é"),
        "Egrave" => Some("È"),
        "egrave" => Some("è"),
        "Ecirc" => Some("Ê"),
        "ecirc" => Some("ê"),
        "Euml" => Some("Ë"),
        "euml" => Some("ë"),
        "Agrave" => Some("À"),
        "agrave" => Some("à"),
        "Acirc" => Some("Â"),
        "acirc" => Some("â"),
        "Icirc" => Some("Î"),
        "icirc" => Some("î"),
        "Iuml" => Some("Ï"),
        "iuml" => Some("ï"),
        "Ocirc" => Some("Ô"),
        "ocirc" => Some("ô"),
        "Ugrave" => Some("Ù"),
        "ugrave" => Some("ù"),
        "Ucirc" => Some("Û"),
        "ucirc" => Some("û"),
        "Uuml" => Some("Ü"),
        "uuml" => Some("ü"),
        "yuml" => Some("ÿ"),
        "ndash" => Some("–"),
        "mdash" => Some("—"),
        "lsquo" => Some("‘"),
        "rsquo" => Some("’"),
        "ldquo" => Some("“"),
        "rdquo" => Some("”"),
        "hellip" => Some("…"),
        "laquo" => Some("«"),
        "raquo" => Some("»"),
        "copy" => Some("©"),
        "reg" => Some("®"),
        "trade" => Some("™"),
        "deg" => Some("°"),
        "euro" => Some("€"),
        "pound" => Some("£"),
        "yen" => Some("¥"),
        "sect" => Some("§"),
        "para" => Some("¶"),
        "middot" => Some("·"),
        "bull" => Some("•"),
        "times" => Some("×"),
        "divide" => Some("÷"),
        "plusmn" => Some("±"),
        "frac12" => Some("½"),
        "frac14" => Some("¼"),
        "frac34" => Some("¾"),
        "ensp" => Some("\u{2002}"),
        "emsp" => Some("\u{2003}"),
        "thinsp" => Some("\u{2009}"),
        "shy" => Some("\u{00AD}"),
        _ => match name.to_ascii_lowercase().as_str() {
            // Security-critical ASCII control & punctuation entities (case-insensitive)
            "tab" => Some("\t"),
            "newline" => Some("\n"),
            "nbsp" => Some(" "),
            "excl" => Some("!"),
            "quot" => Some("\""),
            "num" => Some("#"),
            "dollar" => Some("$"),
            "percnt" => Some("%"),
            "amp" => Some("&"),
            "apos" => Some("'"),
            "lpar" => Some("("),
            "rpar" => Some(")"),
            "ast" => Some("*"),
            "plus" => Some("+"),
            "comma" => Some(","),
            "period" => Some("."),
            "sol" => Some("/"),
            "colon" => Some(":"),
            "semi" => Some(";"),
            "lt" => Some("<"),
            "equals" => Some("="),
            "gt" => Some(">"),
            "quest" => Some("?"),
            "commat" => Some("@"),
            "lsqb" => Some("["),
            "bsol" => Some("\\"),
            "rsqb" => Some("]"),
            "hat" => Some("^"),
            "lowbar" => Some("_"),
            "grave" => Some("`"),
            "lcub" => Some("{"),
            "vert" => Some("|"),
            "rcub" => Some("}"),
            "tilde" => Some("~"),
            _ => None,
        },
    }
}

/// Decodes HTML5 character references thoroughly, including `&colon;`, `&tab;`, `&newline;`,
/// all ASCII punctuation named entities, and unlimited leading-zero hex/decimal numeric refs.
fn decode_html5_entities(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let bytes = raw.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        if bytes[i] != b'&' {
            let ch = raw[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
            continue;
        }

        // Numeric character reference: &#... or &#x... / &#X...
        if i + 2 < len && bytes[i + 1] == b'#' {
            let is_hex = bytes[i + 2] == b'x' || bytes[i + 2] == b'X';
            let digits_start = if is_hex { i + 3 } else { i + 2 };
            let mut j = digits_start;
            while j < len
                && if is_hex {
                    bytes[j].is_ascii_hexdigit()
                } else {
                    bytes[j].is_ascii_digit()
                }
            {
                j += 1;
            }
            if j > digits_start {
                let digits = &raw[digits_start..j];
                let trimmed = digits.trim_start_matches('0');
                let code = if trimmed.is_empty() {
                    0u32
                } else if is_hex {
                    if trimmed.len() > 6 {
                        0x11_0000
                    } else {
                        u32::from_str_radix(trimmed, 16).unwrap_or(0x11_0000)
                    }
                } else if trimmed.len() > 7 {
                    0x11_0000
                } else {
                    trimmed.parse::<u32>().unwrap_or(0x11_0000)
                };

                let decoded = if code == 0 || code > 0x10_FFFF {
                    '\u{FFFD}'
                } else {
                    char::from_u32(code).unwrap_or('\u{FFFD}')
                };
                out.push(decoded);
                i = if j < len && bytes[j] == b';' { j + 1 } else { j };
                continue;
            }
        }

        // Named character reference: &name; (plus semicolon-less legacy/security names)
        let name_start = i + 1;
        let mut j = name_start;
        while j < len && bytes[j].is_ascii_alphanumeric() && (j - name_start) < 32 {
            j += 1;
        }
        if j > name_start {
            let name = &raw[name_start..j];
            let has_semi = j < len && bytes[j] == b';';
            if has_semi {
                if let Some(replacement) = lookup_named_html5_entity(name) {
                    out.push_str(replacement);
                    i = j + 1;
                    continue;
                }
            } else {
                let lower = name.to_ascii_lowercase();
                if matches!(
                    lower.as_str(),
                    "amp" | "lt" | "gt" | "quot" | "apos" | "nbsp" | "colon" | "tab" | "newline"
                ) {
                    if let Some(replacement) = lookup_named_html5_entity(name) {
                        out.push_str(replacement);
                        i = j;
                        continue;
                    }
                }
            }
        }

        out.push('&');
        i += 1;
    }

    out
}

fn canonical_allowlisted_raster_data_uri(decoded: &str) -> Option<String> {
    let trimmed = decoded.trim();
    if trimmed.chars().any(|c| c.is_control() || matches!(c, '"' | '\'' | '<' | '>' | ')' | '\\')) {
        return None;
    }
    let lower = trimmed.to_ascii_lowercase();
    let allowed_prefixes = [
        "data:image/png;base64,",
        "data:image/jpeg;base64,",
        "data:image/jpg;base64,",
        "data:image/gif;base64,",
        "data:image/webp;base64,",
        "data:image/avif;base64,",
    ];
    let prefix = allowed_prefixes.iter().find(|p| lower.starts_with(*p))?;
    let payload = &trimmed[prefix.len()..];
    if payload.is_empty()
        || !payload
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/' | b'=' | b' '))
    {
        return None;
    }
    let compact_payload: String = payload.chars().filter(|c| !c.is_whitespace()).collect();
    if compact_payload.is_empty() {
        return None;
    }
    Some(format!("{prefix}{compact_payload}"))
}

fn normalize_uri_for_scheme_check(decoded: &str) -> String {
    decoded
        .chars()
        .filter(|c| !c.is_control() && !c.is_whitespace())
        .collect::<String>()
        .to_ascii_lowercase()
}

/// Strict allowlist for `<a href>`: allows ONLY `#fragment`, relative archive paths (no scheme,
/// not `//...`), `http://`, `https://`, and `mailto:`. Rejects `javascript:`, `vbscript:`,
/// `data:`, `file:`, `blob:`, `ftp:`, protocol-relative `//`, etc.
fn is_allowed_anchor_href(decoded: &str) -> bool {
    let trimmed = decoded.trim();
    if trimmed.is_empty() {
        return false;
    }
    let norm = normalize_uri_for_scheme_check(trimmed);
    if norm.is_empty() {
        return false;
    }
    if norm.starts_with('#') {
        return true;
    }
    if norm.starts_with("//") {
        return false;
    }
    if norm.starts_with("https://") || norm.starts_with("http://") || norm.starts_with("mailto:") {
        return true;
    }
    // Disallow any other scheme (including javascript:, vbscript:, data:, file:, etc.)
    let before_delim = norm
        .split(|c| matches!(c, '/' | '?' | '#'))
        .next()
        .unwrap_or("");
    if before_delim.contains(':') {
        return false;
    }
    !trimmed.contains('\0') && !trimmed.contains('\\')
}

/// Strict allowlist for subresources (`<img src>`, `<image href|xlink:href>`, `<img srcset>`):
/// allows ONLY allowlisted `data:image/(png|jpeg|jpg|gif|webp|avif);base64,` URIs or safe
/// relative archive paths (no scheme, no leading `/` or `//`, no `\` or `\0`).
fn is_allowed_subresource_uri(decoded: &str) -> bool {
    let trimmed = decoded.trim();
    if trimmed.is_empty() || trimmed.contains('\0') || trimmed.contains('\\') {
        return false;
    }
    if canonical_allowlisted_raster_data_uri(trimmed).is_some() {
        return true;
    }
    let norm = normalize_uri_for_scheme_check(trimmed);
    if norm.is_empty() || norm.starts_with('/') || norm.starts_with('#') {
        return false;
    }
    let before_delim = norm
        .split(|c| matches!(c, '/' | '?' | '#'))
        .next()
        .unwrap_or("");
    if before_delim.contains(':') {
        return false;
    }
    true
}

fn is_drop_subtree_tag(lower: &str) -> bool {
    matches!(
        lower,
        "script"
            | "iframe"
            | "frame"
            | "frameset"
            | "noframes"
            | "noscript"
            | "portal"
            | "fencedframe"
            | "object"
            | "applet"
            | "form"
            | "foreignobject"
            | "template"
            | "textarea"
            | "select"
            | "option"
            | "button"
            | "set"
            | "animate"
            | "animatetransform"
            | "animatemotion"
            | "animatecolor"
            | "handler"
            | "discard"
            | "mpath"
            | "feimage"
    )
}

fn canonical_allowed_tag(lower: &str) -> Option<&'static str> {
    match lower {
        // Document / sectioning / semantic HTML
        "html" => Some("html"),
        "head" => Some("head"),
        "body" => Some("body"),
        "div" => Some("div"),
        "span" => Some("span"),
        "section" => Some("section"),
        "article" => Some("article"),
        "aside" => Some("aside"),
        "header" => Some("header"),
        "footer" => Some("footer"),
        "nav" => Some("nav"),
        "main" => Some("main"),
        "figure" => Some("figure"),
        "figcaption" => Some("figcaption"),
        "details" => Some("details"),
        "summary" => Some("summary"),
        "address" => Some("address"),
        // Headings & text formatting
        "h1" => Some("h1"),
        "h2" => Some("h2"),
        "h3" => Some("h3"),
        "h4" => Some("h4"),
        "h5" => Some("h5"),
        "h6" => Some("h6"),
        "p" => Some("p"),
        "br" => Some("br"),
        "hr" => Some("hr"),
        "blockquote" => Some("blockquote"),
        "pre" => Some("pre"),
        "code" => Some("code"),
        "kbd" => Some("kbd"),
        "samp" => Some("samp"),
        "var" => Some("var"),
        "em" => Some("em"),
        "strong" => Some("strong"),
        "b" => Some("b"),
        "i" => Some("i"),
        "u" => Some("u"),
        "s" => Some("s"),
        "del" => Some("del"),
        "ins" => Some("ins"),
        "mark" => Some("mark"),
        "small" => Some("small"),
        "sub" => Some("sub"),
        "sup" => Some("sup"),
        "abbr" => Some("abbr"),
        "cite" => Some("cite"),
        "dfn" => Some("dfn"),
        "q" => Some("q"),
        "time" => Some("time"),
        "wbr" => Some("wbr"),
        "bdi" => Some("bdi"),
        "bdo" => Some("bdo"),
        "ruby" => Some("ruby"),
        "rt" => Some("rt"),
        "rp" => Some("rp"),
        "rb" => Some("rb"),
        "rtc" => Some("rtc"),
        // Lists
        "ul" => Some("ul"),
        "ol" => Some("ol"),
        "li" => Some("li"),
        "dl" => Some("dl"),
        "dt" => Some("dt"),
        "dd" => Some("dd"),
        // Tables
        "table" => Some("table"),
        "thead" => Some("thead"),
        "tbody" => Some("tbody"),
        "tfoot" => Some("tfoot"),
        "tr" => Some("tr"),
        "th" => Some("th"),
        "td" => Some("td"),
        "caption" => Some("caption"),
        "colgroup" => Some("colgroup"),
        "col" => Some("col"),
        // Links & raster images
        "a" => Some("a"),
        "img" => Some("img"),
        "picture" => Some("picture"),
        // Safe static SVG presentation tags only (NO SMIL, NO script, NO foreignObject, NO use)
        "svg" => Some("svg"),
        "g" => Some("g"),
        "path" => Some("path"),
        "rect" => Some("rect"),
        "circle" => Some("circle"),
        "ellipse" => Some("ellipse"),
        "line" => Some("line"),
        "polyline" => Some("polyline"),
        "polygon" => Some("polygon"),
        "text" => Some("text"),
        "tspan" => Some("tspan"),
        "image" => Some("image"),
        "desc" => Some("desc"),
        "defs" => Some("defs"),
        "clippath" => Some("clipPath"),
        "lineargradient" => Some("linearGradient"),
        "radialgradient" => Some("radialGradient"),
        "stop" => Some("stop"),
        _ => None,
    }
}

fn is_svg_tag(lower: &str) -> bool {
    matches!(
        lower,
        "svg"
            | "g"
            | "path"
            | "rect"
            | "circle"
            | "ellipse"
            | "line"
            | "polyline"
            | "polygon"
            | "text"
            | "tspan"
            | "image"
            | "desc"
            | "defs"
            | "clippath"
            | "lineargradient"
            | "radialgradient"
            | "stop"
    )
}

fn canonical_allowed_attr(lower_tag: &str, lower_attr: &str) -> Option<&'static str> {
    // Global safe attributes
    match lower_attr {
        "id" => return Some("id"),
        "class" => return Some("class"),
        "title" => return Some("title"),
        "lang" => return Some("lang"),
        "xml:lang" => return Some("xml:lang"),
        "dir" => return Some("dir"),
        "role" => return Some("role"),
        "aria-label" => return Some("aria-label"),
        "aria-labelledby" => return Some("aria-labelledby"),
        "aria-describedby" => return Some("aria-describedby"),
        "aria-hidden" => return Some("aria-hidden"),
        "epub:type" => return Some("epub:type"),
        "style" => return Some("style"),
        _ => {}
    }

    match lower_tag {
        "a" => match lower_attr {
            "href" => Some("href"),
            _ => None,
        },
        "img" => match lower_attr {
            "src" => Some("src"),
            "srcset" => Some("srcset"),
            "alt" => Some("alt"),
            "width" => Some("width"),
            "height" => Some("height"),
            "loading" => Some("loading"),
            _ => None,
        },
        "ol" => match lower_attr {
            "start" => Some("start"),
            "type" => Some("type"),
            "reversed" => Some("reversed"),
            _ => None,
        },
        "li" => match lower_attr {
            "value" => Some("value"),
            _ => None,
        },
        "td" | "th" => match lower_attr {
            "colspan" => Some("colspan"),
            "rowspan" => Some("rowspan"),
            "headers" => Some("headers"),
            "scope" => Some("scope"),
            "abbr" => Some("abbr"),
            "align" => Some("align"),
            "valign" => Some("valign"),
            _ => None,
        },
        "col" | "colgroup" => match lower_attr {
            "span" => Some("span"),
            _ => None,
        },
        "table" => match lower_attr {
            "summary" => Some("summary"),
            "border" => Some("border"),
            "cellpadding" => Some("cellpadding"),
            "cellspacing" => Some("cellspacing"),
            "align" => Some("align"),
            _ => None,
        },
        "time" => match lower_attr {
            "datetime" => Some("datetime"),
            _ => None,
        },
        _ if is_svg_tag(lower_tag) => match lower_attr {
            "viewbox" => Some("viewBox"),
            "xmlns" => Some("xmlns"),
            "width" => Some("width"),
            "height" => Some("height"),
            "preserveaspectratio" => Some("preserveAspectRatio"),
            "x" => Some("x"),
            "y" => Some("y"),
            "x1" => Some("x1"),
            "y1" => Some("y1"),
            "x2" => Some("x2"),
            "y2" => Some("y2"),
            "cx" => Some("cx"),
            "cy" => Some("cy"),
            "r" => Some("r"),
            "rx" => Some("rx"),
            "ry" => Some("ry"),
            "d" => Some("d"),
            "points" => Some("points"),
            "fill" => Some("fill"),
            "stroke" => Some("stroke"),
            "stroke-width" => Some("stroke-width"),
            "stroke-linecap" => Some("stroke-linecap"),
            "stroke-linejoin" => Some("stroke-linejoin"),
            "stroke-dasharray" => Some("stroke-dasharray"),
            "opacity" => Some("opacity"),
            "fill-opacity" => Some("fill-opacity"),
            "stroke-opacity" => Some("stroke-opacity"),
            "transform" => Some("transform"),
            "text-anchor" => Some("text-anchor"),
            "font-size" => Some("font-size"),
            "font-family" => Some("font-family"),
            "font-weight" => Some("font-weight"),
            "font-style" => Some("font-style"),
            "offset" => Some("offset"),
            "stop-color" => Some("stop-color"),
            "stop-opacity" => Some("stop-opacity"),
            "href" if lower_tag == "image" => Some("href"),
            "xlink:href" if lower_tag == "image" => Some("xlink:href"),
            _ => None,
        },
        _ => None,
    }
}

/// Strict allowlist HTML sanitizer: permits ONLY safe semantic/formatting HTML tags, safe static
/// SVG presentation tags, allowlisted attributes, and allowlisted URI schemes.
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

        // Closing tag: emit ONLY if strictly allowlisted
        if let Some(rest) = inner.strip_prefix('/') {
            let name = rest.split_whitespace().next().unwrap_or("");
            let lower = name.to_ascii_lowercase();
            if is_valid_tag_name(name) {
                if let Some(canonical) = canonical_allowed_tag(&lower) {
                    out.push_str("</");
                    out.push_str(canonical);
                    out.push('>');
                }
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

        // Drop dangerous containers AND their entire inner content
        if is_drop_subtree_tag(&lower_name) {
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

        // Inline <style> blocks: strip attributes, sanitize CSS strictly, escape all '<'
        if lower_name == "style" {
            if self_closing {
                i = gt + 1;
                continue;
            }
            if let Some((body_end, after_close)) = find_closing_tag_bounds(html, gt + 1, "style") {
                let css_body = sanitize_css(&html[gt + 1..body_end]);
                if !css_body.trim().is_empty() {
                    out.push_str("<style>");
                    out.push_str(&css_body);
                    out.push_str("</style>");
                }
                i = after_close;
                continue;
            } else {
                let css_body = sanitize_css(&html[gt + 1..]);
                if !css_body.trim().is_empty() {
                    out.push_str("<style>");
                    out.push_str(&css_body);
                    out.push_str("</style>");
                }
                break;
            }
        }

        // Strict tag allowlist check: drop any non-allowlisted tag (<input>, <embed>, <meta>, <link>, <base>, <use>, etc.)
        let Some(canonical_tag) = canonical_allowed_tag(&lower_name) else {
            i = gt + 1;
            continue;
        };

        // Parse and strictly filter attributes through per-tag allowlist
        let attr_str = inner[name_end..].trim().trim_end_matches('/').trim();
        let attrs = parse_html_attributes(attr_str);

        out.push('<');
        out.push_str(canonical_tag);
        for (attr_name, attr_val) in attrs {
            if !is_valid_attr_name(&attr_name) {
                continue;
            }
            let lower_attr = attr_name.to_ascii_lowercase();
            let Some(canonical_attr) = canonical_allowed_attr(&lower_name, &lower_attr) else {
                continue;
            };

            if lower_name == "a" && lower_attr == "href" {
                if let Some(raw_val) = attr_val {
                    let decoded = decode_html5_entities(&raw_val);
                    if !is_allowed_anchor_href(&decoded) {
                        out.push_str(" href=\"#\"");
                    } else {
                        write_escaped_attr(&mut out, canonical_attr, decoded.trim());
                    }
                }
                continue;
            }

            if (lower_name == "img" && lower_attr == "src")
                || (lower_name == "image" && (lower_attr == "href" || lower_attr == "xlink:href"))
            {
                if let Some(raw_val) = attr_val {
                    let decoded = decode_html5_entities(&raw_val);
                    if is_allowed_subresource_uri(&decoded) {
                        write_escaped_attr(&mut out, canonical_attr, decoded.trim());
                    }
                }
                continue;
            }

            if lower_name == "img" && lower_attr == "srcset" {
                if let Some(raw_val) = attr_val {
                    let decoded = decode_html5_entities(&raw_val);
                    let filtered: Vec<String> = decoded
                        .split(',')
                        .map(|s| s.trim())
                        .filter_map(|entry| {
                            let mut parts = entry.split_whitespace();
                            let url_part = parts.next()?;
                            if !is_allowed_subresource_uri(url_part) {
                                return None;
                            }
                            let rest: Vec<&str> = parts.collect();
                            if rest.is_empty() {
                                Some(url_part.to_string())
                            } else {
                                Some(format!("{url_part} {}", rest.join(" ")))
                            }
                        })
                        .collect();
                    if !filtered.is_empty() {
                        write_escaped_attr(&mut out, canonical_attr, &filtered.join(", "));
                    }
                }
                continue;
            }

            if lower_attr == "style" {
                if let Some(raw_val) = attr_val {
                    let decoded = decode_html5_entities(&raw_val);
                    let cleaned = sanitize_css(&decoded);
                    if !cleaned.trim().is_empty() {
                        write_escaped_attr(&mut out, canonical_attr, &cleaned);
                    }
                }
                continue;
            }

            if let Some(raw_val) = attr_val {
                let decoded = decode_html5_entities(&raw_val);
                write_escaped_attr(&mut out, canonical_attr, &decoded);
            } else {
                out.push(' ');
                out.push_str(canonical_attr);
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
            '&' => out.push_str("&amp;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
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

/// Inlines local raster images as `data:image/...;base64,...` using a per-path deduplicated
/// in-memory cache and enforcing a strict cumulative output byte budget so repeated `<img>`
/// references cannot trigger memory amplification.
fn inline_local_images_bounded(
    sanitized_html: &str,
    chapter_path: &str,
    manifest_by_path: &HashMap<String, ManifestItem>,
    lookup: &ZipLookup,
    archive: &mut ZipArchive<Cursor<&[u8]>>,
    asset_cache: &mut HashMap<String, Option<String>>,
    max_output_bytes: usize,
) -> String {
    let mut projected_total = sanitized_html.len();

    img_src_regex()
        .replace_all(sanitized_html, |caps: &regex::Captures<'_>| {
            let prefix = &caps[1];
            let q1 = &caps[2];
            let raw_src = &caps[3];
            let q2 = &caps[4];

            let src = decode_html5_entities(raw_src);
            if canonical_allowlisted_raster_data_uri(&src).is_some() {
                return caps[0].to_string();
            }

            let Some(resolved) = resolve_relative_archive_path(&src, chapter_path) else {
                return format!("{prefix}{q1}{q2}");
            };

            let cached = asset_cache.entry(resolved.clone()).or_insert_with(|| {
                let mime = manifest_by_path
                    .get(&resolved)
                    .map(|m| m.media_type.as_str())
                    .unwrap_or_else(|| guess_image_mime(&resolved));
                if !matches!(
                    mime,
                    "image/png"
                        | "image/jpeg"
                        | "image/jpg"
                        | "image/gif"
                        | "image/webp"
                        | "image/avif"
                ) {
                    return None;
                }
                let bytes = lookup
                    .read_bytes(archive, &resolved, MAX_RESOURCE_BYTES.min(max_output_bytes))
                    .ok()?;
                let b64 = BASE64_STANDARD.encode(&bytes);
                Some(format!("data:{mime};base64,{b64}"))
            });

            if let Some(data_uri) = cached.as_deref() {
                let growth = data_uri.len().saturating_sub(raw_src.len());
                if projected_total.saturating_add(growth) <= max_output_bytes {
                    projected_total = projected_total.saturating_add(growth);
                    return format!("{prefix}{q1}{data_uri}{q2}");
                }
            }

            // Missing asset or cumulative output budget reached -> emit empty src
            format!("{prefix}{q1}{q2}")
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
    let decoded = decode_html5_entities(&without_tags);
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

    fn build_test_epub_with_extra_files(
        chapter_html: &str,
        extra_files: &[(&str, &[u8])],
    ) -> Vec<u8> {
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
                r#"<?xml version="1.0" encoding="utf-8"?>
                <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
                  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                    <dc:title>Test Sécurité</dc:title>
                  </metadata>
                  <manifest>
                    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
                    <item id="img1" href="cover.png" media-type="image/png"/>
                  </manifest>
                  <spine>
                    <itemref idref="ch1"/>
                  </spine>
                </package>"#
                    .as_bytes(),
            )
            .unwrap();

            zip.start_file("OEBPS/ch1.xhtml", opts).unwrap();
            zip.write_all(chapter_html.as_bytes()).unwrap();

            let png_bytes: &[u8] = &[
                137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0,
                1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 10, 73, 68, 65, 84, 120, 156, 99, 0,
                1, 0, 0, 5, 0, 1, 13, 10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
            ];
            zip.start_file("OEBPS/cover.png", opts).unwrap();
            zip.write_all(png_bytes).unwrap();

            for (path, content) in extra_files {
                zip.start_file(*path, opts).unwrap();
                zip.write_all(content).unwrap();
            }

            zip.finish().unwrap();
        }
        buf.into_inner()
    }

    #[test]
    fn epub_sanitizer_blocks_adversarial_style_breakout_entities_smil_css_and_amplification() {
        let evil_css = br#"
            @import/**/"https://evil.example/a.css";
            @\69mport url("https://evil.example/b.css");
            body {
                background-image: url("ht\74ps://evil.example/px.png");
                list-style-image: url(data:image/svg+xml;base64,PHN2Zy8+);
                color: #222;
            }
            </style><img src="https://evil.example/breakout.png" onerror="alert(99)"/><script>alert(100)</script><style>
        "#;
        let non_stylesheet_file = b"body { color: red; } </style><script>pwn()</script>";

        let chapter = r#"<html><head>
            <link rel="stylesheet" href="evil.css"/>
            <link rel="alternate" href="not_css.txt"/>
        </head><body>
            <a href="javascript&colon;alert(1)">Colon Entity</a>
            <a href="&#x0000006a;avascript&#x0000003a;alert(2)">Padded Hex</a>
            <a href="java&tab;script&newline;&colon;alert(3)">Whitespace Entity</a>
            <img src="https&colon;//evil.example/tracker.png"/>
            <frame src="https://evil.example/f"/><frameset></frameset>
            <portal src="https://evil.example/p"></portal>
            <fencedframe src="https://evil.example/ff"></fencedframe>
            <input type="text" value="nope"/>
            <svg viewBox="0 0 10 10">
                <a href="safe.xhtml">
                    <set attributeName="href" to="javascript:alert(4)"/>
                    <animate attributeName="href" values="https://evil.example/x"/>
                    <animateTransform attributeName="transform" type="rotate"/>
                    <animateMotion path="M0 0"/>
                    <foreignObject><script>alert(5)</script></foreignObject>
                    <rect width="10" height="10"/>
                </a>
                <image href="cover.png" width="10" height="10"/>
                <image xlink:href="https://evil.example/svg-track.png" width="10" height="10"/>
            </svg>
            <a href="https://gallica.bnf.fr/search?a=1&b=2">Safe Link</a>
        </body></html>"#;

        let data = build_test_epub_with_extra_files(
            chapter,
            &[
                ("OEBPS/evil.css", evil_css),
                ("OEBPS/not_css.txt", non_stylesheet_file),
            ],
        );
        let ch = load_sanitized_chapter(&data, 0).unwrap();
        let lower = ch.html.to_ascii_lowercase();

        // No <style> breakout or raw script/img from evil.css; non-stylesheet <link> ignored
        assert!(!lower.contains("</style><img"));
        assert!(!lower.contains("<script"));
        assert!(!lower.contains("pwn()"));
        assert!(!lower.contains("@import"));
        assert!(!lower.contains("data:image/svg+xml"));
        assert!(!lower.contains("a.css"));
        assert!(!lower.contains("b.css"));
        assert!(!lower.contains("px.png"));

        // Every <style> block contains ZERO raw '<' inside its body (making </style> breakout impossible)
        let style_start = lower.find("<style>").expect("expected sanitized <style> block");
        let after_open = &lower[style_start + "<style>".len()..];
        let style_end_rel = after_open.find("</style>").expect("closing style tag");
        let style_body = &after_open[..style_end_rel];
        assert!(!style_body.contains('<'), "raw '<' found inside <style>: {style_body}");
        assert!(style_body.contains("color: #222"));

        // HTML body outside <style> has ZERO evil.example / onerror / javascript: / alert()
        let html_after_style = &after_open[style_end_rel + "</style>".len()..];
        assert!(!html_after_style.contains("onerror"));
        assert!(!html_after_style.contains("evil.example"));
        assert!(!html_after_style.contains("javascript:"));
        assert!(!html_after_style.contains("javascript&colon;"));
        assert!(!html_after_style.contains("alert("));
        assert!(ch.html.contains("href=\"https://gallica.bnf.fr/search?a=1&amp;b=2\""));

        // Disallowed HTML/SVG SMIL/foreignObject tags stripped
        assert!(!lower.contains("<frame"));
        assert!(!lower.contains("<frameset"));
        assert!(!lower.contains("<portal"));
        assert!(!lower.contains("<fencedframe"));
        assert!(!lower.contains("<input"));
        assert!(!lower.contains("<set"));
        assert!(!lower.contains("<animate"));
        assert!(!lower.contains("<foreignobject"));

        // Safe SVG presentation & local image preserved
        assert!(lower.contains("<rect"));
        assert!(ch.html.contains("data:image/png;base64,"));
    }

    #[test]
    fn epub_repeated_asset_deduplication_and_cumulative_budget_cap() {
        let mut big_png = vec![137, 80, 78, 71, 13, 10, 26, 10];
        big_png.resize(3_000, 0xAB); // ~4000 bytes base64 per image

        let repeated_imgs = "<img src=\"repeat.png\"/>".repeat(50);
        let chapter = format!("<html><body><p>Budget test</p>{repeated_imgs}</body></html>");
        let data = build_test_epub_with_extra_files(&chapter, &[("OEBPS/repeat.png", &big_png)]);

        // Enforce a tight 12 KiB cumulative budget -> only first ~2 images can inline; rest capped!
        let capped = load_sanitized_chapter_with_budget(&data, 0, 12 * 1024).unwrap();
        assert!(
            capped.html.len() <= 12 * 1024,
            "chapter output {} exceeded 12 KiB budget",
            capped.html.len()
        );
        let inlined_count = capped.html.matches("data:image/png;base64,").count();
        assert!(inlined_count >= 1 && inlined_count < 50);
        // No un-inlined relative src="repeat.png" left behind
        assert!(!capped.html.contains("repeat.png"));
    }
}
