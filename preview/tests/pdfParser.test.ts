import { describe, expect, it } from 'vitest';
import {
  hasValidPdfHeader,
  parseLocalPdf,
  PDF_INVALID_ERROR,
} from '../src/parsers/pdfParser';

/**
 * Builds a syntactically valid minimal PDF 1.4 document with proper byte offsets
 * in the xref table, Info dictionary metadata, and one page containing readable text.
 */
function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const out = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(out).set(bytes);
  return out;
}

function buildMinimalValidPdf(options: { title?: string; author?: string; text?: string } = {}): ArrayBuffer {
  const title = options.title ?? 'Cahier de lecture';
  const author = options.author ?? 'Jean de La Fontaine';
  const text = options.text ?? 'Bonjour Liseuse';

  const encoder = new TextEncoder();
  const chunks: string[] = [];
  const offsets: number[] = [0]; // object 0 is free
  let byteLength = 0;

  const pushStr = (s: string) => {
    chunks.push(s);
    byteLength += encoder.encode(s).byteLength;
  };

  const addObject = (num: number, body: string) => {
    offsets[num] = byteLength;
    pushStr(`${num} 0 obj\n${body}\nendobj\n`);
  };

  pushStr('%PDF-1.4\n');

  addObject(1, '<< /Type /Catalog /Pages 2 0 R >>');
  addObject(2, '<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
  addObject(
    3,
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>'
  );
  addObject(4, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');

  const contentStream = `BT /F1 14 Tf 36 340 Td (${text}) Tj ET`;
  addObject(
    5,
    `<< /Length ${encoder.encode(contentStream).byteLength} >>\nstream\n${contentStream}\nendstream`
  );
  addObject(6, `<< /Title (${title}) /Author (${author}) >>`);

  const xrefOffset = byteLength;
  pushStr(`xref\n0 7\n`);
  pushStr('0000000000 65535 f \n');
  for (let i = 1; i <= 6; i += 1) {
    pushStr(`${String(offsets[i]).padStart(10, '0')} 00000 n \n`);
  }
  pushStr(`trailer\n<< /Size 7 /Root 1 0 R /Info 6 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`);

  const bytes = encoder.encode(chunks.join(''));
  return toArrayBuffer(bytes);
}

describe('parseLocalPdf', () => {
  it('validates %PDF- header bytes', () => {
    const valid = new TextEncoder().encode('%PDF-1.7\n...');
    const invalid = new TextEncoder().encode('<html>not a pdf</html>');
    expect(hasValidPdfHeader(valid)).toBe(true);
    expect(hasValidPdfHeader(invalid)).toBe(false);
    expect(hasValidPdfHeader(new Uint8Array([0x25, 0x50]))).toBe(false);
  });

  it('rejects non-PDF or corrupt PDF buffers with French error message', async () => {
    const notPdf = toArrayBuffer(new TextEncoder().encode('plain text file'));
    await expect(parseLocalPdf(notPdf, 'fake.pdf')).rejects.toThrow(PDF_INVALID_ERROR);

    const corruptPdf = toArrayBuffer(new TextEncoder().encode('%PDF-1.7\n%%corrupt truncated data'));
    await expect(parseLocalPdf(corruptPdf, 'corrupt.pdf')).rejects.toThrow(PDF_INVALID_ERROR);
  });

  it('parses a valid minimal local PDF with metadata, text extraction, and SHA-256', async () => {
    const pdfBuffer = buildMinimalValidPdf({
      title: 'Fables de poche',
      author: 'Jean de La Fontaine',
      text: 'Bonjour Liseuse',
    });

    const result = await parseLocalPdf(pdfBuffer, 'fables.pdf');

    expect(result.pageCount).toBe(1);
    expect(result.title).toBe('Fables de poche');
    expect(result.author).toBe('Jean de La Fontaine');
    expect(result.pageTexts).toHaveLength(1);
    expect(result.pageTexts[0]).toContain('Bonjour Liseuse');
    expect(result.sha256).toMatch(/^[a-f0-9]{64}$/);
  });
});
