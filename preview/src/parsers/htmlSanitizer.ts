const HTML_NAMESPACE = 'http://www.w3.org/1999/xhtml';

/**
 * Strict allowlist of safe editorial EPUB HTML tags.
 */
const ALLOWED_TAGS = new Set<string>([
  'p',
  'div',
  'span',
  'br',
  'hr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'em',
  'strong',
  'i',
  'b',
  'u',
  's',
  'sub',
  'sup',
  'small',
  'blockquote',
  'pre',
  'code',
  'ul',
  'ol',
  'li',
  'dl',
  'dt',
  'dd',
  'a',
  'img',
  'figure',
  'figcaption',
  'table',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'th',
  'td',
  'section',
  'article',
  'header',
  'footer',
  'nav',
  'aside',
  'abbr',
  'cite',
  'q',
  'dfn',
  'mark',
  'ruby',
  'rt',
  'rp',
  'bdi',
  'bdo',
  'wbr',
]);

/**
 * Void HTML elements within ALLOWED_TAGS (must never serialize children).
 */
const ALLOWED_VOID_TAGS = new Set<string>(['br', 'hr', 'img', 'wbr']);

/**
 * Dangerous, rawtext, foreign-content, interactive, and document-metadata tags
 * whose ENTIRE subtree must be dropped (never unwrapped).
 */
const DROP_SUBTREE_TAGS = new Set<string>([
  'script',
  'style',
  'template',
  'math',
  'svg',
  'iframe',
  'object',
  'embed',
  'applet',
  'base',
  'noscript',
  'noframes',
  'noembed',
  'foreignobject',
  'animate',
  'set',
  'animatetransform',
  'animatemotion',
  'use',
  'feimage',
  'handler',
  'form',
  'input',
  'textarea',
  'button',
  'select',
  'option',
  'optgroup',
  'meta',
  'link',
  'head',
  'title',
  'canvas',
  'audio',
  'video',
  'source',
  'track',
  'frame',
  'frameset',
  'portal',
  'xmp',
  'plaintext',
  'listing',
]);

const GLOBAL_ALLOWED_ATTRS = new Set<string>(['id', 'class', 'dir', 'lang', 'title', 'style']);

const TAG_ALLOWED_ATTRS: Readonly<Record<string, ReadonlySet<string>>> = {
  a: new Set(['href']),
  img: new Set(['src', 'alt', 'width', 'height']),
  td: new Set(['colspan', 'rowspan', 'scope', 'headers', 'align']),
  th: new Set(['colspan', 'rowspan', 'scope', 'headers', 'align']),
  ol: new Set(['start', 'type', 'reversed']),
  blockquote: new Set(['cite']),
  q: new Set(['cite']),
};

const VALID_DIR_VALUES = new Set(['ltr', 'rtl', 'auto']);
const VALID_ALIGN_VALUES = new Set(['left', 'center', 'right', 'justify']);
const VALID_SCOPE_VALUES = new Set(['row', 'col', 'rowgroup', 'colgroup']);
const VALID_OL_TYPE_VALUES = new Set(['1', 'a', 'A', 'i', 'I']);

const DISALLOWED_SCHEME_RE = /^[a-z][a-z0-9+.-]*:/i;
const SAFE_RASTER_DATA_URI_RE =
  /^data:image\/(?:png|jpeg|jpg|gif|webp);base64,[a-z0-9+/=\s]+$/i;
const SAFE_DIMENSION_RE = /^\d+(?:\.\d+)?(?:%|px)?$/i;
const SAFE_LANG_RE = /^[a-zA-Z0-9-]{1,35}$/;

const UNSAFE_STYLE_VALUE_RE =
  /(?:\\|url\s*\(|image-set\s*\(|expression\s*\(|@import|javascript:|vbscript:|data:|https?:|\/\/|[<>])/i;
const UNSAFE_STYLE_PROP_RE = /^(?:behavior|-moz-binding|-webkit-binding)$/i;
const VALID_STYLE_PROP_RE = /^[a-z-]+$/i;

export interface SanitizeHtmlOptions {
  /**
   * When true, permits safe relative archive paths on `img[src]` (e.g. `../images/fig1.png`)
   * so the EPUB parser can inline them as raster `data:image/...` URIs.
   * Defaults to false so final HTML only permits safe raster `data:image/...` on `img[src]`.
   */
  allowRelativeImgSrc?: boolean;
}

function stripControlAndWhitespace(raw: string): string {
  return raw.replace(/[\u0000-\u0020\u007f-\u009f]+/g, '').trim();
}

/**
 * Allows only relative archive paths or fragment links (e.g. `#sec1`, `ch2.xhtml`, `../text/ch2.xhtml#p1`).
 * Blocks all URI schemes (`javascript:`, `vbscript:`, `data:`, `http:`, `https:`, `file:`, `ftp:`, etc.)
 * and protocol-relative (`//`, `/\`, `\\`) references.
 */
export function isSafeRelativeOrFragmentHref(raw: string): boolean {
  const trimmed = raw.trim();
  if (!trimmed) {
    return false;
  }

  const normalized = stripControlAndWhitespace(trimmed).toLowerCase();
  if (!normalized) {
    return false;
  }

  if (
    normalized.startsWith('//') ||
    normalized.startsWith('\\\\') ||
    normalized.startsWith('/\\') ||
    normalized.startsWith('\\/')
  ) {
    return false;
  }

  const schemePrefix = normalized.split(/[/?#]/, 1)[0];
  if (schemePrefix.includes(':') || DISALLOWED_SCHEME_RE.test(normalized)) {
    return false;
  }

  return true;
}

/**
 * Allows only base64-encoded raster images (`png`, `jpeg`, `jpg`, `gif`, `webp`).
 * Strictly rejects `data:image/svg+xml`, `data:text/html`, `data:text/javascript`,
 * `data:application/xml`, `data:text/xml`, and all non-raster/external URLs.
 */
export function isSafeRasterDataImageUri(raw: string): boolean {
  const trimmed = raw.trim();
  if (!trimmed) {
    return false;
  }
  if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(trimmed)) {
    return false;
  }
  return SAFE_RASTER_DATA_URI_RE.test(trimmed);
}

function isSafeImageSrc(raw: string, allowRelativeImgSrc: boolean): boolean {
  if (isSafeRasterDataImageUri(raw)) {
    return true;
  }
  if (allowRelativeImgSrc) {
    const trimmed = raw.trim();
    if (!trimmed || trimmed.startsWith('#')) {
      return false;
    }
    return isSafeRelativeOrFragmentHref(trimmed);
  }
  return false;
}

function stripCssComments(css: string): string | null {
  let current = css;
  for (let i = 0; i < 8; i += 1) {
    const next = current.replace(/\/\*[\s\S]*?\*\//g, '');
    if (next === current) {
      if (next.includes('/*') || next.includes('*/')) {
        return null;
      }
      return next;
    }
    current = next;
  }
  return null;
}

function sanitizeInlineStyle(rawStyle: string): string {
  const uncommented = stripCssComments(rawStyle);
  if (!uncommented) {
    return '';
  }

  const safeDeclarations: string[] = [];
  for (const part of uncommented.split(';')) {
    const trimmed = part.trim();
    if (!trimmed) continue;

    const colonIndex = trimmed.indexOf(':');
    if (colonIndex <= 0) continue;

    const prop = trimmed.slice(0, colonIndex).trim();
    const value = trimmed.slice(colonIndex + 1).trim();
    if (!prop || !value) continue;

    if (!VALID_STYLE_PROP_RE.test(prop) || UNSAFE_STYLE_PROP_RE.test(prop)) {
      continue;
    }
    if (UNSAFE_STYLE_VALUE_RE.test(value)) {
      continue;
    }

    safeDeclarations.push(`${prop.toLowerCase()}: ${value}`);
  }

  return safeDeclarations.join('; ');
}

function sanitizeAttribute(
  tag: string,
  attrName: string,
  attrValue: string,
  allowRelativeImgSrc: boolean
): string | null {
  const lowerName = attrName.toLowerCase();

  // Never allow event handlers or namespaced/unknown attributes
  if (lowerName.startsWith('on') || lowerName.includes(':')) {
    return null;
  }

  const tagSpecific = TAG_ALLOWED_ATTRS[tag];
  const isAllowed = GLOBAL_ALLOWED_ATTRS.has(lowerName) || Boolean(tagSpecific?.has(lowerName));
  if (!isAllowed) {
    return null;
  }

  switch (lowerName) {
    case 'href':
    case 'cite':
      return isSafeRelativeOrFragmentHref(attrValue) ? attrValue.trim() : null;

    case 'src':
      return tag === 'img' && isSafeImageSrc(attrValue, allowRelativeImgSrc)
        ? attrValue.trim()
        : null;

    case 'style': {
      const cleaned = sanitizeInlineStyle(attrValue);
      return cleaned ? cleaned : null;
    }

    case 'dir': {
      const lower = attrValue.trim().toLowerCase();
      return VALID_DIR_VALUES.has(lower) ? lower : null;
    }

    case 'lang': {
      const trimmed = attrValue.trim();
      return SAFE_LANG_RE.test(trimmed) ? trimmed : null;
    }

    case 'width':
    case 'height': {
      const trimmed = attrValue.trim();
      return SAFE_DIMENSION_RE.test(trimmed) ? trimmed : null;
    }

    case 'colspan':
    case 'rowspan': {
      const trimmed = attrValue.trim();
      return /^\d+$/.test(trimmed) ? trimmed : null;
    }

    case 'start': {
      const trimmed = attrValue.trim();
      return /^-?\d+$/.test(trimmed) ? trimmed : null;
    }

    case 'type': {
      const trimmed = attrValue.trim();
      return VALID_OL_TYPE_VALUES.has(trimmed) ? trimmed : null;
    }

    case 'reversed':
      return '';

    case 'align': {
      const lower = attrValue.trim().toLowerCase();
      return VALID_ALIGN_VALUES.has(lower) ? lower : null;
    }

    case 'scope': {
      const lower = attrValue.trim().toLowerCase();
      return VALID_SCOPE_VALUES.has(lower) ? lower : null;
    }

    default:
      return attrValue;
  }
}

function copySanitizedChildren(
  sourceParent: Node,
  targetParent: Node,
  cleanDoc: Document,
  allowRelativeImgSrc: boolean
): void {
  const children = sourceParent.childNodes;
  for (let i = 0; i < children.length; i += 1) {
    const child = children[i];

    // Text node
    if (child.nodeType === 3) {
      targetParent.appendChild(cleanDoc.createTextNode(child.nodeValue ?? ''));
      continue;
    }

    // Drop comments, processing instructions, CDATA, doctypes, etc.
    if (child.nodeType !== 1) {
      continue;
    }

    const el = child as Element;

    // Drop ALL foreign-namespace elements (SVG, MathML, XML) and their entire subtrees
    if (el.namespaceURI && el.namespaceURI !== HTML_NAMESPACE) {
      continue;
    }

    const tag = (el.localName || el.tagName || '').toLowerCase();
    if (!tag || DROP_SUBTREE_TAGS.has(tag)) {
      continue;
    }

    if (ALLOWED_TAGS.has(tag)) {
      const cleanEl = cleanDoc.createElement(tag);

      for (let a = 0; a < el.attributes.length; a += 1) {
        const attr = el.attributes[a];
        const safeVal = sanitizeAttribute(tag, attr.name, attr.value, allowRelativeImgSrc);
        if (safeVal !== null) {
          cleanEl.setAttribute(attr.name.toLowerCase(), safeVal);
        }
      }

      if (!ALLOWED_VOID_TAGS.has(tag)) {
        copySanitizedChildren(el, cleanEl, cleanDoc, allowRelativeImgSrc);
      }

      targetParent.appendChild(cleanEl);
    } else {
      // Unwrap benign unknown HTML elements (e.g. <center>, <font>, <main>) while dropping the tag itself
      copySanitizedChildren(el, targetParent, cleanDoc, allowRelativeImgSrc);
    }
  }
}

function failClosedFallbackSanitize(rawHtml: string): string {
  let html = rawHtml;
  for (let pass = 0; pass < 6; pass += 1) {
    const prev = html;
    html = html.replace(/<!--[\s\S]*?(?:--!?>|$)/g, '');
    for (const tag of DROP_SUBTREE_TAGS) {
      const containerRe = new RegExp(`<${tag}\\b[^>]*>[\\s\\S]*?(?:<\\/${tag}\\s*>|$)`, 'gi');
      const singleRe = new RegExp(`<\\/?${tag}\\b[^>]*\\/?>`, 'gi');
      html = html.replace(containerRe, '').replace(singleRe, '');
    }
    if (html === prev) break;
  }
  // Strip all remaining tags to plain escaped text in non-DOM fallback
  return html.replace(/<[^>]+>/g, '');
}

/**
 * Strict allowlist HTML sanitizer for EPUB chapter content (matching `EPUBContentSanitizer.swift`
 * principles with browser-safe allowlist DOM reconstruction):
 * - Drops all dangerous/foreign-namespace elements and their subtrees (`<script>`, `<style>`,
 *   `<template>`, `<math>`, `<svg>`, `<iframe>`, `<object>`, `<embed>`, `<form>`, etc.).
 * - Rebuilds a fresh HTML-namespace DOM containing only allowlisted editorial tags and attributes.
 * - Blocks all `on*` handlers, `srcset`, `xlink:href`, `formaction`, unsafe CSS `url(...)`,
 *   `javascript:`, `vbscript:`, `data:image/svg+xml`, `data:text/*`, `data:application/*`,
 *   and all external `http://` / `https://` / `//` loads.
 */
export function sanitizeEpubHtml(rawHtml: string, options: SanitizeHtmlOptions = {}): string {
  if (!rawHtml || !rawHtml.trim()) {
    return '';
  }

  const allowRelativeImgSrc = Boolean(options.allowRelativeImgSrc);

  if (typeof DOMParser !== 'undefined') {
    try {
      const parser = new DOMParser();
      const sourceDoc = parser.parseFromString(rawHtml, 'text/html');
      if (!sourceDoc.body) {
        return '';
      }
      const cleanDoc = sourceDoc.implementation.createHTMLDocument('');
      copySanitizedChildren(sourceDoc.body, cleanDoc.body, cleanDoc, allowRelativeImgSrc);
      return cleanDoc.body.innerHTML.trim();
    } catch {
      // Fall through to fail-closed fallback
    }
  }

  return failClosedFallbackSanitize(rawHtml).trim();
}

export function extractPlainText(html: string): string {
  if (!html) {
    return '';
  }
  if (typeof DOMParser !== 'undefined') {
    try {
      const parser = new DOMParser();
      const doc = parser.parseFromString(html, 'text/html');
      return (doc.body?.textContent ?? '')
        .replace(/\s+/g, ' ')
        .trim();
    } catch {
      // Fall back to regex strip.
    }
  }
  return html
    .replace(/<[^>]+>/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}
