import * as pdfjsLib from 'pdfjs-dist';
import pdfWorkerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';
import type { PDFDocumentProxy } from 'pdfjs-dist';
import type { ReaderOutlineItem, ReadingThemeId } from '../types/models';
import { computeSha256Hex } from './hash';

export const PDF_INVALID_ERROR = 'Fichier PDF invalide, protégé ou corrompu.';

let workerConfigured = false;

function ensureLocalPdfWorkerConfigured(): void {
  if (workerConfigured) return;
  workerConfigured = true;
  if (typeof Worker === 'undefined') {
    // Node/jsdom test environment: load the local worker package directly via Node ESM (zero CDN).
    pdfjsLib.GlobalWorkerOptions.workerSrc = 'pdfjs-dist/build/pdf.worker.min.mjs';
    return;
  }
  if (typeof pdfWorkerUrl === 'string' && pdfWorkerUrl.length > 0) {
    pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;
  }
}

export interface ParsedPdfResult {
  title: string;
  author: string;
  pageCount: number;
  outline: ReaderOutlineItem[];
  pageTexts: string[];
  coverDataUrl?: string;
  sha256: string;
}

export interface RenderPdfPageOptions {
  scale?: number;
  theme?: ReadingThemeId;
  autoCropMargins?: boolean;
  signal?: AbortSignal;
}

function isRenderingCancelledError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const name = (error as { name?: unknown }).name;
  return name === 'RenderingCancelledException' || name === 'AbortError';
}

function cleanFallbackTitle(fileName: string): string {
  const base = fileName.replace(/^.*[\\/]/, '').replace(/\.pdf$/i, '');
  const cleaned = base.replace(/[_-]+/g, ' ').replace(/\s+/g, ' ').trim();
  return cleaned || 'Document PDF';
}

/**
 * Checks whether the buffer begins with (or contains within the first 1024 bytes,
 * per PDF 1.7 spec) the `%PDF-` magic header.
 */
export function hasValidPdfHeader(bytes: Uint8Array): boolean {
  if (bytes.byteLength < 8) {
    return false;
  }
  const limit = Math.min(bytes.byteLength - 5, 1024);
  for (let i = 0; i <= limit; i += 1) {
    if (
      bytes[i] === 0x25 && // %
      bytes[i + 1] === 0x50 && // P
      bytes[i + 2] === 0x44 && // D
      bytes[i + 3] === 0x46 && // F
      bytes[i + 4] === 0x2d // -
    ) {
      return true;
    }
  }
  return false;
}

function copyBytesForPdfJs(data: ArrayBuffer): Uint8Array {
  const src = new Uint8Array(data);
  const copy = new Uint8Array(src.byteLength);
  copy.set(src);
  return copy;
}

async function openPdfDocument(data: ArrayBuffer): Promise<PDFDocumentProxy> {
  ensureLocalPdfWorkerConfigured();
  const loadingTask = pdfjsLib.getDocument({
    data: copyBytesForPdfJs(data),
    isEvalSupported: false,
    useSystemFonts: true,
    disableFontFace: typeof document === 'undefined',
  });
  return loadingTask.promise;
}

interface RawOutlineNode {
  title: string;
  dest: string | unknown[] | null;
  items?: RawOutlineNode[];
}

async function resolveOutlinePageIndex(
  pdf: PDFDocumentProxy,
  dest: string | unknown[] | null
): Promise<number | undefined> {
  if (!dest) return undefined;
  try {
    const resolvedDest = typeof dest === 'string' ? await pdf.getDestination(dest) : dest;
    if (!Array.isArray(resolvedDest) || resolvedDest.length === 0) {
      return undefined;
    }
    const pageRef = resolvedDest[0];
    if (typeof pageRef === 'number') {
      return pageRef >= 0 && pageRef < pdf.numPages ? pageRef : undefined;
    }
    if (pageRef && typeof pageRef === 'object') {
      const index = await pdf.getPageIndex(pageRef as Parameters<PDFDocumentProxy['getPageIndex']>[0]);
      return index >= 0 && index < pdf.numPages ? index : undefined;
    }
    return undefined;
  } catch {
    return undefined;
  }
}

async function extractPdfOutline(pdf: PDFDocumentProxy): Promise<ReaderOutlineItem[]> {
  let rawOutline: RawOutlineNode[] | null = null;
  try {
    rawOutline = (await pdf.getOutline()) as RawOutlineNode[] | null;
  } catch {
    return [];
  }
  if (!rawOutline || rawOutline.length === 0) {
    return [];
  }

  const results: ReaderOutlineItem[] = [];
  let counter = 0;
  const maxNodes = 1000;

  const visit = async (nodes: RawOutlineNode[], level: number) => {
    for (const node of nodes) {
      if (results.length >= maxNodes) return;
      const title = (node.title ?? '').replace(/\s+/g, ' ').trim();
      if (title) {
        counter += 1;
        const pageIndex = await resolveOutlinePageIndex(pdf, node.dest);
        results.push({
          id: `pdf-outline-${counter}`,
          title,
          level,
          pageIndex,
        });
      }
      if (Array.isArray(node.items) && node.items.length > 0 && level < 10) {
        await visit(node.items, level + 1);
      }
    }
  };

  await visit(rawOutline, 0);
  return results;
}

async function extractPageText(pdf: PDFDocumentProxy, pageNumber1Based: number): Promise<string> {
  try {
    const page = await pdf.getPage(pageNumber1Based);
    const textContent = await page.getTextContent();
    const parts: string[] = [];
    for (const item of textContent.items) {
      if ('str' in item && typeof item.str === 'string' && item.str.trim()) {
        parts.push(item.str);
      }
    }
    return parts.join(' ').replace(/\s+/g, ' ').trim();
  } catch {
    return '';
  }
}

function canUseCanvas2D(): boolean {
  if (typeof document === 'undefined') return false;
  if (typeof navigator !== 'undefined' && /jsdom/i.test(navigator.userAgent)) {
    return false;
  }
  try {
    const canvas = document.createElement('canvas');
    const ctx = canvas.getContext('2d');
    return ctx !== null;
  } catch {
    return false;
  }
}

/**
 * Renders a 0-indexed PDF page onto a provided `<canvas>` element completely locally.
 */
export async function renderPdfPageToCanvas(
  data: ArrayBuffer,
  pageIndex: number,
  canvas: HTMLCanvasElement,
  options: RenderPdfPageOptions = {}
): Promise<{ width: number; height: number }> {
  const { signal } = options;
  if (signal?.aborted) {
    return { width: canvas.width, height: canvas.height };
  }

  const ctx = canvas.getContext('2d');
  if (!ctx) {
    throw new Error('Contexte canvas 2D indisponible.');
  }

  const pdf = await openPdfDocument(data);
  try {
    if (signal?.aborted) {
      return { width: canvas.width, height: canvas.height };
    }

    const clampedIndex = Math.min(Math.max(pageIndex, 0), Math.max(0, pdf.numPages - 1));
    const page = await pdf.getPage(clampedIndex + 1);

    if (signal?.aborted) {
      return { width: canvas.width, height: canvas.height };
    }

    const baseScale = options.scale ?? 1.5;
    const effectiveScale = options.autoCropMargins ? baseScale * 1.12 : baseScale;
    const viewport = page.getViewport({ scale: effectiveScale });

    if (signal?.aborted) {
      return { width: canvas.width, height: canvas.height };
    }

    canvas.width = Math.max(1, Math.floor(viewport.width));
    canvas.height = Math.max(1, Math.floor(viewport.height));

    ctx.clearRect(0, 0, canvas.width, canvas.height);

    const renderTask = page.render({
      canvasContext: ctx,
      viewport,
    });

    const onAbort = () => {
      try {
        renderTask.cancel();
      } catch {
        // Ignore cancel errors if render task already settled
      }
    };

    if (signal) {
      if (signal.aborted) {
        onAbort();
        return { width: canvas.width, height: canvas.height };
      }
      signal.addEventListener('abort', onAbort, { once: true });
    }

    try {
      await renderTask.promise;
    } catch (error) {
      if (isRenderingCancelledError(error) || signal?.aborted) {
        return { width: canvas.width, height: canvas.height };
      }
      throw error;
    } finally {
      signal?.removeEventListener('abort', onAbort);
    }

    if (signal?.aborted) {
      return { width: canvas.width, height: canvas.height };
    }

    if (options.theme === 'sepia') {
      ctx.save();
      ctx.globalCompositeOperation = 'multiply';
      ctx.fillStyle = '#F4ECD8';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.restore();
    } else if (options.theme === 'nuit') {
      ctx.save();
      ctx.globalCompositeOperation = 'difference';
      ctx.fillStyle = '#EDEAE2';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.restore();
    }

    return { width: canvas.width, height: canvas.height };
  } finally {
    try {
      await pdf.destroy();
    } catch {
      // Ignore cleanup errors during cancelled renders
    }
  }
}

/**
 * Generates a first-page thumbnail data URL in browser environments.
 * Gracefully returns `undefined` in headless Node/jsdom environments without a canvas implementation.
 */
export async function renderPdfThumbnailDataUrl(
  data: ArrayBuffer,
  maxWidth = 260
): Promise<string | undefined> {
  if (!canUseCanvas2D()) {
    return undefined;
  }
  const pdf = await openPdfDocument(data);
  try {
    const page = await pdf.getPage(1);
    const unscaled = page.getViewport({ scale: 1 });
    const scale = Math.min(1.5, maxWidth / Math.max(1, unscaled.width));
    const viewport = page.getViewport({ scale });

    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.floor(viewport.width));
    canvas.height = Math.max(1, Math.floor(viewport.height));
    const ctx = canvas.getContext('2d');
    if (!ctx) return undefined;

    await page.render({
      canvasContext: ctx,
      viewport,
    }).promise;

    return canvas.toDataURL('image/png');
  } catch {
    return undefined;
  } finally {
    await pdf.destroy();
  }
}

/**
 * 100% local client-side PDF parser powered by `pdfjs-dist` with locally bundled worker.
 * Validates `%PDF-` header, rejects encrypted or corrupt PDFs with a French error,
 * extracts metadata, outline, per-page text, optional thumbnail, and SHA-256 hash.
 */
export async function parseLocalPdf(
  data: ArrayBuffer,
  fileName: string
): Promise<ParsedPdfResult> {
  const bytes = new Uint8Array(data);
  if (!hasValidPdfHeader(bytes)) {
    throw new Error(PDF_INVALID_ERROR);
  }

  let pdf: PDFDocumentProxy;
  try {
    pdf = await openPdfDocument(data);
  } catch {
    throw new Error(PDF_INVALID_ERROR);
  }

  try {
    const pageCount = pdf.numPages;
    if (!Number.isFinite(pageCount) || pageCount <= 0) {
      throw new Error(PDF_INVALID_ERROR);
    }

    let rawTitle = '';
    let rawAuthor = '';
    try {
      const metadata = await pdf.getMetadata();
      const info = metadata?.info as Record<string, unknown> | undefined;
      if (info && typeof info.Title === 'string') {
        rawTitle = info.Title.replace(/\s+/g, ' ').trim();
      }
      if (info && typeof info.Author === 'string') {
        rawAuthor = info.Author.replace(/\s+/g, ' ').trim();
      }
    } catch {
      // Fall back to filename metadata
    }

    const title = rawTitle || cleanFallbackTitle(fileName);
    const author = rawAuthor || 'Auteur inconnu';

    const outline = await extractPdfOutline(pdf);

    const pageTexts: string[] = [];
    for (let pageNum = 1; pageNum <= pageCount; pageNum += 1) {
      pageTexts.push(await extractPageText(pdf, pageNum));
    }

    let coverDataUrl: string | undefined;
    if (canUseCanvas2D()) {
      try {
        const page = await pdf.getPage(1);
        const unscaled = page.getViewport({ scale: 1 });
        const scale = Math.min(1.5, 260 / Math.max(1, unscaled.width));
        const viewport = page.getViewport({ scale });
        const canvas = document.createElement('canvas');
        canvas.width = Math.max(1, Math.floor(viewport.width));
        canvas.height = Math.max(1, Math.floor(viewport.height));
        const ctx = canvas.getContext('2d');
        if (ctx) {
          await page.render({ canvasContext: ctx, viewport }).promise;
          coverDataUrl = canvas.toDataURL('image/png');
        }
      } catch {
        coverDataUrl = undefined;
      }
    }

    const sha256 = await computeSha256Hex(bytes);

    return {
      title,
      author,
      pageCount,
      outline,
      pageTexts,
      coverDataUrl,
      sha256,
    };
  } catch (error) {
    if (error instanceof Error && error.message === PDF_INVALID_ERROR) {
      throw error;
    }
    throw new Error(PDF_INVALID_ERROR);
  } finally {
    await pdf.destroy();
  }
}
