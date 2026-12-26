const FORBIDDEN_CONTAINER_TAGS = new Set(['script', 'iframe', 'object', 'applet', 'noscript']);
const FORBIDDEN_VOID_TAGS = new Set(['embed', 'base']);

const EXTERNAL_IMPORT_RE =
  /@import\s+(?:url\(\s*)?["']?\s*(?:https?:|\/\/|javascript:|vbscript:|file:|ftp:)[^;]*;?/gi;
const EXTERNAL_URL_RE =
  /url\(\s*["']?\s*(?:https?:|\/\/|javascript:|vbscript:|file:|ftp:)[^)]*\)/gi;
const CSS_EXPRESSION_RE = /expression\s*\([^)]*\)/gi;

function sanitizeCssText(css: string): string {
  let current = css;
  for (let i = 0; i < 8; i += 1) {
    const next = current
      .replace(EXTERNAL_IMPORT_RE, '')
      .replace(EXTERNAL_URL_RE, 'none')
      .replace(CSS_EXPRESSION_RE, 'none');
    if (next === current) {
      return next;
    }
    current = next;
  }
  return '';
}

function normalizeUriForCheck(raw: string): string {
  return raw
    .replace(/[\u0000-\u0020]+/g, '')
    .trim()
    .toLowerCase();
}

function isScriptUri(raw: string): boolean {
  const normalized = normalizeUriForCheck(raw);
  return (
    normalized.startsWith('javascript:') ||
    normalized.startsWith('vbscript:') ||
    normalized.startsWith('data:text/html') ||
    normalized.startsWith('data:application/xhtml')
  );
}

function isExternalOrDisallowedUri(raw: string): boolean {
  const normalized = normalizeUriForCheck(raw);
  if (isScriptUri(raw)) {
    return true;
  }
  return (
    normalized.startsWith('http:') ||
    normalized.startsWith('https:') ||
    normalized.startsWith('//') ||
    normalized.startsWith('file:') ||
    normalized.startsWith('ftp:')
  );
}

function sanitizeElementTree(root: ParentNode): void {
  const elements = Array.from(root.querySelectorAll('*'));
  for (const el of elements) {
    const tag = el.tagName.toLowerCase();

    if (FORBIDDEN_CONTAINER_TAGS.has(tag) || FORBIDDEN_VOID_TAGS.has(tag)) {
      el.remove();
      continue;
    }

    if (tag === 'meta') {
      const httpEquiv = el.getAttribute('http-equiv');
      if (httpEquiv) {
        const lower = normalizeUriForCheck(httpEquiv);
        if (lower === 'refresh' || lower === 'content-security-policy' || lower === 'set-cookie') {
          el.remove();
          continue;
        }
      }
    }

    if (tag === 'link') {
      const href = el.getAttribute('href');
      if (href && isExternalOrDisallowedUri(href)) {
        el.remove();
        continue;
      }
    }

    if (tag === 'style') {
      el.textContent = sanitizeCssText(el.textContent ?? '');
    }

    for (const attr of Array.from(el.attributes)) {
      const lowerName = attr.name.toLowerCase();

      if (lowerName.startsWith('on') || lowerName === 'srcdoc') {
        el.removeAttribute(attr.name);
        continue;
      }

      if (lowerName === 'href' || lowerName === 'xlink:href') {
        if (isScriptUri(attr.value)) {
          el.setAttribute(attr.name, '#');
        } else if (tag !== 'a' && isExternalOrDisallowedUri(attr.value)) {
          el.removeAttribute(attr.name);
        }
        continue;
      }

      if (
        lowerName === 'src' ||
        lowerName === 'poster' ||
        lowerName === 'data' ||
        lowerName === 'background' ||
        lowerName === 'formaction' ||
        lowerName === 'action' ||
        lowerName === 'ping'
      ) {
        if (isExternalOrDisallowedUri(attr.value)) {
          el.removeAttribute(attr.name);
        }
        continue;
      }

      if (lowerName === 'style') {
        el.setAttribute(attr.name, sanitizeCssText(attr.value));
      }
    }
  }
}

function regexFallbackSanitize(rawHtml: string): string {
  let html = rawHtml;
  for (const tag of [...FORBIDDEN_CONTAINER_TAGS, ...FORBIDDEN_VOID_TAGS]) {
    const containerRe = new RegExp(`<${tag}\\b[^>]*>[\\s\\S]*?<\\/${tag}\\s*>`, 'gi');
    const singleRe = new RegExp(`<${tag}\\b[^>]*\\/?>`, 'gi');
    html = html.replace(containerRe, '').replace(singleRe, '');
  }
  html = html.replace(/\s+on[a-z0-9_-]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)/gi, '');
  html = html.replace(/\b(href|xlink:href)\s*=\s*(["'])\s*javascript:[^"']*\2/gi, '$1="#"');
  html = html.replace(/\bsrc\s*=\s*(["'])\s*(?:https?:|\/\/|javascript:)[^"']*\1/gi, '');
  return html;
}

/**
 * Sanitizes chapter HTML (mirroring `EPUBContentSanitizer.swift`):
 * strips `<script>`, `<iframe>`, `<object>`, `<embed>`, `<applet>`, `<base>`,
 * inline `on*` event handlers, `srcdoc`, `javascript:` URLs, and external network loads.
 */
export function sanitizeEpubHtml(rawHtml: string): string {
  if (!rawHtml || !rawHtml.trim()) {
    return '';
  }

  if (typeof DOMParser !== 'undefined') {
    try {
      const parser = new DOMParser();
      const doc = parser.parseFromString(rawHtml, 'text/html');
      sanitizeElementTree(doc);
      return doc.body ? doc.body.innerHTML.trim() : '';
    } catch {
      // Fall back to regex sanitizer below.
    }
  }

  return regexFallbackSanitize(rawHtml).trim();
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
