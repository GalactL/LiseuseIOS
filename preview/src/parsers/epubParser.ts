import JSZip from 'jszip';
import type { EPUBChapter, ReaderOutlineItem } from '../types/models';
import { computeSha256Hex } from './hash';
import {
  extractPlainText,
  isSafeRasterDataImageUri,
  isSafeRelativeOrFragmentHref,
  sanitizeEpubHtml,
} from './htmlSanitizer';

export const EPUB_DRM_ERROR =
  'Ce fichier EPUB est protégé par un DRM et ne peut pas être ouvert.';
export const EPUB_INVALID_ERROR = 'Fichier EPUB invalide ou corrompu.';

export interface ParsedEpubResult {
  title: string;
  author: string;
  pageCount: number;
  chapters: EPUBChapter[];
  outline: ReaderOutlineItem[];
  coverDataUrl?: string;
  sha256: string;
}

interface ManifestItem {
  id: string;
  href: string;
  resolvedPath: string;
  mediaType: string;
  properties: string[];
}

function cleanFallbackTitle(fileName: string): string {
  const base = fileName.replace(/^.*[\\/]/, '').replace(/\.epub$/i, '');
  const cleaned = base.replace(/[_-]+/g, ' ').replace(/\s+/g, ' ').trim();
  return cleaned || 'Livre sans titre';
}

function normalizeArchivePath(rawPath: string): string {
  const decoded = (() => {
    try {
      return decodeURIComponent(rawPath);
    } catch {
      return rawPath;
    }
  })();

  const stripped = decoded.split('#')[0].split('?')[0].replace(/\\/g, '/');
  const segments = stripped.split('/');
  const resolved: string[] = [];

  for (const segment of segments) {
    if (!segment || segment === '.') {
      continue;
    }
    if (segment === '..') {
      resolved.pop();
      continue;
    }
    resolved.push(segment);
  }
  return resolved.join('/');
}

function dirnameArchivePath(filePath: string): string {
  const idx = filePath.lastIndexOf('/');
  return idx === -1 ? '' : filePath.slice(0, idx);
}

function resolveRelativeArchivePath(baseDir: string, relativeHref: string): string {
  if (!relativeHref) return '';
  if (relativeHref.startsWith('/')) {
    return normalizeArchivePath(relativeHref.slice(1));
  }
  return normalizeArchivePath(baseDir ? `${baseDir}/${relativeHref}` : relativeHref);
}

function findZipEntry(zip: JSZip, targetPath: string): JSZip.JSZipObject | null {
  const normalized = normalizeArchivePath(targetPath);
  const direct = zip.file(normalized);
  if (direct) return direct;

  const targetLower = normalized.toLowerCase();
  for (const name of Object.keys(zip.files)) {
    const entry = zip.files[name];
    if (!entry.dir && normalizeArchivePath(name).toLowerCase() === targetLower) {
      return entry;
    }
  }
  return null;
}

function hasDrmDescriptor(zip: JSZip): boolean {
  for (const name of Object.keys(zip.files)) {
    const entry = zip.files[name];
    if (entry.dir) continue;
    const lower = normalizeArchivePath(name).toLowerCase();
    if (
      lower === 'meta-inf/encryption.xml' ||
      lower === 'meta-inf/rights.xml' ||
      lower === 'meta-inf/sinf.xml'
    ) {
      return true;
    }
  }
  return false;
}

async function readZipEntryString(entry: JSZip.JSZipObject): Promise<string> {
  try {
    return await entry.async('string');
  } catch {
    throw new Error(EPUB_INVALID_ERROR);
  }
}

async function readZipEntryBytes(entry: JSZip.JSZipObject): Promise<Uint8Array> {
  try {
    return await entry.async('uint8array');
  } catch {
    throw new Error(EPUB_INVALID_ERROR);
  }
}

function parseXmlDocument(xmlText: string): Document | null {
  if (typeof DOMParser === 'undefined') {
    return null;
  }
  try {
    const parser = new DOMParser();
    const doc = parser.parseFromString(xmlText, 'application/xml');
    const parserErrors = doc.getElementsByTagName('parsererror');
    if (parserErrors && parserErrors.length > 0) {
      // Retry as HTML for slightly malformed XHTML nav documents
      const htmlDoc = parser.parseFromString(xmlText, 'text/html');
      return htmlDoc;
    }
    return doc;
  } catch {
    return null;
  }
}

function findElementsByLocalName(root: Document | Element, localName: string): Element[] {
  const target = localName.toLowerCase();
  const all = root.getElementsByTagName('*');
  const results: Element[] = [];
  for (let i = 0; i < all.length; i += 1) {
    const el = all[i];
    const name = (el.localName || el.tagName || '').toLowerCase();
    const unprefixed = name.includes(':') ? name.split(':').pop() : name;
    if (unprefixed === target) {
      results.push(el);
    }
  }
  return results;
}

function directChildrenByLocalName(parent: Element, localName: string): Element[] {
  const target = localName.toLowerCase();
  const results: Element[] = [];
  for (let i = 0; i < parent.children.length; i += 1) {
    const el = parent.children[i];
    const name = (el.localName || el.tagName || '').toLowerCase();
    const unprefixed = name.includes(':') ? name.split(':').pop() : name;
    if (unprefixed === target) {
      results.push(el);
    }
  }
  return results;
}

function bytesToBase64(bytes: Uint8Array): string {
  if (typeof btoa === 'function') {
    let binary = '';
    const chunkSize = 0x8000;
    for (let i = 0; i < bytes.length; i += chunkSize) {
      const slice = bytes.subarray(i, Math.min(i + chunkSize, bytes.length));
      binary += String.fromCharCode(...slice);
    }
    return btoa(binary);
  }
  // Fallback for environments with Buffer
  const bufCtor = (globalThis as { Buffer?: { from: (b: Uint8Array) => { toString: (enc: string) => string } } }).Buffer;
  if (bufCtor) {
    return bufCtor.from(bytes).toString('base64');
  }
  return '';
}

const SAFE_INLINE_RASTER_MIMES = new Set([
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
]);

function inferImageMimeType(path: string, declaredMime?: string): string {
  if (declaredMime && declaredMime.startsWith('image/')) {
    return declaredMime;
  }
  const lower = path.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  if (lower.endsWith('.svg')) return 'image/svg+xml';
  return 'image/jpeg';
}

function inferSafeRasterImageMimeType(path: string, declaredMime?: string): string | null {
  const normalizedDeclared = declaredMime?.split(';')[0].trim().toLowerCase();
  if (normalizedDeclared === 'image/jpg') {
    return 'image/jpeg';
  }
  if (normalizedDeclared && SAFE_INLINE_RASTER_MIMES.has(normalizedDeclared)) {
    return normalizedDeclared;
  }
  const lower = path.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  return null;
}

async function resolveInlineChapterImages(
  html: string,
  chapterPath: string,
  zip: JSZip,
  manifestMimeByPath: ReadonlyMap<string, string>
): Promise<string> {
  if (typeof DOMParser === 'undefined' || !html.includes('<img')) {
    return html;
  }

  let doc: Document;
  try {
    const parser = new DOMParser();
    doc = parser.parseFromString(html, 'text/html');
  } catch {
    return html;
  }

  const imgs = Array.from(doc.querySelectorAll('img[src]'));
  if (imgs.length === 0) return html;

  const chapterDir = dirnameArchivePath(chapterPath);
  for (const img of imgs) {
    const src = img.getAttribute('src')?.trim() ?? '';
    if (!src) {
      img.removeAttribute('src');
      continue;
    }
    if (isSafeRasterDataImageUri(src)) {
      continue;
    }
    if (!isSafeRelativeOrFragmentHref(src) || src.startsWith('#')) {
      img.removeAttribute('src');
      continue;
    }

    const targetPath = resolveRelativeArchivePath(chapterDir, src);
    const entry = findZipEntry(zip, targetPath);
    if (!entry) {
      img.removeAttribute('src');
      continue;
    }

    const declaredMime = manifestMimeByPath.get(targetPath.toLowerCase());
    const mime = inferSafeRasterImageMimeType(targetPath, declaredMime);
    if (!mime) {
      img.removeAttribute('src');
      continue;
    }

    const bytes = await readZipEntryBytes(entry);
    if (bytes.byteLength === 0) {
      img.removeAttribute('src');
      continue;
    }
    img.setAttribute('src', `data:${mime};base64,${bytesToBase64(bytes)}`);
  }

  return doc.body ? doc.body.innerHTML : html;
}

function extractChapterHeading(html: string): string | null {
  if (typeof DOMParser !== 'undefined') {
    try {
      const parser = new DOMParser();
      const doc = parser.parseFromString(html, 'text/html');
      const heading = doc.querySelector('h1, h2, h3, title');
      const text = heading?.textContent?.replace(/\s+/g, ' ').trim();
      if (text && text.length > 0 && text.length <= 160) {
        return text;
      }
    } catch {
      // Ignore and return null
    }
  }
  return null;
}

function parseNavOutline(
  navXml: string,
  navPath: string,
  chapterIndexByPath: Map<string, number>
): ReaderOutlineItem[] {
  const doc = parseXmlDocument(navXml);
  if (!doc) return [];

  const navElements = findElementsByLocalName(doc, 'nav');
  let tocNav: Element | undefined;

  for (const nav of navElements) {
    const epubType =
      nav.getAttribute('epub:type') ??
      nav.getAttribute('type') ??
      nav.getAttribute('role') ??
      '';
    if (epubType.toLowerCase().split(/\s+/).includes('toc')) {
      tocNav = nav;
      break;
    }
  }
  if (!tocNav) {
    tocNav = navElements[0];
  }
  if (!tocNav) return [];

  const rootLists = directChildrenByLocalName(tocNav, 'ol');
  const firstList = rootLists[0] ?? findElementsByLocalName(tocNav, 'ol')[0];
  if (!firstList) return [];

  const navDir = dirnameArchivePath(navPath);
  const items: ReaderOutlineItem[] = [];
  let counter = 0;

  const visitList = (ol: Element, level: number) => {
    const listItems = directChildrenByLocalName(ol, 'li');
    for (const li of listItems) {
      const anchor = directChildrenByLocalName(li, 'a')[0] ?? findElementsByLocalName(li, 'a')[0];
      const span = directChildrenByLocalName(li, 'span')[0];
      const rawTitle = (anchor?.textContent ?? span?.textContent ?? '')
        .replace(/\s+/g, ' ')
        .trim();

      if (rawTitle) {
        const rawHref = anchor?.getAttribute('href') ?? '';
        const resolvedPath = rawHref ? resolveRelativeArchivePath(navDir, rawHref) : '';
        const chapterIndex = resolvedPath
          ? chapterIndexByPath.get(resolvedPath.toLowerCase())
          : undefined;

        counter += 1;
        items.push({
          id: `nav-${counter}`,
          title: rawTitle,
          level,
          chapterIndex,
          href: rawHref || undefined,
        });
      }

      const nestedLists = directChildrenByLocalName(li, 'ol');
      for (const nested of nestedLists) {
        visitList(nested, level + 1);
      }
    }
  };

  visitList(firstList, 0);
  return items;
}

function parseNcxOutline(
  ncxXml: string,
  ncxPath: string,
  chapterIndexByPath: Map<string, number>
): ReaderOutlineItem[] {
  const doc = parseXmlDocument(ncxXml);
  if (!doc) return [];

  const navMap = findElementsByLocalName(doc, 'navMap')[0];
  if (!navMap) return [];

  const ncxDir = dirnameArchivePath(ncxPath);
  const items: ReaderOutlineItem[] = [];
  let counter = 0;

  const visitPoints = (parent: Element, level: number) => {
    const points = directChildrenByLocalName(parent, 'navPoint');
    for (const point of points) {
      const navLabel = directChildrenByLocalName(point, 'navLabel')[0];
      const textEl = navLabel ? directChildrenByLocalName(navLabel, 'text')[0] : undefined;
      const title = (textEl?.textContent ?? '').replace(/\s+/g, ' ').trim();

      const contentEl = directChildrenByLocalName(point, 'content')[0];
      const rawSrc = contentEl?.getAttribute('src') ?? '';
      const resolvedPath = rawSrc ? resolveRelativeArchivePath(ncxDir, rawSrc) : '';
      const chapterIndex = resolvedPath
        ? chapterIndexByPath.get(resolvedPath.toLowerCase())
        : undefined;

      if (title) {
        counter += 1;
        items.push({
          id: `ncx-${counter}`,
          title,
          level,
          chapterIndex,
          href: rawSrc || undefined,
        });
      }

      visitPoints(point, level + 1);
    }
  };

  visitPoints(navMap, 0);
  return items;
}

/**
 * 100% local client-side EPUB parser powered by JSZip.
 * Validates ZIP structure, rejects DRM, parses OPF metadata, extracts & sanitizes
 * spine chapters, builds TOC (EPUB 3 nav -> EPUB 2 ncx -> spine fallback), and hashes SHA-256.
 */
export async function parseLocalEpub(
  data: ArrayBuffer,
  fileName: string
): Promise<ParsedEpubResult> {
  const bytes = new Uint8Array(data);
  if (bytes.byteLength < 4 || bytes[0] !== 0x50 || bytes[1] !== 0x4b) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  let zip: JSZip;
  try {
    zip = await JSZip.loadAsync(bytes);
  } catch {
    throw new Error(EPUB_INVALID_ERROR);
  }

  if (hasDrmDescriptor(zip)) {
    throw new Error(EPUB_DRM_ERROR);
  }

  const containerEntry = findZipEntry(zip, 'META-INF/container.xml');
  if (!containerEntry) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  const containerXml = await readZipEntryString(containerEntry);
  const containerDoc = parseXmlDocument(containerXml);
  if (!containerDoc) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  const rootfileEl = findElementsByLocalName(containerDoc, 'rootfile')[0];
  const opfRawPath = rootfileEl?.getAttribute('full-path')?.trim();
  if (!opfRawPath) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  const opfPath = normalizeArchivePath(opfRawPath);
  const opfEntry = findZipEntry(zip, opfPath);
  if (!opfEntry) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  const opfXml = await readZipEntryString(opfEntry);
  const opfDoc = parseXmlDocument(opfXml);
  if (!opfDoc) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  const opfDir = dirnameArchivePath(opfPath);

  // Metadata
  const metadataEl = findElementsByLocalName(opfDoc, 'metadata')[0];
  const rawTitle = metadataEl
    ? findElementsByLocalName(metadataEl, 'title')[0]?.textContent?.replace(/\s+/g, ' ').trim()
    : undefined;
  const rawAuthor = metadataEl
    ? findElementsByLocalName(metadataEl, 'creator')[0]?.textContent?.replace(/\s+/g, ' ').trim()
    : undefined;

  const title = rawTitle || cleanFallbackTitle(fileName);
  const author = rawAuthor || 'Auteur inconnu';

  // Manifest
  const manifestById = new Map<string, ManifestItem>();
  const manifestMimeByPath = new Map<string, string>();
  const manifestItems = findElementsByLocalName(opfDoc, 'item');
  let coverMetaId: string | null = null;

  if (metadataEl) {
    const metas = findElementsByLocalName(metadataEl, 'meta');
    for (const meta of metas) {
      if (meta.getAttribute('name')?.toLowerCase() === 'cover') {
        const content = meta.getAttribute('content')?.trim();
        if (content) {
          coverMetaId = content;
          break;
        }
      }
    }
  }

  let navItem: ManifestItem | undefined;
  let ncxItem: ManifestItem | undefined;
  let coverItem: ManifestItem | undefined;

  for (const itemEl of manifestItems) {
    const id = itemEl.getAttribute('id')?.trim();
    const href = itemEl.getAttribute('href')?.trim();
    if (!id || !href) continue;

    const mediaType = (itemEl.getAttribute('media-type') ?? '').trim().toLowerCase();
    const properties = (itemEl.getAttribute('properties') ?? '')
      .split(/\s+/)
      .map((p) => p.trim().toLowerCase())
      .filter(Boolean);

    const resolvedPath = resolveRelativeArchivePath(opfDir, href);
    const manifestItem: ManifestItem = {
      id,
      href,
      resolvedPath,
      mediaType,
      properties,
    };

    manifestById.set(id, manifestItem);
    if (mediaType) {
      manifestMimeByPath.set(resolvedPath.toLowerCase(), mediaType);
    }

    if (!navItem && properties.includes('nav')) {
      navItem = manifestItem;
    }
    if (!ncxItem && mediaType === 'application/x-dtbncx+xml') {
      ncxItem = manifestItem;
    }
    if (!coverItem && properties.includes('cover-image')) {
      coverItem = manifestItem;
    }
  }

  if (!coverItem && coverMetaId) {
    const candidate = manifestById.get(coverMetaId);
    if (candidate && candidate.mediaType.startsWith('image/')) {
      coverItem = candidate;
    }
  }
  if (!coverItem) {
    for (const item of manifestById.values()) {
      if (item.mediaType.startsWith('image/') && item.id.toLowerCase().includes('cover')) {
        coverItem = item;
        break;
      }
    }
  }

  // Spine
  const spineEl = findElementsByLocalName(opfDoc, 'spine')[0];
  if (!spineEl) {
    throw new Error(EPUB_INVALID_ERROR);
  }
  if (!ncxItem) {
    const spineTocId = spineEl.getAttribute('toc')?.trim();
    if (spineTocId) {
      ncxItem = manifestById.get(spineTocId);
    }
  }

  const itemrefs = findElementsByLocalName(spineEl, 'itemref');
  const spineItems: ManifestItem[] = [];
  for (const itemref of itemrefs) {
    const idref = itemref.getAttribute('idref')?.trim();
    if (!idref) continue;
    const item = manifestById.get(idref);
    if (item) {
      spineItems.push(item);
    }
  }

  if (spineItems.length === 0) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  // Extract chapters in spine order
  const chapters: EPUBChapter[] = [];
  const chapterIndexByPath = new Map<string, number>();

  for (let idx = 0; idx < spineItems.length; idx += 1) {
    const item = spineItems[idx];
    const entry = findZipEntry(zip, item.resolvedPath);
    if (!entry) continue;

    const rawHtml = await readZipEntryString(entry);
    const preSanitized = sanitizeEpubHtml(rawHtml, { allowRelativeImgSrc: true });
    const withInlineImages = await resolveInlineChapterImages(
      preSanitized,
      item.resolvedPath,
      zip,
      manifestMimeByPath
    );
    const sanitizedFinal = sanitizeEpubHtml(withInlineImages);
    const plainText = extractPlainText(sanitizedFinal);
    const detectedTitle =
      extractChapterHeading(sanitizedFinal) ?? `Chapitre ${chapters.length + 1}`;

    const chapterIndex = chapters.length;
    chapterIndexByPath.set(item.resolvedPath.toLowerCase(), chapterIndex);

    chapters.push({
      id: `chapter-${chapterIndex + 1}`,
      title: detectedTitle,
      href: item.resolvedPath,
      htmlContent: sanitizedFinal,
      plainText,
    });
  }

  if (chapters.length === 0) {
    throw new Error(EPUB_INVALID_ERROR);
  }

  // Cover image
  let coverDataUrl: string | undefined;
  if (coverItem) {
    const coverEntry = findZipEntry(zip, coverItem.resolvedPath);
    if (coverEntry) {
      const coverBytes = await readZipEntryBytes(coverEntry);
      if (coverBytes.byteLength > 0) {
        const mime = inferImageMimeType(coverItem.resolvedPath, coverItem.mediaType);
        coverDataUrl = `data:${mime};base64,${bytesToBase64(coverBytes)}`;
      }
    }
  }

  // TOC: EPUB 3 nav -> EPUB 2 ncx -> automatic spine fallback
  let outline: ReaderOutlineItem[] = [];

  if (navItem) {
    const navEntry = findZipEntry(zip, navItem.resolvedPath);
    if (navEntry) {
      const navXml = await readZipEntryString(navEntry);
      outline = parseNavOutline(navXml, navItem.resolvedPath, chapterIndexByPath);
    }
  }

  if (outline.length === 0 && ncxItem) {
    const ncxEntry = findZipEntry(zip, ncxItem.resolvedPath);
    if (ncxEntry) {
      const ncxXml = await readZipEntryString(ncxEntry);
      outline = parseNcxOutline(ncxXml, ncxItem.resolvedPath, chapterIndexByPath);
    }
  }

  if (outline.length === 0) {
    outline = chapters.map((chapter, index) => ({
      id: `spine-${index + 1}`,
      title: `Chapitre ${index + 1}`,
      level: 0,
      chapterIndex: index,
      href: chapter.href,
    }));
  } else {
    // Enrich chapter titles from TOC if a chapter only got a generic fallback title
    for (const item of outline) {
      if (typeof item.chapterIndex === 'number' && chapters[item.chapterIndex]) {
        const currentTitle = chapters[item.chapterIndex].title;
        if (/^Chapitre \d+$/i.test(currentTitle) && item.title) {
          chapters[item.chapterIndex] = {
            ...chapters[item.chapterIndex],
            title: item.title,
          };
        }
      }
    }
  }

  const sha256 = await computeSha256Hex(bytes);

  return {
    title,
    author,
    pageCount: chapters.length,
    chapters,
    outline,
    coverDataUrl,
    sha256,
  };
}
