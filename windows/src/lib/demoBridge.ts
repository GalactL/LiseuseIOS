import {
  DEFAULT_LOCAL_PREFERENCES,
  type Book,
  type BookView,
  type Bookmark,
  type EpubSearchMatch,
  type ImportBookResult,
  type LibraryStateResponse,
  type LocalPreferences,
  type PairingBundleResponse,
  type ParsedEpubPackage,
  type PendingRevertState,
  type ProgressConflict,
  type ReadingSession,
  type ReadingStatus,
  type ReadingTheme,
  type RecommendedWebSourcePreset,
  type SanitizedEpubChapter,
  type Shelf,
  type SyncStatusSummary,
  type ToggleBookmarkResponse,
  type WebBookDownloadOption,
  type WebBookSearchResult,
  type WebSource,
  type WebSourcesListResponse,
} from './types';
import { computeBookProgressPercent, OFFLINE_EVICTED_MESSAGE } from './libraryHelpers';

export interface LiseuseBridge {
  getLibraryState(): Promise<LibraryStateResponse>;
  importBookFile(args: { path: string; suggestedTitle?: string }): Promise<ImportBookResult>;
  importBookBytes(args: {
    bytes: number[];
    filename?: string;
    suggestedTitle?: string;
  }): Promise<ImportBookResult>;
  confirmDuplicateImport(args: { sha256: string; suggestedTitle?: string }): Promise<Book>;
  getBookBytes(args: { bookId: string }): Promise<number[]>;
  getBookThumbnail(args: { bookId: string }): Promise<string | null>;
  saveBookThumbnail(args: { bookId: string; bytes: number[] }): Promise<void>;

  parseEpubBook(args: { bookId: string }): Promise<ParsedEpubPackage>;
  getEpubChapter(args: { bookId: string; chapterIndex: number }): Promise<SanitizedEpubChapter>;
  searchEpubBook(args: { bookId: string; query: string }): Promise<EpubSearchMatch[]>;

  updateBookMetadata(args: {
    bookId: string;
    title: string;
    author?: string | null;
    pageCount?: number | null;
  }): Promise<Book>;
  updateBookLocalOverrides(args: {
    bookId: string;
    preferredTheme?: ReadingTheme | null;
    autoCropMargins?: boolean | null;
    prefersReflowMode?: boolean | null;
  }): Promise<Book>;
  saveReadingProgress(args: {
    bookId: string;
    currentPageIndex: number;
    currentChapterIndex: number;
    chapterProgressFraction: number;
    status?: ReadingStatus | null;
  }): Promise<Book>;
  setBookStatus(args: { bookId: string; status: ReadingStatus }): Promise<Book>;
  toggleFavorite(args: { bookId: string }): Promise<Book>;
  setBookShelves(args: { bookId: string; shelfIds: string[] }): Promise<Book>;
  createShelf(args: { name: string }): Promise<Shelf>;
  renameShelf(args: { shelfId: string; name: string }): Promise<Shelf>;
  deleteShelf(args: { shelfId: string }): Promise<void>;
  toggleBookmark(args: {
    bookId: string;
    pageIndex: number;
    excerpt?: string | null;
    chapterProgressFraction?: number | null;
    chapterTitle?: string | null;
  }): Promise<ToggleBookmarkResponse>;
  deleteBookmark(args: { bookmarkId: string }): Promise<boolean>;
  recordReadingSession(args: {
    bookId: string;
    startedAt: string;
    endedAt: string;
    activeDurationSeconds: number;
  }): Promise<ReadingSession>;

  evictBookFile(args: { bookId: string }): Promise<void>;
  downloadEvictedBook(args: { bookId: string }): Promise<void>;
  deleteBookEverywhere(args: { bookId: string }): Promise<void>;
  deleteBookLocalOnly(args: { bookId: string }): Promise<void>;

  getLocalPrefs(): Promise<LocalPreferences>;
  saveLocalPrefs(args: { prefs: LocalPreferences }): Promise<LocalPreferences>;

  getWebSources(): Promise<WebSourcesListResponse>;
  addWebSource(args: {
    name: string;
    baseUrlString: string;
    allowedHosts: string[];
  }): Promise<WebSource>;
  deleteWebSource(args: { sourceId: string }): Promise<boolean>;
  searchInternetArchive(args: {
    query: string;
    frenchOnly: boolean;
    rows?: number;
  }): Promise<WebBookSearchResult[]>;
  resolveInternetArchiveOptions(args: { identifier: string }): Promise<WebBookDownloadOption[]>;
  downloadFromHttpsUrl(args: {
    url: string;
    allowedHosts?: string[];
    suggestedTitle?: string;
  }): Promise<ImportBookResult>;
  openSandboxedSourceBrowser(args: { sourceId: string; url?: string }): Promise<void>;

  generateSyncSecretKey(): Promise<string>;
  getSyncStatus(): Promise<SyncStatusSummary>;
  setupSync(args: {
    serverUrl: string;
    accessToken: string;
    syncSecretKey: string;
    deviceName?: string;
  }): Promise<SyncStatusSummary>;
  pairFromUri(args: { uri: string; deviceName?: string }): Promise<SyncStatusSummary>;
  getPairingBundle(): Promise<PairingBundleResponse>;
  syncNow(): Promise<SyncStatusSummary>;
  disconnectSync(): Promise<void>;
  resetRemoteVault(args: { newSyncSecretKey?: string }): Promise<SyncStatusSummary>;
  revertRemoteJump(args: { bookId: string }): Promise<Book>;
  resolveReadingConflict(args: { bookId: string; choice: 'local' | 'remote' }): Promise<Book>;
}

const FRENCH_PRESETS: RecommendedWebSourcePreset[] = [
  {
    id: 'beq',
    name: 'Bibliothèque électronique du Québec (BEQ)',
    shortDescription:
      'Classiques francophones et littérature mondiale du domaine public en EPUB et PDF.',
    baseURLString: 'https://beq.ebooksgratuits.com',
    allowedHosts: ['beq.ebooksgratuits.com', 'ebooksgratuits.com'],
  },
  {
    id: 'elg',
    name: 'Ebooks libres et gratuits (ELG)',
    shortDescription:
      "Catalogue communautaire d'ouvrages francophones libres de droits sans DRM.",
    baseURLString: 'https://www.ebooksgratuits.com',
    allowedHosts: ['ebooksgratuits.com'],
  },
  {
    id: 'gallica',
    name: 'Gallica (BnF)',
    shortDescription:
      'Bibliothèque numérique de la Bibliothèque nationale de France en accès libre.',
    baseURLString: 'https://gallica.bnf.fr',
    allowedHosts: ['gallica.bnf.fr'],
  },
  {
    id: 'wikisource-fr',
    name: 'Wikisource francophone',
    shortDescription:
      'Textes du domaine public vérifiés par la communauté avec export EPUB et PDF.',
    baseURLString: 'https://fr.wikisource.org',
    allowedHosts: ['fr.wikisource.org', 'ws-export.wmcloud.org'],
  },
  {
    id: 'noslivres',
    name: 'Nos Livres',
    shortDescription:
      'Catalogue unifié regroupant les principales bibliothèques francophones libres.',
    baseURLString: 'https://noslivres.net',
    allowedHosts: [
      'noslivres.net',
      'beq.ebooksgratuits.com',
      'ebooksgratuits.com',
      'gallica.bnf.fr',
    ],
  },
];

function escapePdfText(text: string): string {
  return text
    .replace(/[^\x20-\x7E]/g, (ch) => {
      const map: Record<string, string> = {
        é: 'e',
        è: 'e',
        ê: 'e',
        ë: 'e',
        à: 'a',
        â: 'a',
        ù: 'u',
        û: 'u',
        ô: 'o',
        î: 'i',
        ï: 'i',
        ç: 'c',
        É: 'E',
        È: 'E',
        Ê: 'E',
        À: 'A',
        Ç: 'C',
        '«': '"',
        '»': '"',
        '’': "'",
        '—': '-',
      };
      return map[ch] ?? ' ';
    })
    .replace(/\\/g, '\\\\')
    .replace(/\(/g, '\\(')
    .replace(/\)/g, '\\)');
}

/**
 * Generates a valid, standards-compliant multi-page PDF 1.4 binary in pure JS
 * so pdfjs-dist renders real readable pages with text extraction & search in browser/demo mode.
 */
export function buildSamplePdfBytes(title: string, author: string, pages: string[]): number[] {
  const objects: string[] = [];
  const pageCount = Math.max(1, pages.length);

  // 1: Catalog, 2: Pages, 3: Font Helvetica, 4..: alternating Page + Content stream
  const pageIds: number[] = [];
  for (let i = 0; i < pageCount; i += 1) {
    pageIds.push(4 + i * 2);
  }

  objects.push('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
  objects.push(
    `2 0 obj\n<< /Type /Pages /Kids [${pageIds.map((id) => `${id} 0 R`).join(' ')}] /Count ${pageCount} >>\nendobj\n`
  );
  objects.push(
    '3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n'
  );

  for (let i = 0; i < pageCount; i += 1) {
    const pageObjId = 4 + i * 2;
    const contentObjId = pageObjId + 1;
    const lines = pages[i].split('\n');
    const streamLines: string[] = [
      'BT',
      '/F1 18 Tf',
      '72 740 Td',
      `(${escapePdfText(title)}) Tj`,
      '0 -22 Td',
      '/F1 11 Tf',
      `(${escapePdfText(`${author} — Page ${i + 1} / ${pageCount}`)}) Tj`,
      '0 -32 Td',
      '/F1 12 Tf',
    ];
    for (const line of lines) {
      streamLines.push(`(${escapePdfText(line)}) Tj`);
      streamLines.push('0 -18 Td');
    }
    streamLines.push('ET');
    const streamBody = streamLines.join('\n');

    objects.push(
      `${pageObjId} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents ${contentObjId} 0 R >>\nendobj\n`
    );
    objects.push(
      `${contentObjId} 0 obj\n<< /Length ${streamBody.length} >>\nstream\n${streamBody}\nendstream\nendobj\n`
    );
  }

  const encoder = new TextEncoder();
  const chunks: Uint8Array[] = [];
  const offsets: number[] = [0];
  let byteLength = 0;

  const pushStr = (s: string) => {
    const encoded = encoder.encode(s);
    chunks.push(encoded);
    byteLength += encoded.length;
  };

  pushStr('%PDF-1.4\n');
  for (const obj of objects) {
    offsets.push(byteLength);
    pushStr(obj);
  }

  const xrefOffset = byteLength;
  pushStr(`xref\n0 ${objects.length + 1}\n`);
  pushStr('0000000000 65535 f \n');
  for (let i = 1; i <= objects.length; i += 1) {
    pushStr(`${String(offsets[i]).padStart(10, '0')} 00000 n \n`);
  }
  pushStr(
    `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`
  );

  const merged = new Uint8Array(byteLength);
  let cursor = 0;
  for (const c of chunks) {
    merged.set(c, cursor);
    cursor += c.length;
  }
  return Array.from(merged);
}

interface DemoEpubContent {
  pkg: ParsedEpubPackage;
  chapters: SanitizedEpubChapter[];
}

function makeDemoEpubLesMiserables(): DemoEpubContent {
  const chapters: SanitizedEpubChapter[] = [
    {
      index: 0,
      title: 'Chapitre I — Monsieur Myriel',
      plainText:
        "En 1815, M. Charles-François-Bienvenu Myriel était évêque de Digne. C'était un vieillard d'environ soixante-quinze ans ; il occupait le siège de Digne depuis 1806. Quoique ce détail ne touche en aucune manière au fond même de ce que nous avons à raconter, il n'est peut-être pas inutile de noter ici les bruits et les propos qui avaient couru sur son compte.",
      html: `<h1>Chapitre I — Monsieur Myriel</h1>
<p>En 1815, M. Charles-François-Bienvenu Myriel était évêque de Digne. C'était un vieillard d'environ soixante-quinze ans ; il occupait le siège de Digne depuis 1806.</p>
<p>Quoique ce détail ne touche en aucune manière au fond même de ce que nous avons à raconter, il n'est peut-être pas inutile, ne fût-ce que pour être exact en tout, d'indiquer ici les bruits et les propos qui avaient couru sur son compte au moment où il était arrivé dans le diocèse.</p>
<blockquote>« La lumière du matin baignait les pierres pâles de Digne, et le jardin de l'évêché embaumait la lavande. »</blockquote>
<p>Vrai ou faux, ce qu'on dit des hommes tient souvent autant de place dans leur vie et surtout dans leur destinée que ce qu'ils font. M. Myriel était fils d'un conseiller au parlement d'Aix ; noblesse de robe.</p>`,
    },
    {
      index: 1,
      title: 'Chapitre II — Un soir de marche',
      plainText:
        "Dans les premiers jours du mois d'octobre 1815, une heure environ avant le coucher du soleil, un homme qui voyageait à pied entrait dans la petite ville de Digne. Les rares habitants qui se trouvaient en ce moment à leurs fenêtres ou sur le seuil de leurs maisons regardaient ce voyageur avec une sorte d'inquiétude.",
      html: `<h1>Chapitre II — Un soir de marche</h1>
<p>Dans les premiers jours du mois d'octobre 1815, une heure environ avant le coucher du soleil, un homme qui voyageait à pied entrait dans la petite ville de Digne.</p>
<p>Les rares habitants qui se trouvaient en ce moment à leurs fenêtres ou sur le seuil de leurs maisons regardaient ce voyageur avec une sorte d'inquiétude. Il était difficile de rencontrer un passant d'un aspect plus misérable.</p>
<p>C'était un homme de moyenne taille, trapu et robuste, dans la force de l'âge. Il pouvait avoir quarante-six ou quarante-huit ans. Une casquette à visière de cuir rabattue cachait en partie son visage brûlé par le soleil et le hâle.</p>`,
    },
    {
      index: 2,
      title: 'Chapitre III — Les chandeliers d’argent',
      plainText:
        "Le lendemain au lever du soleil, Monseigneur Bienvenu se promenait dans son jardin. Madame Magloire accourut vers lui tout effarée et lui annonça que l'argenterie avait disparu. L'évêque leva les yeux vers le ciel calme et répondit avec douceur que cette argenterie appartenait aux pauvres.",
      html: `<h1>Chapitre III — Les chandeliers d’argent</h1>
<p>Le lendemain au lever du soleil, Monseigneur Bienvenu se promenait dans son jardin. Madame Magloire accourut vers lui tout effarée.</p>
<p>— Monseigneur, Monseigneur ! cria-t-elle, Votre Grandeur sait-elle où est le panier d'argenterie ?</p>
<p>— Oui, répondit l'évêque. Il y a longtemps que je détenais à tort cette argenterie. Elle était aux pauvres. Qui était cet homme ? Un pauvre évidemment.</p>
<p>Quelques instants plus tard, trois gendarmes frappaient à la porte, tenant un homme au collet. L'évêque s'avança vivement : « Ah ! vous voilà ! Je suis aise de vous voir. Eh bien mais ! je vous avais donné les chandeliers aussi, qui sont en argent comme le reste. Pourquoi ne les avez-vous pas emportés ? »</p>`,
    },
    {
      index: 3,
      title: 'Chapitre IV — L’onde et l’ombre',
      plainText:
        "Un homme à la mer ! Qu'importe ! Le navire ne s'arrête pas. Le vent souffle, ce sombre navire-là a une route qu'il est forcé de continuer. Il passe. L'homme disparaît, puis reparaît, il plonge et remonte à la surface, il appelle, il tend les bras, on ne l'entend pas.",
      html: `<h1>Chapitre IV — L’onde et l’ombre</h1>
<p>Un homme à la mer ! Qu'importe ! Le navire ne s'arrête pas. Le vent souffle, ce sombre navire-là a une route qu'il est forcé de continuer. Il passe.</p>
<p>L'homme disparaît, puis reparaît, il plonge et remonte à la surface, il appelle, il tend les bras, on ne l'entend pas ; le navire, frissonnant sous l'ouragan, est tout à sa manœuvre.</p>
<p>Les matelots et les passagers ne voient même plus l'homme submergé ; sa misérable tête n'est qu'un point dans l'énormité des vagues.</p>`,
    },
  ];

  return {
    pkg: {
      title: 'Les Misérables',
      author: 'Victor Hugo',
      chapters: chapters.map((c) => ({
        index: c.index,
        idRef: `ch-${c.index + 1}`,
        archivePath: `OEBPS/ch${c.index + 1}.xhtml`,
        title: c.title,
      })),
      outline: chapters.map((c) => ({
        id: `toc-${c.index}`,
        title: c.title,
        level: 0,
        chapterIndex: c.index,
        fragment: null,
        children: [],
      })),
    },
    chapters,
  };
}

function makeDemoEpubFleursDuMal(): DemoEpubContent {
  const chapters: SanitizedEpubChapter[] = [
    {
      index: 0,
      title: 'I — L’Albatros',
      plainText:
        "Souvent, pour s'amuser, les hommes d'équipage prennent des albatros, vastes oiseaux des mers, qui suivent, indolents compagnons de voyage, le navire glissant sur les gouffres amers.",
      html: `<h1>L’Albatros</h1>
<p>Souvent, pour s'amuser, les hommes d'équipage<br/>Prennent des albatros, vastes oiseaux des mers,<br/>Qui suivent, indolents compagnons de voyage,<br/>Le navire glissant sur les gouffres amers.</p>
<p>Le Poète est semblable au prince des nuées<br/>Qui hante la tempête et se rit de l'archer ;<br/>Exilé sur le sol au milieu des huées,<br/>Ses ailes de géant l'empêchent de marcher.</p>`,
    },
    {
      index: 1,
      title: 'II — L’Invitation au voyage',
      plainText:
        "Mon enfant, ma sœur, songe à la douceur d'aller là-bas vivre ensemble ! Là, tout n'est qu'ordre et beauté, luxe, calme et volupté.",
      html: `<h1>L’Invitation au voyage</h1>
<p>Mon enfant, ma sœur,<br/>Songe à la douceur<br/>D'aller là-bas vivre ensemble !<br/>Aimer à loisir,<br/>Aimer et mourir<br/>Au pays qui te ressemble !</p>
<p>Là, tout n'est qu'ordre et beauté,<br/>Luxe, calme et volupté.</p>`,
    },
  ];
  return {
    pkg: {
      title: 'Les Fleurs du mal',
      author: 'Charles Baudelaire',
      chapters: chapters.map((c) => ({
        index: c.index,
        idRef: `fm-${c.index + 1}`,
        archivePath: `OEBPS/poeme${c.index + 1}.xhtml`,
        title: c.title,
      })),
      outline: chapters.map((c) => ({
        id: `fm-toc-${c.index}`,
        title: c.title,
        level: 0,
        chapterIndex: c.index,
        fragment: null,
        children: [],
      })),
    },
    chapters,
  };
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function makeUuid(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID().toLowerCase();
  }
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = Math.floor(Math.random() * 16);
    const v = c === 'x' ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

function simpleHexHash(bytes: number[]): string {
  let h1 = 0xdeadbeef;
  let h2 = 0x41c6ce57;
  for (let i = 0; i < bytes.length; i += 1) {
    const ch = bytes[i];
    h1 = Math.imul(h1 ^ ch, 2654435761);
    h2 = Math.imul(h2 ^ ch, 1597334677);
  }
  const part = ((h1 >>> 0).toString(16).padStart(8, '0') + (h2 >>> 0).toString(16).padStart(8, '0')).repeat(4);
  return part.slice(0, 64);
}

function clone<T>(v: T): T {
  return JSON.parse(JSON.stringify(v)) as T;
}

export interface DemoBridgeController extends LiseuseBridge {
  setSimulatedOffline(offline: boolean): void;
  reset(): void;
}

export function createDemoBridge(): DemoBridgeController {
  let simulatedOffline = false;

  const bookIds = {
    miserables: '11111111-1111-4111-8111-111111111101',
    vingtMille: '11111111-1111-4111-8111-111111111102',
    fleurs: '11111111-1111-4111-8111-111111111103',
    monteCristo: '11111111-1111-4111-8111-111111111104',
    petitPrince: '11111111-1111-4111-8111-111111111105',
    deletedOldBook: '99999999-9999-4999-8999-999999999999',
  };

  const shelfIds = {
    classiques: '22222222-2222-4222-8222-222222222201',
    voyages: '22222222-2222-4222-8222-222222222202',
  };

  let books: Book[] = [];
  let localFiles = new Set<string>();
  let confirmedRemoteBlobs = new Set<string>();
  let bookBytesMap = new Map<string, number[]>();
  let epubMap = new Map<string, DemoEpubContent>();
  let thumbnails = new Map<string, string>();
  let shelves: Shelf[] = [];
  let bookmarks: Bookmark[] = [];
  let sessions: ReadingSession[] = [];
  let webSources: WebSource[] = [];
  let localPrefs: LocalPreferences = clone(DEFAULT_LOCAL_PREFERENCES);
  let conflicts = new Map<string, ProgressConflict>();
  let pendingReverts = new Map<string, PendingRevertState>();
  let pendingDuplicates = new Map<
    string,
    { bytes: number[]; filename?: string; suggestedTitle?: string }
  >();
  let syncCreds: { serverUrl: string; accessToken: string; syncSecretKey: string } | null = null;
  let syncStatus: SyncStatusSummary = {
    isConfigured: true,
    serverUrl: 'https://sync.liseuse.exemple.fr',
    deviceId: 'aaaa1111-bbbb-4ccc-8ddd-eeeeeeee0001',
    deviceName: 'PC Windows',
    vaultId: 'vvvv1111-2222-4333-8444-555555555555',
    lastSyncedAt: new Date(Date.now() - 12 * 60_000).toISOString(),
    lastSeq: 18,
    pendingChangesCount: 0,
    isSyncing: false,
    lastError: null,
    unresolvedConflictsCount: 1,
  };

  function seed(): void {
    simulatedOffline = false;
    const now = Date.now();
    const isoAgo = (minutesAgo: number) => new Date(now - minutesAgo * 60_000).toISOString();
    const daysAgo = (days: number, hourOffset = 0) =>
      new Date(now - days * 86_400_000 - hourOffset * 3_600_000).toISOString();

    shelves = [
      {
        id: shelfIds.classiques,
        name: 'Classiques',
        createdAt: daysAgo(30),
        sortOrder: 0,
      },
      {
        id: shelfIds.voyages,
        name: 'Voyages & Aventure',
        createdAt: daysAgo(20),
        sortOrder: 1,
      },
    ];

    const pdfVingtMille = buildSamplePdfBytes('Vingt mille lieues sous les mers', 'Jules Verne', [
      "Chapitre 1 : Un ecueil fuyant\nL'annee 1866 fut marquee par un evenement bizarre, un phenomene inexplique\net inexplicable que personne n'a sans doute oublie. Plusieurs navires\navaient rencontre en mer une chose enorme, un objet long, fusiforme,\nparfois phosphorescent, infiniment plus vaste et plus rapide qu'une baleine.",
      "Chapitre 2 : Le pour et le contre\nA l'epoque ou ces evenements se produisirent, je revenais d'une exploration\nscientifique entreprise dans les mauvaises terres du Nebraska, aux Etats-Unis.\nEn ma qualite de professeur suppleant au Museum d'histoire naturelle de Paris,\nle gouvernement francais m'avait adjoint a cette expedition.",
      "Chapitre 3 : Comme il plaira a Monsieur\nConseil etait mon domestique. Un garcon devoue qui m'accompagnait dans tous\nmes voyages ; un brave Flamand que j'aimais et qui me le rendait bien ;\nun flegmatique par nature, regulier par principe, zele par habitude.",
      "Chapitre 4 : Ned Land\nLe commandant Farragut etait un bon marin, digne de la fregate qu'il commandait.\nSon batiment et lui ne faisaient qu'un. Il en etait l'ame. Sur la question du\ncetace, aucun doute ne s'elevait dans son esprit, et il ne permettait pas que\nl'existence de l'animal fut discutee a son bord.",
      "Chapitre 5 : A l'aventure\nL'Abraham-Lincoln fila a toute vapeur vers les eaux profondes du Pacifique.\nNautilus et ses secrets reposaient sous la surface paisible de l'ocean.\nLes nuits etaient claires, la lune dessinait un sillage argente sur la houle.",
      "Chapitre 6 : A toute vapeur\nSoudain, la voix puissante de Ned Land retentit dans la nuit calme :\nOh ! la chose en question ! Sous le vent, par notre travers !\nA cette clameur, tout l'equipage se precipita vers les bastingages.",
    ]);

    const pdfPetitPrince = buildSamplePdfBytes('Le Petit Prince', 'Antoine de Saint-Exupéry', [
      "Chapitre 1\nLorsque j'avais six ans j'ai vu, une fois, une magnifique image, dans un livre\nsur la Foret Vierge qui s'appelait Histoires Vecues. Ca representait un serpent\nboa qui avalait un fauve.",
      "Chapitre 2\nJ'ai ainsi vecu seul, sans personne avec qui parler veritablement, jusqu'a une\npanne dans le desert du Sahara, il y a six ans. Quelque chose s'etait casse\ndans mon moteur.",
      "Chapitre 3\nDessine-moi un mouton ! Quand le mystere est trop impressionnant, on n'ose pas\ndesobeir. Aussi absurde que cela me semblat, je sortis de ma poche une feuille\nde papier et un stylographe.",
    ]);

    books = [
      {
        id: bookIds.miserables,
        title: 'Les Misérables',
        author: 'Victor Hugo',
        sha256: 'a'.repeat(64),
        fileSizeBytes: 1_840_000,
        format: 'epub',
        pageCount: 4,
        currentPageIndex: 1,
        currentChapterIndex: 2,
        chapterProgressFraction: 0.35,
        status: 'reading',
        isFavorite: true,
        shelfIDs: [shelfIds.classiques],
        addedAt: daysAgo(14),
        lastOpenedAt: isoAgo(18),
        hasThumbnail: false,
        preferredTheme: null,
        autoCropMargins: false,
        prefersReflowMode: false,
        isIntentionalDuplicate: false,
      },
      {
        id: bookIds.vingtMille,
        title: 'Vingt mille lieues sous les mers',
        author: 'Jules Verne',
        sha256: 'b'.repeat(64),
        fileSizeBytes: pdfVingtMille.length,
        format: 'pdf',
        pageCount: 6,
        currentPageIndex: 2,
        currentChapterIndex: 0,
        chapterProgressFraction: 0,
        status: 'reading',
        isFavorite: false,
        shelfIDs: [shelfIds.voyages, shelfIds.classiques],
        addedAt: daysAgo(10),
        lastOpenedAt: isoAgo(95),
        hasThumbnail: false,
        preferredTheme: null,
        autoCropMargins: false,
        prefersReflowMode: false,
        isIntentionalDuplicate: false,
      },
      {
        id: bookIds.fleurs,
        title: 'Les Fleurs du mal',
        author: 'Charles Baudelaire',
        sha256: 'c'.repeat(64),
        fileSizeBytes: 620_000,
        format: 'epub',
        pageCount: 2,
        currentPageIndex: 0,
        currentChapterIndex: 0,
        chapterProgressFraction: 0.5,
        status: 'paused',
        isFavorite: true,
        shelfIDs: [shelfIds.classiques],
        addedAt: daysAgo(12),
        lastOpenedAt: isoAgo(5),
        hasThumbnail: false,
        preferredTheme: null,
        autoCropMargins: false,
        prefersReflowMode: false,
        isIntentionalDuplicate: false,
      },
      {
        id: bookIds.monteCristo,
        title: 'Le Comte de Monte-Cristo',
        author: 'Alexandre Dumas',
        sha256: 'd'.repeat(64),
        fileSizeBytes: 4_250_000,
        format: 'pdf',
        pageCount: 3,
        currentPageIndex: 0,
        currentChapterIndex: 0,
        chapterProgressFraction: 0,
        status: 'toRead',
        isFavorite: false,
        shelfIDs: [shelfIds.classiques, shelfIds.voyages],
        addedAt: daysAgo(7),
        lastOpenedAt: null,
        hasThumbnail: false,
        preferredTheme: null,
        autoCropMargins: false,
        prefersReflowMode: false,
        isIntentionalDuplicate: false,
      },
      {
        id: bookIds.petitPrince,
        title: 'Le Petit Prince',
        author: 'Antoine de Saint-Exupéry',
        sha256: 'e'.repeat(64),
        fileSizeBytes: pdfPetitPrince.length,
        format: 'pdf',
        pageCount: 3,
        currentPageIndex: 2,
        currentChapterIndex: 0,
        chapterProgressFraction: 0,
        status: 'finished',
        isFavorite: true,
        shelfIDs: [shelfIds.classiques],
        addedAt: daysAgo(25),
        lastOpenedAt: daysAgo(3),
        hasThumbnail: false,
        preferredTheme: null,
        autoCropMargins: false,
        prefersReflowMode: false,
        isIntentionalDuplicate: false,
      },
    ];

    localFiles = new Set([
      bookIds.miserables,
      bookIds.vingtMille,
      bookIds.fleurs,
      bookIds.petitPrince,
    ]);
    confirmedRemoteBlobs = new Set([
      bookIds.miserables,
      bookIds.vingtMille,
      bookIds.fleurs,
      bookIds.monteCristo,
      bookIds.petitPrince,
    ]);

    bookBytesMap = new Map([
      [bookIds.vingtMille, pdfVingtMille],
      [bookIds.petitPrince, pdfPetitPrince],
      [
        bookIds.monteCristo,
        buildSamplePdfBytes('Le Comte de Monte-Cristo', 'Alexandre Dumas', [
          "Chapitre 1 : Marseille — L'arrivee\nLe 24 fevrier 1815, la vigie de Notre-Dame de la Garde signala le trois-mats le Pharaon.",
          'Chapitre 2 : Le pere et le fils\nEdmond Dantes retrouva son vieux pere dans la petite rue des Meilhan.',
          "Chapitre 3 : Les Catalans\nA cent pas de l'endroit ou les deux amis venaient de s'arreter s'elevait le village des Catalans.",
        ]),
      ],
    ]);

    epubMap = new Map([
      [bookIds.miserables, makeDemoEpubLesMiserables()],
      [bookIds.fleurs, makeDemoEpubFleursDuMal()],
    ]);

    thumbnails = new Map();

    bookmarks = [
      {
        id: '33333333-3333-4333-8333-333333333301',
        bookID: bookIds.miserables,
        pageIndex: 2,
        excerpt: 'Les chandeliers d’argent offerts par Monseigneur Bienvenu',
        createdAt: isoAgo(40),
        chapterProgressFraction: 0.35,
        chapterTitle: 'Chapitre III — Les chandeliers d’argent',
      },
      {
        id: '33333333-3333-4333-8333-333333333302',
        bookID: bookIds.vingtMille,
        pageIndex: 2,
        excerpt: 'Présentation de Conseil, fidèle domestique',
        createdAt: daysAgo(1),
        chapterProgressFraction: null,
        chapterTitle: null,
      },
    ];

    sessions = [
      {
        id: '44444444-4444-4444-8444-444444444401',
        bookID: bookIds.miserables,
        startedAt: isoAgo(45),
        endedAt: isoAgo(18),
        activeDurationSeconds: 1620,
      },
      {
        id: '44444444-4444-4444-8444-444444444402',
        bookID: bookIds.vingtMille,
        startedAt: daysAgo(1, 2),
        endedAt: daysAgo(1, 1),
        activeDurationSeconds: 2100,
      },
      {
        id: '44444444-4444-4444-8444-444444444403',
        bookID: bookIds.petitPrince,
        startedAt: daysAgo(2, 1),
        endedAt: daysAgo(2, 0),
        activeDurationSeconds: 1800,
      },
      // Orphaned session from a book previously deleted everywhere — MUST count in totals & streaks!
      {
        id: '44444444-4444-4444-8444-444444444404',
        bookID: bookIds.deletedOldBook,
        startedAt: daysAgo(3, 1),
        endedAt: daysAgo(3, 0),
        activeDurationSeconds: 1500,
      },
    ];

    webSources = [
      {
        id: '55555555-5555-4555-8555-555555555501',
        name: 'Projet Gutenberg',
        baseURLString: 'https://www.gutenberg.org',
        allowedHosts: ['www.gutenberg.org', 'gutenberg.org'],
        isEnabled: true,
        isBuiltIn: false,
        createdAt: daysAgo(15),
      },
    ];

    localPrefs = clone({
      ...DEFAULT_LOCAL_PREFERENCES,
      evictedBookIDs: [bookIds.monteCristo],
    });

    pendingReverts = new Map([
      [
        bookIds.miserables,
        {
          bookId: bookIds.miserables,
          previousPageIndex: 0,
          previousChapterIndex: 0,
          previousChapterProgressFraction: 0.15,
          previousStatus: 'reading',
          remoteDeviceName: 'iPhone de Robin',
          appliedRemoteRevision: 5,
        },
      ],
    ]);

    conflicts = new Map([
      [
        bookIds.vingtMille,
        {
          bookId: bookIds.vingtMille,
          local: {
            currentPageIndex: 2,
            currentChapterIndex: 0,
            chapterProgressFraction: 0,
            progressPercent: 40,
            status: 'reading',
            deviceId: 'aaaa1111-bbbb-4ccc-8ddd-eeeeeeee0001',
            deviceName: 'PC Windows',
            updatedAt: isoAgo(30),
            revision: 4,
          },
          remote: {
            currentPageIndex: 4,
            currentChapterIndex: 0,
            chapterProgressFraction: 0,
            progressPercent: 80,
            status: 'reading',
            deviceId: 'ffff1111-bbbb-4ccc-8ddd-eeeeeeee0002',
            deviceName: 'iPad Pro',
            updatedAt: isoAgo(15),
            revision: 4,
          },
        },
      ],
    ]);

    syncCreds = {
      serverUrl: 'https://sync.liseuse.exemple.fr',
      accessToken: 'demo-access-token-123456',
      syncSecretKey: 'ZGVtb19zeW5jX3NlY3JldF9rZXlfMzJfYnl0ZXNfMDAwMQ',
    };

    syncStatus = {
      isConfigured: true,
      serverUrl: syncCreds.serverUrl,
      deviceId: 'aaaa1111-bbbb-4ccc-8ddd-eeeeeeee0001',
      deviceName: 'PC Windows',
      vaultId: 'vvvv1111-2222-4333-8444-555555555555',
      lastSyncedAt: isoAgo(12),
      lastSeq: 18,
      pendingChangesCount: 0,
      isSyncing: false,
      lastError: null,
      unresolvedConflictsCount: conflicts.size,
    };
  }

  seed();

  function toBookView(b: Book): BookView {
    const hasLocalFile = localFiles.has(b.id);
    const isEvicted = localPrefs.evictedBookIDs.includes(b.id);
    const canEvict =
      hasLocalFile &&
      !isEvicted &&
      syncStatus.isConfigured &&
      confirmedRemoteBlobs.has(b.id);
    return {
      ...clone(b),
      hasLocalFile,
      isEvicted,
      canEvict,
      conflict: clone(conflicts.get(b.id) ?? null),
      pendingRevert: clone(pendingReverts.get(b.id) ?? null),
    };
  }

  function findBook(bookId: string): Book {
    const found = books.find((b) => b.id.toLowerCase() === bookId.toLowerCase());
    if (!found) {
      throw new Error(`Livre introuvable : ${bookId}`);
    }
    return found;
  }

  function isPdfBytes(bytes: number[]): boolean {
    return bytes.length >= 4 && bytes[0] === 0x25 && bytes[1] === 0x50 && bytes[2] === 0x44 && bytes[3] === 0x46;
  }

  function isZipBytes(bytes: number[]): boolean {
    return bytes.length >= 4 && bytes[0] === 0x50 && bytes[1] === 0x4b;
  }

  function importBytesInternal(
    bytes: number[],
    filename?: string,
    suggestedTitle?: string,
    allowDuplicate = false
  ): ImportBookResult {
    const format: 'pdf' | 'epub' = isPdfBytes(bytes)
      ? 'pdf'
      : isZipBytes(bytes) || filename?.toLowerCase().endsWith('.epub')
        ? 'epub'
        : filename?.toLowerCase().endsWith('.pdf')
          ? 'pdf'
          : (() => {
              throw new Error('Format de fichier non pris en charge (PDF ou EPUB requis)');
            })();

    const sha256 = simpleHexHash(bytes);
    if (!allowDuplicate) {
      const existing = books.find((b) => b.sha256 === sha256);
      if (existing) {
        pendingDuplicates.set(sha256, { bytes, filename, suggestedTitle });
        return {
          outcome: 'duplicateDetected',
          existingBook: clone(existing),
          sha256,
        };
      }
    }

    const baseName =
      suggestedTitle?.trim() ||
      filename?.replace(/\.(pdf|epub)$/i, '').trim() ||
      'Livre importé';
    const newBook: Book = {
      id: makeUuid(),
      title: baseName,
      author: null,
      sha256,
      fileSizeBytes: bytes.length,
      format,
      pageCount: format === 'epub' ? 2 : 1,
      currentPageIndex: 0,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      status: 'toRead',
      isFavorite: false,
      shelfIDs: [],
      addedAt: new Date().toISOString(),
      lastOpenedAt: null,
      hasThumbnail: false,
      preferredTheme: null,
      autoCropMargins: false,
      prefersReflowMode: false,
      isIntentionalDuplicate: allowDuplicate,
    };

    books.unshift(newBook);
    localFiles.add(newBook.id);
    bookBytesMap.set(newBook.id, bytes);
    if (format === 'epub') {
      epubMap.set(newBook.id, {
        pkg: {
          title: baseName,
          author: null,
          chapters: [
            {
              index: 0,
              idRef: 'ch-1',
              archivePath: 'OEBPS/ch1.xhtml',
              title: 'Chapitre 1',
            },
          ],
          outline: [
            {
              id: 'toc-0',
              title: 'Chapitre 1',
              level: 0,
              chapterIndex: 0,
              fragment: null,
              children: [],
            },
          ],
        },
        chapters: [
          {
            index: 0,
            title: 'Chapitre 1',
            plainText: `Texte importé pour ${baseName}.`,
            html: `<h1>${escapeHtml(baseName)}</h1><p>Contenu importé localement dans votre bibliothèque chiffrée Liseuse.</p>`,
          },
        ],
      });
    }
    if (syncStatus.isConfigured) {
      syncStatus.pendingChangesCount += 1;
    }

    return { outcome: 'imported', book: clone(newBook) };
  }

  return {
    setSimulatedOffline(offline: boolean) {
      simulatedOffline = offline;
    },
    reset() {
      seed();
    },

    async getLibraryState(): Promise<LibraryStateResponse> {
      syncStatus.unresolvedConflictsCount = conflicts.size;
      return {
        books: books.map(toBookView),
        shelves: clone(shelves),
        bookmarks: clone(bookmarks),
        readingSessions: clone(sessions),
        webSources: clone(webSources),
        localPrefs: clone(localPrefs),
        syncStatus: clone(syncStatus),
      };
    },

    async importBookFile({ path, suggestedTitle }) {
      const name = path.split(/[\\/]/).pop() ?? 'livre.pdf';
      const bytes = buildSamplePdfBytes(suggestedTitle ?? name, 'Auteur', [
        `Document importe depuis ${name}`,
      ]);
      return importBytesInternal(bytes, name, suggestedTitle, false);
    },

    async importBookBytes({ bytes, filename, suggestedTitle }) {
      return importBytesInternal(bytes, filename, suggestedTitle, false);
    },

    async confirmDuplicateImport({ sha256, suggestedTitle }) {
      const pending = pendingDuplicates.get(sha256.toLowerCase());
      if (!pending) {
        throw new Error('Aucun import en attente pour ce doublon');
      }
      pendingDuplicates.delete(sha256.toLowerCase());
      const res = importBytesInternal(
        pending.bytes,
        pending.filename,
        suggestedTitle ?? pending.suggestedTitle,
        true
      );
      if (res.outcome !== 'imported') {
        throw new Error('Erreur interne lors de la confirmation du doublon');
      }
      return res.book;
    },

    async getBookBytes({ bookId }) {
      const book = findBook(bookId);
      if (!localFiles.has(book.id)) {
        throw new Error('Fichier local absent (évincé de cet appareil)');
      }
      const bytes = bookBytesMap.get(book.id);
      if (bytes) {
        return [...bytes];
      }
      return buildSamplePdfBytes(book.title, book.author ?? 'Auteur', [
        `Aperçu de ${book.title}`,
      ]);
    },

    async getBookThumbnail({ bookId }) {
      return thumbnails.get(bookId) ?? null;
    },

    async saveBookThumbnail({ bookId, bytes }) {
      const book = findBook(bookId);
      let binary = '';
      for (const b of bytes) {
        binary += String.fromCharCode(b);
      }
      const b64 = typeof btoa === 'function' ? btoa(binary) : '';
      thumbnails.set(book.id, `data:image/png;base64,${b64}`);
      book.hasThumbnail = true;
    },

    async parseEpubBook({ bookId }) {
      const book = findBook(bookId);
      if (!localFiles.has(book.id)) {
        throw new Error('Fichier local absent (évincé de cet appareil)');
      }
      const content = epubMap.get(book.id);
      if (content) {
        return clone(content.pkg);
      }
      return {
        title: book.title,
        author: book.author,
        chapters: [
          {
            index: 0,
            idRef: 'ch-1',
            archivePath: 'OEBPS/ch1.xhtml',
            title: 'Chapitre 1',
          },
        ],
        outline: [],
      };
    },

    async getEpubChapter({ bookId, chapterIndex }) {
      const book = findBook(bookId);
      const content = epubMap.get(book.id);
      const ch = content?.chapters[chapterIndex];
      if (!ch) {
        throw new Error(`Index de chapitre hors limites : ${chapterIndex}`);
      }
      return clone(ch);
    },

    async searchEpubBook({ bookId, query }) {
      const book = findBook(bookId);
      const content = epubMap.get(book.id);
      const q = query.trim().toLowerCase();
      if (!content || !q) {
        return [];
      }
      const matches: EpubSearchMatch[] = [];
      for (const ch of content.chapters) {
        const lower = ch.plainText.toLowerCase();
        const idx = lower.indexOf(q);
        if (idx >= 0) {
          const start = Math.max(0, idx - 35);
          const end = Math.min(ch.plainText.length, idx + q.length + 55);
          matches.push({
            chapterIndex: ch.index,
            chapterTitle: ch.title,
            excerpt: ch.plainText.slice(start, end),
            matchOffset: idx,
          });
        }
      }
      return matches;
    },

    async updateBookMetadata({ bookId, title, author, pageCount }) {
      const book = findBook(bookId);
      const trimmed = title.trim();
      if (!trimmed) {
        throw new Error('Le titre ne peut pas être vide');
      }
      book.title = trimmed;
      if (author !== undefined) {
        book.author = author?.trim() ? author.trim() : null;
      }
      if (typeof pageCount === 'number' && pageCount > 0) {
        book.pageCount = pageCount;
      }
      if (syncStatus.isConfigured) {
        syncStatus.pendingChangesCount += 1;
      }
      return clone(book);
    },

    async updateBookLocalOverrides({
      bookId,
      preferredTheme,
      autoCropMargins,
      prefersReflowMode,
    }) {
      const book = findBook(bookId);
      if (preferredTheme !== undefined) {
        book.preferredTheme = preferredTheme;
      }
      if (autoCropMargins !== undefined && autoCropMargins !== null) {
        book.autoCropMargins = autoCropMargins;
      }
      if (prefersReflowMode !== undefined && prefersReflowMode !== null) {
        book.prefersReflowMode = prefersReflowMode;
      }
      return clone(book);
    },

    async saveReadingProgress({
      bookId,
      currentPageIndex,
      currentChapterIndex,
      chapterProgressFraction,
      status,
    }) {
      const book = findBook(bookId);
      book.currentPageIndex = currentPageIndex;
      book.currentChapterIndex = currentChapterIndex;
      book.chapterProgressFraction = chapterProgressFraction;
      book.lastOpenedAt = new Date().toISOString();
      if (status) {
        book.status = status;
      } else if (book.status === 'toRead') {
        book.status = 'reading';
      }
      if (syncStatus.isConfigured) {
        syncStatus.pendingChangesCount += 1;
      }
      return clone(book);
    },

    async setBookStatus({ bookId, status }) {
      const book = findBook(bookId);
      book.status = status;
      if (syncStatus.isConfigured) {
        syncStatus.pendingChangesCount += 1;
      }
      return clone(book);
    },

    async toggleFavorite({ bookId }) {
      const book = findBook(bookId);
      book.isFavorite = !book.isFavorite;
      if (syncStatus.isConfigured) {
        syncStatus.pendingChangesCount += 1;
      }
      return clone(book);
    },

    async setBookShelves({ bookId, shelfIds }) {
      const book = findBook(bookId);
      book.shelfIDs = [...shelfIds];
      if (syncStatus.isConfigured) {
        syncStatus.pendingChangesCount += 1;
      }
      return clone(book);
    },

    async createShelf({ name }) {
      const trimmed = name.trim();
      if (!trimmed) {
        throw new Error("Le nom de l'étagère ne peut pas être vide");
      }
      const shelf: Shelf = {
        id: makeUuid(),
        name: trimmed,
        createdAt: new Date().toISOString(),
        sortOrder: shelves.length,
      };
      shelves.push(shelf);
      return clone(shelf);
    },

    async renameShelf({ shelfId, name }) {
      const shelf = shelves.find((s) => s.id === shelfId);
      if (!shelf) {
        throw new Error('Étagère introuvable');
      }
      const trimmed = name.trim();
      if (!trimmed) {
        throw new Error("Le nom de l'étagère ne peut pas être vide");
      }
      shelf.name = trimmed;
      return clone(shelf);
    },

    async deleteShelf({ shelfId }) {
      shelves = shelves.filter((s) => s.id !== shelfId);
      for (const b of books) {
        b.shelfIDs = b.shelfIDs.filter((id) => id !== shelfId);
      }
    },

    async toggleBookmark({
      bookId,
      pageIndex,
      excerpt,
      chapterProgressFraction,
      chapterTitle,
    }) {
      const existing = bookmarks.find(
        (bm) =>
          bm.bookID === bookId &&
          bm.pageIndex === pageIndex &&
          (chapterProgressFraction == null ||
            Math.abs((bm.chapterProgressFraction ?? 0) - chapterProgressFraction) < 0.06)
      );
      if (existing) {
        bookmarks = bookmarks.filter((bm) => bm.id !== existing.id);
        return { added: null, removedBookmarkId: existing.id };
      }
      const created: Bookmark = {
        id: makeUuid(),
        bookID: bookId,
        pageIndex,
        excerpt: excerpt ?? null,
        createdAt: new Date().toISOString(),
        chapterProgressFraction: chapterProgressFraction ?? null,
        chapterTitle: chapterTitle ?? null,
      };
      bookmarks.push(created);
      return { added: clone(created), removedBookmarkId: null };
    },

    async deleteBookmark({ bookmarkId }) {
      const before = bookmarks.length;
      bookmarks = bookmarks.filter((b) => b.id !== bookmarkId);
      return bookmarks.length < before;
    },

    async recordReadingSession({ bookId, startedAt, endedAt, activeDurationSeconds }) {
      const session: ReadingSession = {
        id: makeUuid(),
        bookID: bookId,
        startedAt,
        endedAt,
        activeDurationSeconds,
      };
      sessions.push(session);
      return clone(session);
    },

    async evictBookFile({ bookId }) {
      const book = findBook(bookId);
      if (!syncStatus.isConfigured || !confirmedRemoteBlobs.has(book.id)) {
        throw new Error(
          "Impossible de libérer l'espace : ce livre n'a pas encore été synchronisé sur votre serveur."
        );
      }
      localFiles.delete(book.id);
      if (!localPrefs.evictedBookIDs.includes(book.id)) {
        localPrefs.evictedBookIDs = [...localPrefs.evictedBookIDs, book.id];
      }
    },

    async downloadEvictedBook({ bookId }) {
      if (simulatedOffline || (typeof navigator !== 'undefined' && navigator.onLine === false)) {
        throw new Error(OFFLINE_EVICTED_MESSAGE);
      }
      const book = findBook(bookId);
      localFiles.add(book.id);
      localPrefs.evictedBookIDs = localPrefs.evictedBookIDs.filter((id) => id !== book.id);
    },

    async deleteBookEverywhere({ bookId }) {
      // Preserve ReadingSessions so totals & streaks remain intact!
      books = books.filter((b) => b.id !== bookId);
      localFiles.delete(bookId);
      confirmedRemoteBlobs.delete(bookId);
      bookmarks = bookmarks.filter((bm) => bm.bookID !== bookId);
      conflicts.delete(bookId);
      pendingReverts.delete(bookId);
      localPrefs.evictedBookIDs = localPrefs.evictedBookIDs.filter((id) => id !== bookId);
    },

    async deleteBookLocalOnly({ bookId }) {
      books = books.filter((b) => b.id !== bookId);
      localFiles.delete(bookId);
      bookmarks = bookmarks.filter((bm) => bm.bookID !== bookId);
      localPrefs.evictedBookIDs = localPrefs.evictedBookIDs.filter((id) => id !== bookId);
    },

    async getLocalPrefs() {
      return clone(localPrefs);
    },

    async saveLocalPrefs({ prefs }) {
      // Atomically preserve evictedBookIDs like EncryptedVault::save_ui_local_prefs
      localPrefs = {
        ...clone(prefs),
        evictedBookIDs: [...localPrefs.evictedBookIDs],
      };
      return clone(localPrefs);
    },

    async getWebSources() {
      return {
        presets: clone(FRENCH_PRESETS),
        customSources: clone(webSources),
      };
    },

    async addWebSource({ name, baseUrlString, allowedHosts }) {
      const trimmedName = name.trim();
      const trimmedUrl = baseUrlString.trim();
      if (!trimmedName) {
        throw new Error('Le nom de la source web ne peut pas être vide');
      }
      if (!trimmedUrl.startsWith('https://')) {
        throw new Error('Seul le protocole HTTPS est autorisé');
      }
      if (trimmedUrl.includes('#')) {
        throw new Error("Les fragments (#) ne sont pas autorisés dans l'URL de la source");
      }
      const parsed = new URL(trimmedUrl);
      const hosts = allowedHosts.length > 0 ? allowedHosts : [parsed.hostname.toLowerCase()];
      const ws: WebSource = {
        id: makeUuid(),
        name: trimmedName,
        baseURLString: parsed.toString(),
        allowedHosts: hosts,
        isEnabled: true,
        isBuiltIn: false,
        createdAt: new Date().toISOString(),
      };
      webSources.push(ws);
      return clone(ws);
    },

    async deleteWebSource({ sourceId }) {
      const before = webSources.length;
      webSources = webSources.filter((w) => w.id !== sourceId);
      return webSources.length < before;
    },

    async searchInternetArchive({ query, frenchOnly }) {
      const q = query.trim();
      if (!q) {
        throw new Error('Requête de recherche vide');
      }
      return [
        {
          id: 'candide_voltaire_fr',
          sourceID: 'internet-archive',
          title: `Candide — résultat pour « ${q} »`,
          author: 'Voltaire',
          year: '1759',
          language: frenchOnly ? 'fre' : 'fre / eng',
          downloadOptions: [],
        },
        {
          id: 'germinal_zola_fr',
          sourceID: 'internet-archive',
          title: `Germinal — édition domaine public`,
          author: 'Émile Zola',
          year: '1885',
          language: 'fre',
          downloadOptions: [],
        },
      ];
    },

    async resolveInternetArchiveOptions({ identifier }) {
      return [
        {
          format: 'epub',
          url: `https://archive.org/download/${identifier}/${identifier}.epub`,
          fileSizeBytes: 845_000,
          fileName: `${identifier}.epub`,
        },
        {
          format: 'pdf',
          url: `https://archive.org/download/${identifier}/${identifier}.pdf`,
          fileSizeBytes: 2_310_000,
          fileName: `${identifier}.pdf`,
        },
      ];
    },

    async downloadFromHttpsUrl({ url, suggestedTitle }) {
      if (!url.trim().startsWith('https://')) {
        throw new Error('Seul le protocole HTTPS est autorisé');
      }
      const title =
        suggestedTitle?.trim() ||
        url.split('/').pop()?.replace(/\.(pdf|epub)$/i, '') ||
        'Téléchargement HTTPS';
      const bytes = buildSamplePdfBytes(title, 'Domaine public', [
        `Téléchargé depuis ${url}`,
      ]);
      return importBytesInternal(bytes, `${title}.pdf`, title, false);
    },

    async openSandboxedSourceBrowser({ sourceId }) {
      const preset = FRENCH_PRESETS.find((p) => p.id === sourceId);
      const custom = webSources.find((w) => w.id === sourceId);
      if (!preset && !custom) {
        throw new Error(`Source web introuvable : ${sourceId}`);
      }
    },

    async generateSyncSecretKey() {
      const bytes = new Uint8Array(32);
      if (typeof crypto !== 'undefined' && typeof crypto.getRandomValues === 'function') {
        crypto.getRandomValues(bytes);
      } else {
        for (let i = 0; i < 32; i += 1) {
          bytes[i] = Math.floor(Math.random() * 256);
        }
      }
      let str = '';
      for (const b of bytes) {
        str += String.fromCharCode(b);
      }
      return btoa(str).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    },

    async getSyncStatus() {
      syncStatus.unresolvedConflictsCount = conflicts.size;
      return clone(syncStatus);
    },

    async setupSync({ serverUrl, accessToken, syncSecretKey, deviceName }) {
      const trimmedUrl = serverUrl.trim();
      if (!trimmedUrl.startsWith('https://')) {
        throw new Error("L'URL du serveur de synchronisation doit utiliser HTTPS.");
      }
      if (!accessToken.trim()) {
        throw new Error("Le jeton d'accès serveur est requis.");
      }
      if (syncSecretKey.trim().length < 16) {
        throw new Error('La clé secrète doit contenir au moins 16 caractères.');
      }
      if (syncSecretKey.trim() === 'WRONG_KEY_1234567890') {
        throw new Error('Clé secrète incorrecte');
      }

      syncCreds = {
        serverUrl: trimmedUrl.replace(/\/+$/, ''),
        accessToken: accessToken.trim(),
        syncSecretKey: syncSecretKey.trim(),
      };
      for (const b of books) {
        if (localFiles.has(b.id)) {
          confirmedRemoteBlobs.add(b.id);
        }
      }
      syncStatus = {
        ...syncStatus,
        isConfigured: true,
        serverUrl: syncCreds.serverUrl,
        deviceName: deviceName?.trim() || syncStatus.deviceName,
        vaultId: syncStatus.vaultId ?? makeUuid(),
        lastSyncedAt: new Date().toISOString(),
        pendingChangesCount: 0,
        lastError: null,
        unresolvedConflictsCount: conflicts.size,
      };
      return clone(syncStatus);
    },

    async pairFromUri({ uri, deviceName }) {
      const trimmed = uri.trim();
      if (!trimmed.startsWith('liseuse-sync://pair')) {
        throw new Error('URI de jumelage invalide (format liseuse-sync://pair attendu).');
      }
      const parsed = new URL(trimmed);
      const payload = parsed.searchParams.get('payload');
      if (!payload) {
        throw new Error('Charge utile de jumelage manquante.');
      }
      const b64 = payload.replace(/-/g, '+').replace(/_/g, '/');
      const padded = b64 + '='.repeat((4 - (b64.length % 4)) % 4);
      const bundle = JSON.parse(atob(padded)) as PairingBundleResponse['bundle'];
      return this.setupSync({
        serverUrl: bundle.serverUrl,
        accessToken: bundle.accessToken,
        syncSecretKey: bundle.syncSecretKey,
        deviceName,
      });
    },

    async getPairingBundle() {
      if (!syncCreds) {
        throw new Error('Synchronisation non configurée');
      }
      const bundle = {
        v: 1,
        serverUrl: syncCreds.serverUrl,
        accessToken: syncCreds.accessToken,
        syncSecretKey: syncCreds.syncSecretKey,
      };
      const payload = btoa(JSON.stringify(bundle))
        .replace(/\+/g, '-')
        .replace(/\//g, '_')
        .replace(/=+$/, '');
      return {
        bundle,
        uri: `liseuse-sync://pair?v=1&payload=${payload}`,
      };
    },

    async syncNow() {
      if (!syncStatus.isConfigured) {
        throw new Error('Synchronisation non configurée');
      }
      for (const b of books) {
        if (localFiles.has(b.id)) {
          confirmedRemoteBlobs.add(b.id);
        }
      }
      syncStatus = {
        ...syncStatus,
        lastSyncedAt: new Date().toISOString(),
        lastSeq: syncStatus.lastSeq + 1,
        pendingChangesCount: 0,
        lastError: null,
        unresolvedConflictsCount: conflicts.size,
      };
      return clone(syncStatus);
    },

    async disconnectSync() {
      syncCreds = null;
      syncStatus = {
        ...syncStatus,
        isConfigured: false,
        serverUrl: null,
        vaultId: null,
        lastSyncedAt: null,
        pendingChangesCount: 0,
        lastError: null,
        unresolvedConflictsCount: 0,
      };
      conflicts.clear();
      pendingReverts.clear();
    },

    async resetRemoteVault({ newSyncSecretKey }) {
      if (!syncCreds) {
        throw new Error('Synchronisation non configurée');
      }
      if (newSyncSecretKey?.trim()) {
        syncCreds.syncSecretKey = newSyncSecretKey.trim();
      }
      conflicts.clear();
      pendingReverts.clear();
      syncStatus = {
        ...syncStatus,
        vaultId: makeUuid(),
        lastSeq: 1,
        lastSyncedAt: new Date().toISOString(),
        pendingChangesCount: 0,
        unresolvedConflictsCount: 0,
        lastError: null,
      };
      return clone(syncStatus);
    },

    async revertRemoteJump({ bookId }) {
      const book = findBook(bookId);
      const pending = pendingReverts.get(book.id);
      if (pending) {
        book.currentPageIndex = pending.previousPageIndex;
        book.currentChapterIndex = pending.previousChapterIndex;
        book.chapterProgressFraction = pending.previousChapterProgressFraction;
        book.status = pending.previousStatus;
        pendingReverts.delete(book.id);
      }
      return clone(book);
    },

    async resolveReadingConflict({ bookId, choice }) {
      const book = findBook(bookId);
      const conflict = conflicts.get(book.id);
      if (conflict) {
        const chosen = choice === 'remote' ? conflict.remote : conflict.local;
        book.currentPageIndex = chosen.currentPageIndex;
        book.currentChapterIndex = chosen.currentChapterIndex;
        book.chapterProgressFraction = chosen.chapterProgressFraction;
        book.status = chosen.status;
        conflicts.delete(book.id);
        syncStatus.unresolvedConflictsCount = conflicts.size;
      }
      // Recompute progress sanity
      void computeBookProgressPercent(book);
      return clone(book);
    },
  };
}
