import JSZip from 'jszip';
import { describe, expect, it } from 'vitest';
import {
  EPUB_DRM_ERROR,
  EPUB_INVALID_ERROR,
  parseLocalEpub,
} from '../src/parsers/epubParser';
import { sanitizeEpubHtml } from '../src/parsers/htmlSanitizer';

function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const out = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(out).set(bytes);
  return out;
}

async function buildTestEpub(options: {
  title?: string;
  author?: string;
  includeNav?: boolean;
  includeNcx?: boolean;
  includeCover?: boolean;
  drmFile?: 'META-INF/encryption.xml' | 'META-INF/rights.xml' | 'META-INF/sinf.xml';
  chapter1Html?: string;
  chapter2Html?: string;
  extraFiles?: Record<string, string | Uint8Array>;
  compress?: boolean;
} = {}): Promise<ArrayBuffer> {
  const zip = new JSZip();
  zip.file('mimetype', 'application/epub+zip');
  zip.file(
    'META-INF/container.xml',
    `<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>`
  );

  if (options.drmFile) {
    zip.file(options.drmFile, '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"/>');
  }

  const manifestEntries: string[] = [
    `<item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>`,
    `<item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>`,
  ];

  if (options.includeNav) {
    manifestEntries.push(
      `<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>`
    );
    zip.file(
      'OEBPS/nav.xhtml',
      `<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
  <body>
    <nav epub:type="toc">
      <ol>
        <li><a href="text/ch1.xhtml">Première étape</a>
          <ol>
            <li><a href="text/ch2.xhtml">Seconde étape</a></li>
          </ol>
        </li>
      </ol>
    </nav>
  </body>
</html>`
    );
  }

  if (options.includeNcx) {
    manifestEntries.push(
      `<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>`
    );
    zip.file(
      'OEBPS/toc.ncx',
      `<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="np-1" playOrder="1">
      <navLabel><text>Ouverture NCX</text></navLabel>
      <content src="text/ch1.xhtml"/>
    </navPoint>
    <navPoint id="np-2" playOrder="2">
      <navLabel><text>Suite NCX</text></navLabel>
      <content src="text/ch2.xhtml"/>
    </navPoint>
  </navMap>
</ncx>`
    );
  }

  if (options.includeCover) {
    manifestEntries.push(
      `<item id="cover-img" href="images/cover.svg" media-type="image/svg+xml" properties="cover-image"/>`
    );
    zip.file(
      'OEBPS/images/cover.svg',
      '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10" fill="#FAF8F4"/></svg>'
    );
  }

  const spineTocAttr = options.includeNcx ? ' toc="ncx"' : '';
  zip.file(
    'OEBPS/content.opf',
    `<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>${options.title ?? 'Voyage en Provence'}</dc:title>
    <dc:creator>${options.author ?? 'Alphonse Daudet'}</dc:creator>
  </metadata>
  <manifest>
    ${manifestEntries.join('\n    ')}
  </manifest>
  <spine${spineTocAttr}>
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>`
  );

  zip.file(
    'OEBPS/text/ch1.xhtml',
    options.chapter1Html ??
      `<html><body><h1>Chapitre Un</h1><p onclick="alert(1)">Bonjour le moulin.</p><script>window.pwned = true;</script><iframe src="https://evil.example"></iframe><a href="javascript:alert(2)">Lien</a></body></html>`
  );
  zip.file(
    'OEBPS/text/ch2.xhtml',
    options.chapter2Html ?? `<html><body><p>Deuxième chapitre sans titre H1.</p></body></html>`
  );

  if (options.extraFiles) {
    for (const [path, content] of Object.entries(options.extraFiles)) {
      zip.file(path, content);
    }
  }

  const bytes = await zip.generateAsync({
    type: 'uint8array',
    compression: options.compress ? 'DEFLATE' : 'STORE',
  });
  return toArrayBuffer(bytes);
}

describe('parseLocalEpub', () => {
  it('parses valid EPUB 3 with nav TOC, cover image, metadata, and sanitizes HTML', async () => {
    const buffer = await buildTestEpub({
      title: 'Lettres de mon moulin',
      author: 'Alphonse Daudet',
      includeNav: true,
      includeCover: true,
    });

    const result = await parseLocalEpub(buffer, 'moulin.epub');

    expect(result.title).toBe('Lettres de mon moulin');
    expect(result.author).toBe('Alphonse Daudet');
    expect(result.pageCount).toBe(2);
    expect(result.chapters).toHaveLength(2);
    expect(result.coverDataUrl).toMatch(/^data:image\/svg\+xml;base64,/);
    expect(result.sha256).toMatch(/^[a-f0-9]{64}$/);

    // Hierarchical EPUB 3 nav outline
    expect(result.outline).toEqual([
      {
        id: 'nav-1',
        title: 'Première étape',
        level: 0,
        chapterIndex: 0,
        href: 'text/ch1.xhtml',
      },
      {
        id: 'nav-2',
        title: 'Seconde étape',
        level: 1,
        chapterIndex: 1,
        href: 'text/ch2.xhtml',
      },
    ]);

    // Sanitizer stripped <script>, <iframe>, onclick, and javascript: href
    const ch1Html = result.chapters[0].htmlContent.toLowerCase();
    expect(ch1Html).not.toContain('<script');
    expect(ch1Html).not.toContain('<iframe');
    expect(ch1Html).not.toContain('onclick');
    expect(ch1Html).not.toContain('javascript:');
    expect(result.chapters[0].plainText).toContain('Bonjour le moulin.');
  });

  it('falls back to spine TOC (Chapitre N) when neither nav nor ncx is present', async () => {
    const buffer = await buildTestEpub({ includeNav: false, includeNcx: false });
    const result = await parseLocalEpub(buffer, 'sans-toc.epub');

    expect(result.outline).toHaveLength(2);
    expect(result.outline[0].title).toBe('Chapitre 1');
    expect(result.outline[0].chapterIndex).toBe(0);
    expect(result.outline[1].title).toBe('Chapitre 2');
    expect(result.outline[1].chapterIndex).toBe(1);
  });

  it('parses EPUB 2 toc.ncx when nav.xhtml is absent', async () => {
    const buffer = await buildTestEpub({ includeNav: false, includeNcx: true });
    const result = await parseLocalEpub(buffer, 'epub2.epub');

    expect(result.outline.map((o) => o.title)).toEqual(['Ouverture NCX', 'Suite NCX']);
    expect(result.outline.map((o) => o.chapterIndex)).toEqual([0, 1]);
  });

  it('rejects DRM-protected EPUBs (encryption.xml, rights.xml, and sinf.xml) with French error', async () => {
    const encryptedBuf = await buildTestEpub({ drmFile: 'META-INF/encryption.xml' });
    await expect(parseLocalEpub(encryptedBuf, 'drm.epub')).rejects.toThrow(EPUB_DRM_ERROR);

    const rightsBuf = await buildTestEpub({ drmFile: 'META-INF/rights.xml' });
    await expect(parseLocalEpub(rightsBuf, 'rights.epub')).rejects.toThrow(EPUB_DRM_ERROR);

    const sinfBuf = await buildTestEpub({ drmFile: 'META-INF/sinf.xml' });
    await expect(parseLocalEpub(sinfBuf, 'sinf.epub')).rejects.toThrow(EPUB_DRM_ERROR);
  });

  it('rejects corrupt bytes, ZIP archives without container.xml, and corrupt ZIP member streams', async () => {
    const garbage = toArrayBuffer(new TextEncoder().encode('not-a-zip-archive'));
    await expect(parseLocalEpub(garbage, 'broken.epub')).rejects.toThrow(EPUB_INVALID_ERROR);

    const emptyZip = new JSZip();
    emptyZip.file('hello.txt', 'just text');
    const zipBytes = await emptyZip.generateAsync({ type: 'uint8array' });
    const emptyZipBuffer = toArrayBuffer(zipBytes);
    await expect(parseLocalEpub(emptyZipBuffer, 'missing-container.epub')).rejects.toThrow(
      EPUB_INVALID_ERROR
    );

    // Corrupt a DEFLATE-compressed chapter member payload while keeping ZIP headers parseable
    const compressedBuf = await buildTestEpub({
      compress: true,
      chapter1Html: `<html><body><h1>Chapitre</h1><p>${'Texte long pour compression DEFLATE. '.repeat(30)}</p></body></html>`,
    });
    const corrupted = new Uint8Array(compressedBuf.slice(0));
    const marker = new TextEncoder().encode('OEBPS/text/ch1.xhtml');
    let headerIdx = -1;
    for (let i = 0; i <= corrupted.length - marker.length; i += 1) {
      let match = true;
      for (let j = 0; j < marker.length; j += 1) {
        if (corrupted[i + j] !== marker[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        headerIdx = i;
        break;
      }
    }
    expect(headerIdx).toBeGreaterThan(-1);
    const dataStart = headerIdx + marker.length;
    for (let k = 0; k < 24 && dataStart + k < corrupted.length; k += 1) {
      corrupted[dataStart + k] ^= 0xff;
    }
    await expect(parseLocalEpub(toArrayBuffer(corrupted), 'corrupt-member.epub')).rejects.toThrow(
      EPUB_INVALID_ERROR
    );
  });

  it('neutralizes mXSS math/style, SVG set/javascript:, template/script, and srcset/data:image/svg+xml vectors', async () => {
    const vector1 =
      '<math><mtext><table><mglyph><style><!--</style><img title="--&gt;&lt;img src=1 onerror=alert(1)&gt;">';
    const vector2 =
      '<svg><a href="#"><set attributeName="href" to="javascript:alert(1)"/><text>Click</text></a></svg>';
    const vector3 =
      '<div><template><script>alert(1)</script><img src=x onerror=alert(1)></template></div>';
    const vector4 =
      '<img srcset="https://evil.example/track.png 1x"><a href="data:image/svg+xml;base64,PHN2Zz4=">x</a>';

    // Direct sanitizer assertions
    const out1 = sanitizeEpubHtml(vector1).toLowerCase();
    expect(out1).not.toContain('onerror');
    expect(out1).not.toContain('<math');
    expect(out1).not.toContain('<style');

    const out2 = sanitizeEpubHtml(vector2).toLowerCase();
    expect(out2).not.toContain('javascript:');
    expect(out2).not.toContain('<svg');
    expect(out2).not.toContain('<set');

    const out3 = sanitizeEpubHtml(vector3).toLowerCase();
    expect(out3).not.toContain('<template');
    expect(out3).not.toContain('<script');
    expect(out3).not.toContain('onerror');

    const out4 = sanitizeEpubHtml(vector4).toLowerCase();
    expect(out4).not.toContain('srcset');
    expect(out4).not.toContain('evil.example');
    expect(out4).not.toContain('data:image/svg+xml');
    expect(out4).toContain('>x<');

    // End-to-end through parseLocalEpub (including inline raster image vs inline SVG rejection)
    const onePixelPng = Uint8Array.from([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44,
      0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f,
      0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, 0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00,
      0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
    ]);

    const epubBuffer = await buildTestEpub({
      chapter1Html: `<html><body>
        <h1>Test Sécurité</h1>
        <p style="text-align: center; background: url(https://evil.example/bg.png)">Texte sûr</p>
        ${vector2}
        ${vector3}
        ${vector4}
        <img src="../images/safe.png" alt="ok" />
        <img src="../images/bad.svg" alt="svg" />
        <a href="ch2.xhtml#sec">Interne</a>
        <a href="https://evil.example/phish">Externe</a>
      </body></html>`,
      chapter2Html: `<html><body><h2>Vecteur MathML</h2>${vector1}</body></html>`,
      extraFiles: {
        'OEBPS/images/safe.png': onePixelPng,
        'OEBPS/images/bad.svg': '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>',
      },
    });

    const parsed = await parseLocalEpub(epubBuffer, 'xss-vectors.epub');
    const html1 = parsed.chapters[0].htmlContent.toLowerCase();
    const html2 = parsed.chapters[1].htmlContent.toLowerCase();

    expect(html1).not.toContain('onerror');
    expect(html1).not.toContain('javascript:');
    expect(html1).not.toContain('<svg');
    expect(html1).not.toContain('<set');
    expect(html1).not.toContain('<template');
    expect(html1).not.toContain('<script');
    expect(html1).not.toContain('srcset');
    expect(html1).not.toContain('evil.example');
    expect(html1).not.toContain('data:image/svg+xml');
    expect(html1).toContain('text-align: center');
    expect(html1).toContain('data:image/png;base64,');
    expect(html1).toContain('href="ch2.xhtml#sec"');

    expect(html2).toContain('vecteur mathml');
    expect(html2).not.toContain('onerror');
    expect(html2).not.toContain('<math');
    expect(html2).not.toContain('<style');
  });
});
