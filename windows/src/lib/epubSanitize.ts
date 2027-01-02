const FORBIDDEN_TAGS = new Set([
  'script',
  'iframe',
  'object',
  'embed',
  'form',
  'applet',
  'base',
  'meta',
  'link',
  'noscript',
  'template',
  'frame',
  'frameset',
]);

const URL_ATTRS = new Set([
  'href',
  'src',
  'xlink:href',
  'action',
  'formaction',
  'poster',
  'background',
  'data',
  'cite',
]);

const HIGHLIGHT_SKIP_TAGS = new Set(['STYLE', 'SCRIPT', 'SVG', 'NOSCRIPT', 'MARK']);

function isUnsafeUrl(raw: string): boolean {
  const normalized = raw.replace(/[\u0000-\u0020]+/g, '').toLowerCase();
  if (
    normalized.startsWith('javascript:') ||
    normalized.startsWith('vbscript:')
  ) {
    return true;
  }
  if (normalized.startsWith('data:')) {
    // Allow safe raster data URIs used for inlined EPUB illustrations; block HTML/SVG/other
    return !/^data:image\/(png|jpe?g|gif|webp|avif)(;|,)/.test(normalized);
  }
  return false;
}

function sanitizeCssText(css: string): string {
  return css
    .replace(/@import\b[^;]*;?/gi, '')
    .replace(/expression\s*\(/gi, '')
    .replace(/javascript\s*:/gi, '')
    .replace(/vbscript\s*:/gi, '');
}

function sanitizeSubtree(root: Element): void {
  const toRemove: Element[] = [];
  const all = root.querySelectorAll('*');

  for (const el of Array.from(all)) {
    const tag = el.tagName.toLowerCase();
    if (FORBIDDEN_TAGS.has(tag)) {
      toRemove.push(el);
      continue;
    }

    for (const attr of Array.from(el.attributes)) {
      const name = attr.name.toLowerCase();
      if (name.startsWith('on') || name === 'srcdoc' || name === 'formaction') {
        el.removeAttribute(attr.name);
        continue;
      }
      if (URL_ATTRS.has(name) && isUnsafeUrl(attr.value)) {
        el.removeAttribute(attr.name);
        continue;
      }
      if (name === 'style') {
        const cleaned = sanitizeCssText(attr.value);
        if (cleaned !== attr.value) {
          el.setAttribute(attr.name, cleaned);
        }
      }
    }

    if (tag === 'style' && el.textContent) {
      const cleaned = sanitizeCssText(el.textContent);
      if (cleaned !== el.textContent) {
        el.textContent = cleaned;
      }
    }
  }

  for (const el of toRemove) {
    el.remove();
  }
}

/**
 * Defense-in-depth client-side EPUB HTML sanitization using DOMParser
 * combined with safe TreeWalker highlighting strictly over Node.TEXT_NODE
 * outside <style>, <script>, and <svg>.
 */
export function sanitizeAndHighlightEpubHtml(html: string, query?: string): string {
  if (!html) {
    return '';
  }

  const parser = new DOMParser();
  const doc = parser.parseFromString(html, 'text/html');

  if (doc.head) {
    sanitizeSubtree(doc.head);
  }
  if (doc.body) {
    sanitizeSubtree(doc.body);
  }

  const trimmed = (query ?? '').trim();
  if (trimmed.length >= 2 && doc.body) {
    const escaped = trimmed.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const regex = new RegExp(escaped, 'gi');

    const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        let parent = node.parentElement;
        while (parent) {
          if (HIGHLIGHT_SKIP_TAGS.has(parent.tagName.toUpperCase())) {
            return NodeFilter.FILTER_REJECT;
          }
          parent = parent.parentElement;
        }
        return node.nodeValue && node.nodeValue.length > 0
          ? NodeFilter.FILTER_ACCEPT
          : NodeFilter.FILTER_SKIP;
      },
    });

    const textNodes: Text[] = [];
    let current = walker.nextNode();
    while (current) {
      textNodes.push(current as Text);
      current = walker.nextNode();
    }

    for (const textNode of textNodes) {
      const text = textNode.nodeValue ?? '';
      regex.lastIndex = 0;
      if (!regex.test(text)) {
        continue;
      }
      regex.lastIndex = 0;
      const frag = doc.createDocumentFragment();
      let lastIdx = 0;
      let match: RegExpExecArray | null;
      while ((match = regex.exec(text)) !== null) {
        if (match[0].length === 0) {
          break;
        }
        if (match.index > lastIdx) {
          frag.appendChild(doc.createTextNode(text.slice(lastIdx, match.index)));
        }
        const mark = doc.createElement('mark');
        mark.textContent = match[0];
        frag.appendChild(mark);
        lastIdx = match.index + match[0].length;
      }
      if (lastIdx < text.length) {
        frag.appendChild(doc.createTextNode(text.slice(lastIdx)));
      }
      textNode.parentNode?.replaceChild(frag, textNode);
    }
  }

  // Preserve leading sanitized <style> elements hoisted into doc.head by HTML5 parsing
  const headStyles = doc.head
    ? Array.from(doc.head.querySelectorAll('style'))
        .map((styleEl) => styleEl.outerHTML)
        .join('')
    : '';

  return `${headStyles}${doc.body ? doc.body.innerHTML : ''}`;
}
