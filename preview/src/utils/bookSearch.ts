import type { Book } from '../types/models';

export interface BookSearchResult {
  id: string;
  bookFormat: 'epub' | 'pdf';
  chapterIndex?: number;
  pageIndex?: number;
  locationLabel: string;
  excerptBefore: string;
  matchedText: string;
  excerptAfter: string;
  matchIndex: number;
}

export function normalizeSearchQuery(raw: string): string {
  return raw.replace(/\s+/g, ' ').trim();
}

function stripDiacritics(input: string): string {
  return input.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
}

/**
 * Accent- and case-insensitive local full-text search across EPUB chapters or PDF pages.
 */
export function searchInBook(book: Book, rawQuery: string, maxResults = 60): BookSearchResult[] {
  const query = normalizeSearchQuery(rawQuery);
  if (!query) return [];

  const normalizedQuery = stripDiacritics(query);
  if (!normalizedQuery) return [];

  const results: BookSearchResult[] = [];
  let counter = 0;

  const collectMatches = (
    text: string,
    meta: {
      locationLabel: string;
      chapterIndex?: number;
      pageIndex?: number;
    }
  ) => {
    if (!text) return;

    // Build parallel stripped string with index map back to original characters
    const origChars = Array.from(text);
    const normChars: string[] = [];
    const normToOrig: number[] = [];

    let utf16Offset = 0;
    for (let i = 0; i < origChars.length; i += 1) {
      const ch = origChars[i];
      const stripped = stripDiacritics(ch);
      for (const s of stripped) {
        normChars.push(s);
        normToOrig.push(utf16Offset);
      }
      utf16Offset += ch.length;
    }
    const normFull = normChars.join('');

    let startPos = 0;
    while (results.length < maxResults) {
      const found = normFull.indexOf(normalizedQuery, startPos);
      if (found === -1) break;

      const origStart = normToOrig[found] ?? 0;
      const lastNormIdx = Math.min(found + normalizedQuery.length - 1, normToOrig.length - 1);
      const origEndBase = normToOrig[lastNormIdx] ?? origStart;
      const origEnd = Math.min(text.length, origEndBase + 1);

      const snippetStart = Math.max(0, origStart - 44);
      const snippetEnd = Math.min(text.length, origEnd + 58);

      const prefixEllipsis = snippetStart > 0 ? '…' : '';
      const suffixEllipsis = snippetEnd < text.length ? '…' : '';

      counter += 1;
      results.push({
        id: `search-res-${counter}`,
        bookFormat: book.format,
        chapterIndex: meta.chapterIndex,
        pageIndex: meta.pageIndex,
        locationLabel: meta.locationLabel,
        excerptBefore: `${prefixEllipsis}${text.slice(snippetStart, origStart)}`,
        matchedText: text.slice(origStart, origEnd),
        excerptAfter: `${text.slice(origEnd, snippetEnd)}${suffixEllipsis}`,
        matchIndex: origStart,
      });

      startPos = found + Math.max(1, normalizedQuery.length);
    }
  };

  if (book.format === 'epub' && book.epubChapters) {
    for (let idx = 0; idx < book.epubChapters.length; idx += 1) {
      if (results.length >= maxResults) break;
      const ch = book.epubChapters[idx];
      const label = ch.title ? `Chapitre ${idx + 1} · ${ch.title}` : `Chapitre ${idx + 1}`;
      collectMatches(ch.plainText, { locationLabel: label, chapterIndex: idx });
    }
  } else if (book.format === 'pdf') {
    const pages: string[] =
      book.pdfPageTexts && book.pdfPageTexts.length > 0
        ? book.pdfPageTexts
        : (book.pdfDemoPages ?? []).map((p) =>
            `${p.heading ? `${p.heading}. ` : ''}${p.paragraphs.join(' ')}`
          );

    for (let idx = 0; idx < pages.length; idx += 1) {
      if (results.length >= maxResults) break;
      collectMatches(pages[idx], { locationLabel: `Page ${idx + 1}`, pageIndex: idx });
    }
  }

  return results;
}

/**
 * Formats an ISO timestamp in crisp French editorial style for bookmark lists.
 */
export function formatFrenchShortDate(iso: string): string {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return '';
  try {
    return new Intl.DateTimeFormat('fr-FR', {
      day: 'numeric',
      month: 'short',
      hour: '2-digit',
      minute: '2-digit',
    }).format(date);
  } catch {
    return iso.slice(0, 10);
  }
}
