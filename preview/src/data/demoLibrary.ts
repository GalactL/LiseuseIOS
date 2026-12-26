import { EDITORIAL_PALETTE, EPUB_TYPOGRAPHY_LIMITS } from '../tokens/editorialTokens';
import type {
  Book,
  Bookmark,
  EPUBChapter,
  EPUBTypographySettings,
  OfflineCatalogEntry,
  PDFDemoPage,
  PDFDisplaySettings,
  ReaderOutlineItem,
  ReadingSession,
  RecommendedSourcePreset,
  Shelf,
  WebSource,
} from '../types/models';

export interface DemoStateSnapshot {
  books: Book[];
  shelves: Shelf[];
  bookmarks: Bookmark[];
  readingSessions: ReadingSession[];
  webSources: WebSource[];
  isInternetArchiveEnabled: boolean;
  epubSettings: EPUBTypographySettings;
  pdfSettings: PDFDisplaySettings;
  brightness: number;
}

function svgToDataUrl(svg: string): string {
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg.trim())}`;
}

function escapeXml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function buildEditorialCoverSvg(options: {
  bg: string;
  accent: string;
  ink: string;
  author: string;
  titleLines: string[];
  subtitle: string;
  ornament: 'compass' | 'fable' | 'botanical' | 'maritime' | 'arch' | 'crown';
}): string {
  const { bg, accent, ink, author, titleLines, subtitle, ornament } = options;

  let ornamentSvg = '';
  if (ornament === 'compass') {
    ornamentSvg = `
      <circle cx="150" cy="272" r="34" fill="none" stroke="${accent}" stroke-width="1.4" opacity="0.85"/>
      <circle cx="150" cy="272" r="24" fill="none" stroke="${accent}" stroke-width="0.8" opacity="0.5"/>
      <path d="M150 232 L156 266 L190 272 L156 278 L150 312 L144 278 L110 272 L144 266 Z" fill="${accent}" opacity="0.75"/>
      <circle cx="150" cy="272" r="4" fill="${bg}"/>
    `;
  } else if (ornament === 'fable') {
    ornamentSvg = `
      <path d="M112 288 C126 254, 174 254, 188 288" fill="none" stroke="${accent}" stroke-width="1.5"/>
      <path d="M150 244 L150 298" stroke="${accent}" stroke-width="1.2"/>
      <circle cx="150" cy="244" r="5" fill="${accent}"/>
      <path d="M132 266 Q150 250 168 266" fill="none" stroke="${accent}" stroke-width="1.2"/>
    `;
  } else if (ornament === 'botanical') {
    ornamentSvg = `
      <path d="M150 310 C150 276, 150 252, 150 238" stroke="${accent}" stroke-width="1.4" fill="none"/>
      <path d="M150 264 C132 254, 122 240, 128 232 C140 234, 148 248, 150 264 Z" fill="${accent}" opacity="0.75"/>
      <path d="M150 274 C168 264, 178 250, 172 242 C160 244, 152 258, 150 274 Z" fill="${accent}" opacity="0.75"/>
      <circle cx="150" cy="234" r="7" fill="none" stroke="${accent}" stroke-width="1.4"/>
    `;
  } else if (ornament === 'maritime') {
    ornamentSvg = `
      <path d="M108 274 Q129 258 150 274 T192 274" fill="none" stroke="${accent}" stroke-width="1.6"/>
      <path d="M114 288 Q132 274 150 288 T186 288" fill="none" stroke="${accent}" stroke-width="1.2" opacity="0.7"/>
      <circle cx="150" cy="248" r="14" fill="none" stroke="${accent}" stroke-width="1.4"/>
    `;
  } else if (ornament === 'arch') {
    ornamentSvg = `
      <path d="M124 304 L124 264 A26 26 0 0 1 176 264 L176 304" fill="none" stroke="${accent}" stroke-width="1.6"/>
      <path d="M134 304 L134 266 A16 16 0 0 1 166 266 L166 304" fill="none" stroke="${accent}" stroke-width="0.9" opacity="0.7"/>
      <line x1="114" y1="304" x2="186" y2="304" stroke="${accent}" stroke-width="1.4"/>
    `;
  } else {
    ornamentSvg = `
      <polygon points="150,240 162,266 190,266 168,282 176,308 150,292 124,308 132,282 110,266 138,266" fill="none" stroke="${accent}" stroke-width="1.4"/>
      <circle cx="150" cy="276" r="4" fill="${accent}"/>
    `;
  }

  const titleSvg = titleLines
    .map(
      (line, index) =>
        `<text x="150" y="${124 + index * 30}" text-anchor="middle" font-family="Georgia, 'Iowan Old Style', serif" font-size="22" font-weight="600" fill="${ink}">${escapeXml(line)}</text>`
    )
    .join('\n  ');

  const svg = `
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 420" width="300" height="420">
  <rect width="300" height="420" fill="${bg}"/>
  <rect x="16" y="16" width="268" height="388" rx="4" fill="none" stroke="${accent}" stroke-width="1.2" opacity="0.65"/>
  <rect x="22" y="22" width="256" height="376" rx="2" fill="none" stroke="${accent}" stroke-width="0.6" opacity="0.4"/>
  <text x="150" y="64" text-anchor="middle" font-family="Georgia, serif" font-size="12" letter-spacing="2.4" fill="${accent}">${escapeXml(author.toUpperCase())}</text>
  <line x1="96" y1="80" x2="204" y2="80" stroke="${accent}" stroke-width="0.9" opacity="0.6"/>
  ${titleSvg}
  ${ornamentSvg}
  <line x1="88" y1="342" x2="212" y2="342" stroke="${accent}" stroke-width="0.8" opacity="0.5"/>
  <text x="150" y="366" text-anchor="middle" font-family="Georgia, serif" font-size="11" letter-spacing="1.4" fill="${ink}" opacity="0.72">${escapeXml(subtitle)}</text>
</svg>
`;
  return svgToDataUrl(svg);
}

function makeChapter(id: string, title: string, href: string, paragraphs: string[]): EPUBChapter {
  const htmlBody = paragraphs.map((p) => `<p>${escapeXml(p)}</p>`).join('\n');
  const htmlContent = `<article><h1>${escapeXml(title)}</h1>\n${htmlBody}</article>`;
  const plainText = `${title}. ${paragraphs.join(' ')}`;
  return { id, title, href, htmlContent, plainText };
}

function isoAtLocalDayOffset(referenceDate: Date, dayOffset: number, hour: number, minute: number): string {
  const d = new Date(
    referenceDate.getFullYear(),
    referenceDate.getMonth(),
    referenceDate.getDate() + dayOffset,
    hour,
    minute,
    0,
    0
  );
  return d.toISOString();
}

/**
 * Exact 5 recommended French public-domain sources mirroring `RecommendedFrenchSources.swift`.
 */
export const RECOMMENDED_FRENCH_SOURCES: readonly RecommendedSourcePreset[] = [
  {
    id: 'beq',
    name: 'Bibliothèque électronique du Québec (BEQ)',
    shortDescription:
      'Classiques francophones et littérature mondiale du domaine public en EPUB et PDF.',
    baseUrl: 'https://beq.ebooksgratuits.com',
    allowedHosts: ['beq.ebooksgratuits.com', 'ebooksgratuits.com'],
  },
  {
    id: 'elg',
    name: 'Ebooks libres et gratuits (ELG)',
    shortDescription: "Catalogue communautaire d'ouvrages francophones libres de droits sans DRM.",
    baseUrl: 'https://www.ebooksgratuits.com',
    allowedHosts: ['ebooksgratuits.com'],
  },
  {
    id: 'gallica',
    name: 'Gallica (BnF)',
    shortDescription:
      'Bibliothèque numérique de la Bibliothèque nationale de France en accès libre.',
    baseUrl: 'https://gallica.bnf.fr',
    allowedHosts: ['gallica.bnf.fr'],
  },
  {
    id: 'wikisource-fr',
    name: 'Wikisource francophone',
    shortDescription:
      'Textes du domaine public vérifiés par la communauté avec export EPUB et PDF.',
    baseUrl: 'https://fr.wikisource.org',
    allowedHosts: ['fr.wikisource.org', 'ws-export.wmcloud.org'],
  },
  {
    id: 'noslivres',
    name: 'Nos Livres',
    shortDescription:
      'Catalogue unifié regroupant les principales bibliothèques francophones libres.',
    baseUrl: 'https://noslivres.net',
    allowedHosts: [
      'noslivres.net',
      'beq.ebooksgratuits.com',
      'ebooksgratuits.com',
      'gallica.bnf.fr',
    ],
  },
] as const;

const COVER_VERNE = buildEditorialCoverSvg({
  bg: '#F4ECD8',
  accent: '#7D5A2A',
  ink: '#1C1B18',
  author: 'Jules Verne',
  titleLines: ['Le Tour du monde', 'en quatre-vingts', 'jours'],
  subtitle: 'ÉDITION CLASSIQUE · 1872',
  ornament: 'compass',
});

const COVER_LAFONTAINE = buildEditorialCoverSvg({
  bg: '#EFE9DD',
  accent: '#4F5D46',
  ink: '#1C1B18',
  author: 'Jean de La Fontaine',
  titleLines: ['Fables choisies'],
  subtitle: 'ÉDITION TYPOGRAPHIQUE · PDF',
  ornament: 'fable',
});

const COVER_BAUDELAIRE = buildEditorialCoverSvg({
  bg: '#1E1D1B',
  accent: '#C9A86A',
  ink: '#EDEAE2',
  author: 'Charles Baudelaire',
  titleLines: ['Les Fleurs du mal', 'Choix de poèmes'],
  subtitle: 'DOMAINE PUBLIC · POÉSIE',
  ornament: 'botanical',
});

const COVER_VINGT_MILLE = buildEditorialCoverSvg({
  bg: '#E8EFEF',
  accent: '#2F5666',
  ink: '#1C1B18',
  author: 'Jules Verne',
  titleLines: ['Vingt mille lieues', 'sous les mers'],
  subtitle: 'ARCHIVE FRANCOPHONE · EPUB',
  ornament: 'maritime',
});

const COVER_MISERABLES = buildEditorialCoverSvg({
  bg: '#F2ECE4',
  accent: '#6B4237',
  ink: '#1C1B18',
  author: 'Victor Hugo',
  titleLines: ['Les Misérables', 'Pages choisies'],
  subtitle: 'ARCHIVE FRANCOPHONE · EPUB',
  ornament: 'arch',
});

const COVER_MONTE_CRISTO = buildEditorialCoverSvg({
  bg: '#ECEAE3',
  accent: '#594A32',
  ink: '#1C1B18',
  author: 'Alexandre Dumas',
  titleLines: ['Le Comte de', 'Monte-Cristo'],
  subtitle: 'ARCHIVE FRANCOPHONE · EPUB',
  ornament: 'crown',
});

/**
 * 6 realistic French public-domain catalog entries searchable offline in the
 * Internet Archive / Découvrir panel with instant local import.
 */
export const OFFLINE_IA_CATALOG: readonly OfflineCatalogEntry[] = [
  {
    id: 'ia-verne-nautilus',
    title: 'Vingt mille lieues sous les mers',
    author: 'Jules Verne',
    year: 1870,
    format: 'epub',
    language: 'Français',
    description:
      'Expédition maritime à bord du Nautilus, de la frégate Abraham-Lincoln aux abysses du Pacifique.',
    pageCount: 3,
    coverDataUrl: COVER_VINGT_MILLE,
    epubChapters: [
      makeChapter(
        'nautilus-1',
        'Chapitre I — Un écueil fuyant',
        'chapitre-1.xhtml',
        [
          "Depuis plusieurs mois, les journaux maritimes d'Europe et d'Amérique relataient des rencontres singulières en haute mer. Plusieurs navires marchands avaient croisé une masse fusiforme, plus longue et plus rapide qu'une baleine, qui glissait entre deux eaux en laissant derrière elle une lueur phosphorescente.",
          "Dans les ports de Liverpool, de New York et du Havre, capitaines et naturalistes débattaient vivement de cette énigme. Certains évoquaient un récif flottant ; d'autres soutenaient l'existence d'un cétacé d'une taille encore jamais répertoriée dans les catalogues de zoologie.",
          "Au Muséum de Paris, les carnets d'observations s'empilaient sur les tables de travail. Le professeur Aronnax relisait chaque relevé de longitude, persuadé qu'une explication rationnelle attendait au cœur des courants océaniques.",
        ]
      ),
      makeChapter(
        'nautilus-2',
        'Chapitre II — À bord de la frégate',
        'chapitre-2.xhtml',
        [
          "Lorsque la frégate rapide quitta le quai de Brooklyn sous un ciel clair, la passerelle bourdonnait d'une impatience silencieuse. Les vigies scrutaient l'horizon à la longue-vue, prêtes à signaler le moindre bouillonnement anormal à la surface des vagues.",
          "Sur le gaillard d'avant, le harponneur canadien Ned Land nettoyait calmement ses instruments tout en racontant ses campagnes dans les mers polaires. À ses côtés, Conseil classait méthodiquement les espèces marines par ordres et par familles.",
          "Nuit après nuit, le navire sillonna le Pacifique nord, porté par la vapeur et par la certitude qu'une rencontre décisive approchait.",
        ]
      ),
      makeChapter(
        'nautilus-3',
        'Chapitre III — Le salon sous-marin',
        'chapitre-3.xhtml',
        [
          "Derrière les panneaux métalliques du vaisseau inconnu s'ouvrait une vaste salle tapissée d'ouvrages scientifiques, de cartes hydrographiques et de vitrines renfermant des coquillages rares. Une lumière électrique douce éclairait les reliures et les instruments de précision.",
          "Lorsque les volets d'acier glissèrent lentement sur les parois, la mer apparut dans toute sa profondeur limpide. Des bancs de poissons argentés frôlaient les hublots épais, révélant un monde silencieux que nul savant n'avait encore contemplé de si près.",
        ]
      ),
    ],
    outline: [
      { id: 'n-toc-1', title: 'Chapitre I — Un écueil fuyant', level: 0, chapterIndex: 0 },
      { id: 'n-toc-2', title: 'Chapitre II — À bord de la frégate', level: 0, chapterIndex: 1 },
      { id: 'n-toc-3', title: 'Chapitre III — Le salon sous-marin', level: 0, chapterIndex: 2 },
    ],
  },
  {
    id: 'ia-hugo-miserables',
    title: 'Les Misérables — Pages choisies',
    author: 'Victor Hugo',
    year: 1862,
    format: 'epub',
    language: 'Français',
    description:
      'Récit d’hospitalité à Digne et premiers pas vers la rédemption dans la France du XIXe siècle.',
    pageCount: 3,
    coverDataUrl: COVER_MISERABLES,
    epubChapters: [
      makeChapter(
        'miserables-1',
        'Livre I — La maison de Digne',
        'livre-1.xhtml',
        [
          "Au crépuscule d'une journée d'octobre, un voyageur poussiéreux entra dans la petite ville de Digne après de longues heures de marche sur les routes caillouteuses de Provence. Les auberges fermèrent leurs portes une à une devant son manteau usé et son air exténué.",
          "Seule une maison modeste, adossée à l'hôpital, laissait filtrer la chaleur d'un feu de cheminée derrière ses volets entrouverts. L'évêque y vivait simplement, partageant sa table avec ceux que le sort avait laissés sur le bord du chemin.",
        ]
      ),
      makeChapter(
        'miserables-2',
        'Livre II — Les chandeliers d’argent',
        'livre-2.xhtml',
        [
          "Sur la nappe blanche, deux chandeliers anciens reflétaient la flamme tranquille du repas du soir. Aucun mot de méfiance ne fut prononcé ; l'hôte offrit du pain, un lit propre et l'écoute rare que l'on réserve aux égaux.",
          "Le lendemain matin, un geste inattendu de miséricorde bouleversa la trajectoire entière de l'ancien forçat. Comprendre que l'on peut être cru et relevé fit naître en lui une résolution silencieuse qui ne devait plus le quitter.",
        ]
      ),
      makeChapter(
        'miserables-3',
        'Livre III — Une lumière nouvelle',
        'livre-3.xhtml',
        [
          "Des années plus tard, dans une cité industrielle du nord, un maire discret veillait sur les ateliers, les écoles et les familles éprouvées par l'hiver. Nul ne devinait le passé de cet homme qui mesurait sa richesse au bien qu'il pouvait accomplir sans bruit.",
        ]
      ),
    ],
    outline: [
      { id: 'm-toc-1', title: 'Livre I — La maison de Digne', level: 0, chapterIndex: 0 },
      { id: 'm-toc-2', title: 'Livre II — Les chandeliers d’argent', level: 0, chapterIndex: 1 },
      { id: 'm-toc-3', title: 'Livre III — Une lumière nouvelle', level: 0, chapterIndex: 2 },
    ],
  },
  {
    id: 'ia-dumas-montecristo',
    title: 'Le Comte de Monte-Cristo — Le Château d’If',
    author: 'Alexandre Dumas',
    year: 1844,
    format: 'epub',
    language: 'Français',
    description:
      'L’arrivée du Pharaon à Marseille, la rencontre de l’abbé Faria et l’évasion vers la liberté.',
    pageCount: 3,
    coverDataUrl: COVER_MONTE_CRISTO,
    epubChapters: [
      makeChapter(
        'mc-1',
        'Chapitre I — L’arrivée à Marseille',
        'chapitre-1.xhtml',
        [
          "Par un matin clair de février, le trois-mâts le Pharaon glissa lentement devant le fort Saint-Jean sous le regard attentif des armateurs massés sur le quai. À la barre, le jeune second Edmond Dantès dirigeait la manœuvre avec une assurance qui forçait l'admiration de tout l'équipage.",
          "Le port tout entier bruissait de promesses : un commandement annoncé, un père vieillissant à retrouver et des fiançailles proches dans le village des Catalans.",
        ]
      ),
      makeChapter(
        'mc-2',
        'Chapitre II — Le voisin de cellule',
        'chapitre-2.xhtml',
        [
          "Dans les profondeurs humides de la forteresse insulaire, les saisons ne se distinguaient plus que par le souffle du mistral contre les pierres. Un soir, un grattement régulier derrière le mur brisa des années de solitude absolue.",
          "L'abbé Faria apparut avec une lampe improvisée et un esprit resté intact malgré la captivité. Entre les deux prisonniers commença une longue transmission de langues, d'histoire, de sciences et de patience.",
        ]
      ),
      makeChapter(
        'mc-3',
        'Chapitre III — L’île de Monte-Cristo',
        'chapitre-3.xhtml',
        [
          "Lorsque la barque des contrebandiers déposa l'évadé sur les rochers rouges de l'îlot désert, la Méditerranée étincelait sous le soleil de midi. Une nouvelle existence commençait, guidée par la mémoire et par une volonté inflexible.",
        ]
      ),
    ],
    outline: [
      { id: 'mc-toc-1', title: 'Chapitre I — L’arrivée à Marseille', level: 0, chapterIndex: 0 },
      { id: 'mc-toc-2', title: 'Chapitre II — Le voisin de cellule', level: 0, chapterIndex: 1 },
      { id: 'mc-toc-3', title: 'Chapitre III — L’île de Monte-Cristo', level: 0, chapterIndex: 2 },
    ],
  },
  {
    id: 'ia-balzac-goriot',
    title: 'Le Père Goriot — Pension Vauquer',
    author: 'Honoré de Balzac',
    year: 1835,
    format: 'pdf',
    language: 'Français',
    description:
      'Tableau parisien de la rue Neuve-Sainte-Geneviève et des ambitions d’Eugène de Rastignac.',
    pageCount: 4,
    pdfDemoPages: [
      {
        pageIndex: 0,
        heading: 'LE PÈRE GORIOT — Édition de poche',
        paragraphs: [
          "Dans la partie basse de la rue Neuve-Sainte-Geneviève, à l'endroit où le pavé descend vers le faubourg Saint-Marceau, s'élève une pension bourgeoise dont la façade ocre conserve les traces des hivers parisiens.",
          "Autour de la longue table recouverte d'une toile cirée se croisent étudiants en droit, employés modestes et rentiers silencieux venus chercher un couvert abordable et un peu de chaleur humaine.",
        ],
        footer: 'Honoré de Balzac — Page 1',
      },
      {
        pageIndex: 1,
        heading: 'La salle à manger commune',
        paragraphs: [
          "À sept heures précises, les pas résonnent dans l'escalier étroit. Eugène de Rastignac observe les visages, compare les habitudes de chacun et rêve aux salons brillants de la chaussée d'Antin où se jouent les destinées mondaines.",
          "Au bout de la table, le vieux Goriot mange en silence, attentif aux nouvelles qui viennent de ses deux filles, pour lesquelles il accepte chaque sacrifice sans jamais se plaindre.",
        ],
        footer: 'Honoré de Balzac — Page 2',
      },
      {
        pageIndex: 2,
        heading: 'Les ambitions d’un étudiant',
        paragraphs: [
          "Entre les amphithéâtres de la faculté et les soirées aristocratiques, le jeune provincial découvre les règles implicites d'une capitale où l'élégance masque souvent des calculs impitoyables.",
        ],
        footer: 'Honoré de Balzac — Page 3',
      },
      {
        pageIndex: 3,
        heading: 'Sur les hauteurs de Paris',
        paragraphs: [
          "Au soir d'une journée grise, le regard embrasse la Seine, les dômes et les lumières qui s'allument une à une. Paris apparaît à la fois comme un théâtre fascinant et une épreuve de caractère.",
        ],
        footer: 'Honoré de Balzac — Page 4',
      },
    ],
    outline: [
      { id: 'bg-1', title: 'La pension Vauquer', level: 0, pageIndex: 0 },
      { id: 'bg-2', title: 'La salle à manger commune', level: 0, pageIndex: 1 },
      { id: 'bg-3', title: 'Sur les hauteurs de Paris', level: 0, pageIndex: 3 },
    ],
  },
  {
    id: 'ia-sand-mare',
    title: 'La Mare au Diable',
    author: 'George Sand',
    year: 1846,
    format: 'epub',
    language: 'Français',
    description:
      'Pastorale berrichonne célébrant le travail des champs, la sincérité et les chemins forestiers.',
    pageCount: 2,
    epubChapters: [
      makeChapter(
        'sand-1',
        'Chapitre I — Le labour d’automne',
        'chapitre-1.xhtml',
        [
          "À la lisière des labours d'automne, une brume légère flottait au-dessus des sillons fraîchement retournés. Les bœufs avançaient d'un pas égal sous la voix calme du laboureur, tandis que les feuilles dorées des chênes tombaient lentement sur la terre humide.",
          "Dans la campagne du Berry, chaque geste répété de génération en génération portait une dignité tranquille que les chroniques des villes oubliaient trop souvent de raconter.",
        ]
      ),
      makeChapter(
        'sand-2',
        'Chapitre II — La clairière dans la brume',
        'chapitre-2.xhtml',
        [
          "Lorsque la nuit tomba plus vite que prévu sur les sentiers boisés, Germain et la jeune Marie firent halte près d'un étang entouré de roseaux. Un feu de branches sèches réchauffa l'enfant endormi tandis que la conversation révélait la droiture de deux cœurs simples.",
        ]
      ),
    ],
    outline: [
      { id: 's-1', title: 'Chapitre I — Le labour d’automne', level: 0, chapterIndex: 0 },
      { id: 's-2', title: 'Chapitre II — La clairière dans la brume', level: 0, chapterIndex: 1 },
    ],
  },
  {
    id: 'ia-zola-germinal',
    title: 'Germinal — Le Voreux',
    author: 'Émile Zola',
    year: 1885,
    format: 'pdf',
    language: 'Français',
    description:
      'Chronique sociale dans les plaines minières du Nord, à l’aube d’un hiver rigoureux.',
    pageCount: 3,
    pdfDemoPages: [
      {
        pageIndex: 0,
        heading: 'GERMINAL — Cahier de lecture',
        paragraphs: [
          "Dans la plaine rase balayée par le vent de mars, un jeune mécanicien sans emploi suivait la route pavée en direction des fosses. Au loin, les feux rouges des brasiers découpaient la silhouette sombre des chevalements sur le ciel d'encre.",
          "Près du brasero, le vieux charretier racontait l'histoire des familles qui descendaient chaque matin sous terre pour extraire la houille.",
        ],
        footer: 'Émile Zola — Page 1',
      },
      {
        pageIndex: 1,
        heading: 'La descente au puits',
        paragraphs: [
          "À l'aube, les cages d'acier avalaient les équipes équipées de lampes de sûreté. Dans les galeries étroites, le bruit cadencé des pics répondait au grondement sourd des berlines sur les rails.",
        ],
        footer: 'Émile Zola — Page 2',
      },
      {
        pageIndex: 2,
        heading: 'Un printemps souterrain',
        paragraphs: [
          "Malgré la rigueur de l'hiver et les épreuves partagées dans le coron, une espérance tenace germait sous la terre noire, annonçant des jours où le travail serait reconnu à sa juste valeur.",
        ],
        footer: 'Émile Zola — Page 3',
      },
    ],
    outline: [
      { id: 'z-1', title: 'La plaine du Nord', level: 0, pageIndex: 0 },
      { id: 'z-2', title: 'La descente au puits', level: 0, pageIndex: 1 },
      { id: 'z-3', title: 'Un printemps souterrain', level: 0, pageIndex: 2 },
    ],
  },
];

/**
 * Generates the complete, deterministic French public-domain demo state for Liseuse.
 */
export function createDemoState(referenceDate: Date = new Date()): DemoStateSnapshot {
  const shelfClassiques: Shelf = { id: 'shelf-classiques', name: 'Classiques français' };
  const shelfVoyages: Shelf = { id: 'shelf-voyages', name: 'Voyages & Aventures' };
  const shelfPoesie: Shelf = { id: 'shelf-poesie', name: 'Poésie' };

  // Book 1 — EPUB, reading, favorite, ~34% progress ((1 + 0.70) / 5 = 34%)
  const verneChapters: EPUBChapter[] = [
    makeChapter(
      'verne-ch-1',
      'Chapitre I — Phileas Fogg et Passepartout',
      'chapitre-1.xhtml',
      [
        "Au numéro 7 de Savile Row, dans le quartier paisible de Burlington Gardens à Londres, demeurait un gentleman aussi méthodique qu'énigmatique nommé Phileas Fogg. Membre discret du Reform-Club, il réglait chaque heure de son existence avec l'exactitude d'un chronomètre de marine.",
        "Personne ne lui connaissait de métier ni de parents, mais chacun savait que son couvert était mis à la même table, à la même minute, et que ses pas comptaient invariablement le même nombre d'enjambées entre sa porte et le salon de lecture.",
        "Ce matin d'octobre 1872, un nouveau domestique français se présenta dans le vestibule. Jean, surnommé Passepartout pour son habileté à se tirer des situations les plus imprévues, aspirait enfin à une vie calme et régulière après avoir exercé dix professions différentes sur les routes d'Europe.",
        "L'entretien dura moins de trois minutes. Après avoir vérifié l'heure à sa montre de poche et indiqué la température exacte de l'eau du matin, Phileas Fogg prit son chapeau, souhaita la bienvenue à Passepartout et sortit d'un pas égal vers le Reform-Club.",
      ]
    ),
    makeChapter(
      'verne-ch-2',
      'Chapitre II — Le pari du Reform-Club',
      'chapitre-2.xhtml',
      [
        "Dans le grand salon boisé du club, entre deux parties de whist, les membres commentaient un article du Morning Chronicle consacré à l'ouverture d'un nouveau tronçon ferroviaire aux Indes. Selon le journal, il devenait désormais possible d'accomplir le tour complet de la Terre en quatre-vingts jours.",
        "Les ingénieurs et les banquiers présents accueillirent ce calcul avec un sourire sceptique : retards maritimes, vents contraires, neiges d'hiver et correspondances manquées devaient, selon eux, ruiner une telle précision théorique.",
        "Impassible derrière ses cartes, Phileas Fogg soutint au contraire que l'imprévu n'existait pas pour qui savait combiner les horaires des paquebots et des chemins de fer. Pour prouver la justesse de son raisonnement, il engagea vingt mille livres sterling et annonça son départ dès le train du soir.",
        "De retour à Savile Row, Passepartout, stupéfait, eut à peine le temps de glisser deux chemises et trois paires de bas dans un sac de voyage. Avant que la pendule de la cheminée n'eût sonné huit heures et demie, maître et serviteur roulaient déjà vers la gare de Charing Cross.",
      ]
    ),
    makeChapter(
      'verne-ch-3',
      'Chapitre III — De Suez à Bombay',
      'chapitre-3.xhtml',
      [
        "Sept jours après avoir quitté les brumes de la Tamise, le paquebot Mongolia jetait l'ancre devant Suez sous un ciel d'azur éclatant. Sur le quai encombré de malles et de marchands, l'inspecteur Fix observait chaque passager débarquant pour faire viser son passeport au consulat.",
        "Persuadé de reconnaître dans le voyageur pressé le fugitif d'un vol commis à la Banque d'Angleterre, le détective décida de s'embarquer sur le même navire en direction de Bombay, espérant recevoir son mandat d'arrêt dès l'escale suivante.",
        "Pendant la traversée de la mer Rouge puis de l'océan Indien, Phileas Fogg jouait tranquillement au whist sur le pont arrière sans jamais s'émouvoir de la chaleur, tandis que Passepartout découvrait avec émerveillement les côtes d'Arabie et les lumières du port de Bombay.",
      ]
    ),
    makeChapter(
      'verne-ch-4',
      'Chapitre IV — La traversée des Indes',
      'chapitre-4.xhtml',
      [
        "À peine le train transindien eut-il quitté les plaines côtières que les voyageurs apprirent une nouvelle imprévue : la voie ferrée s'interrompait encore sur cinquante milles au milieu des forêts du Bundelkhand.",
        "Sans perdre une seconde en récriminations inutiles, Phileas Fogg loua un éléphant rapide nommé Kiouni ainsi qu'un guide parsi connaissant les raccourcis à travers la jungle. Cette étape improvisée permit non seulement de regagner Allahabad à temps, mais aussi de secourir la jeune princesse Aouda, qui rejoignit l'expédition jusqu'à Calcutta.",
        "Le soir venu, alors que les lanternes du train éclairaient la vallée du Gange, Passepartout réalisa que sous son flegme britannique, son maître cachait un cœur d'une générosité silencieuse.",
      ]
    ),
    makeChapter(
      'verne-ch-5',
      'Chapitre V — L’arrivée à Londres',
      'chapitre-5.xhtml',
      [
        "Après Hong Kong, Yokohama, la traversée hivernale des Rocheuses et un retour mouvementé sur l'Atlantique à bord d'un vapeur chauffé à plein régime, Phileas Fogg foula enfin le sol anglais avec quelques minutes de retard apparent sur l'heure fatidique.",
        "Retiré dans la maison silencieuse de Savile Row, il crut un instant avoir perdu sa fortune tout en ayant gagné l'affection sincère d'Aouda. Ce fut Passepartout, envoyé précipitamment chez le pasteur du quartier, qui découvrit le miracle du voyage vers l'est : en franchissant sans cesse les méridiens au-devant du soleil, ils avaient gagné une journée entière.",
        "À huit heures quarante-cinq précises, la porte du grand salon du Reform-Club s'ouvrit devant les parieurs médusés. Phileas Fogg s'avança d'un pas égal et déclara simplement : « Me voici, messieurs. »",
      ]
    ),
  ];

  const verneOutline: ReaderOutlineItem[] = [
    {
      id: 'verne-toc-1',
      title: 'Première partie — Le départ de Londres',
      level: 0,
      chapterIndex: 0,
      href: 'chapitre-1.xhtml',
    },
    {
      id: 'verne-toc-1-1',
      title: 'Chapitre I — Phileas Fogg et Passepartout',
      level: 1,
      chapterIndex: 0,
      href: 'chapitre-1.xhtml',
    },
    {
      id: 'verne-toc-1-2',
      title: 'Chapitre II — Le pari du Reform-Club',
      level: 1,
      chapterIndex: 1,
      href: 'chapitre-2.xhtml',
    },
    {
      id: 'verne-toc-2',
      title: 'Seconde partie — Vers l’Orient et le retour',
      level: 0,
      chapterIndex: 2,
      href: 'chapitre-3.xhtml',
    },
    {
      id: 'verne-toc-2-1',
      title: 'Chapitre III — De Suez à Bombay',
      level: 1,
      chapterIndex: 2,
      href: 'chapitre-3.xhtml',
    },
    {
      id: 'verne-toc-2-2',
      title: 'Chapitre IV — La traversée des Indes',
      level: 1,
      chapterIndex: 3,
      href: 'chapitre-4.xhtml',
    },
    {
      id: 'verne-toc-2-3',
      title: 'Chapitre V — L’arrivée à Londres',
      level: 1,
      chapterIndex: 4,
      href: 'chapitre-5.xhtml',
    },
  ];

  const book1: Book = {
    id: 'demo-verne-80j',
    title: 'Le Tour du monde en quatre-vingts jours',
    author: 'Jules Verne',
    format: 'epub',
    status: 'reading',
    isFavorite: true,
    shelfIds: [shelfClassiques.id, shelfVoyages.id],
    addedAt: isoAtLocalDayOffset(referenceDate, -14, 10, 15),
    lastOpenedAt: isoAtLocalDayOffset(referenceDate, 0, 14, 20),
    pageCount: verneChapters.length,
    currentPageIndex: 1,
    currentChapterIndex: 1,
    chapterProgressFraction: 0.7,
    coverDataUrl: COVER_VERNE,
    sha256: 'demo-sha256-verne-tour-du-monde-1872',
    isDemo: true,
    epubChapters: verneChapters,
    outline: verneOutline,
  };

  // Book 2 — EPUB, toRead, typographic fallback cover (no coverDataUrl)
  const maupassantChapters: EPUBChapter[] = [
    makeChapter(
      'maupassant-ch-1',
      'La Parure — L’invitation au ministère',
      'parure-1.xhtml',
      [
        "Mathilde Loisel vivait dans un appartement modeste de la rue des Martyrs en rêvant de tapisseries anciennes, de lustres dorés et de dîners raffinés. Chaque soir, devant la soupière fumante, elle songeait à une vie brillante que la fortune semblait lui avoir refusée.",
        "Un soir d'hiver, son mari rentra du ministère de l'Instruction publique avec une grande enveloppe à la main : ils étaient conviés à la réception officielle du ministre. Contre toute attente, la jeune femme posa le carton sur la table en soupirant, convaincue qu'elle n'avait rien de digne à porter pour paraître au milieu des salons.",
        "Pour effacer sa tristesse, Loisel offrit ses économies afin de faire confectionner une robe neuve, et suggéra d'emprunter un bijou à son amie d'enfance, madame Forestier, dont l'écrin renfermait une rivière de diamants éblouissante.",
      ]
    ),
    makeChapter(
      'maupassant-ch-2',
      'La Parure — Dix années de labeur',
      'parure-2.xhtml',
      [
        "La soirée fut un triomphe : Mathilde dansa jusqu'à quatre heures du matin, grisée par les compliments et la musique. Mais de retour dans la fraîcheur de leur chambre, un cri lui échappa devant le miroir : la rivière avait disparu de son cou.",
        "Après des recherches désespérées dans les rues glacées de Paris, le couple se résigna à acheter chez un joaillier du Palais-Royal un collier rigoureusement semblable, au prix de trente-six mille francs empruntés de toutes parts.",
        "Pendant dix longues années, ils connurent le travail sans relâche, les greniers exigus et les comptes au centime près, jusqu'au dimanche de printemps où une rencontre sur les Champs-Élysées leur révéla que la parure perdue n'était qu'une imitation de peu de valeur.",
      ]
    ),
    makeChapter(
      'maupassant-ch-3',
      'Boule de Suif — La diligence dans la neige',
      'boule-1.xhtml',
      [
        "Par une aube glaciale d'hiver normand, une diligence lourde quitta Rouen sous une neige épaisse qui assourdissait le pas des six chevaux. À l'intérieur s'entassaient dix voyageurs appartenant à toutes les strates de la société bourgeoise, marchande et populaire.",
        "Tandis que les heures s'étiraient sur les routes désertes entre les champs blancs, la faim fit peu à peu tomber les barrières de convenance. Seule une jeune femme prévoyante avait emporté un panier généreusement garni, qu'elle partagea sans hésiter avec ses compagnons de route.",
      ]
    ),
    makeChapter(
      'maupassant-ch-4',
      'Boule de Suif — Halte à Tôtes',
      'boule-2.xhtml',
      [
        "Arrivés à l'auberge de Tôtes, les voyageurs découvrirent que le départ était suspendu jusqu'à nouvel ordre. Dans la salle chauffée au bois, les conversations feutrées mirent à nu les petits égoïsmes et les calculs polis de chacun.",
        "Lorsque la voiture reprit finalement la route de Dieppe à travers la plaine enneigée, le silence glacé qui régna entre les banquettes dit mieux qu'un long discours combien la reconnaissance humaine peut être brève.",
      ]
    ),
  ];

  const maupassantOutline: ReaderOutlineItem[] = [
    { id: 'm-1', title: 'La Parure — L’invitation au ministère', level: 0, chapterIndex: 0, href: 'parure-1.xhtml' },
    { id: 'm-2', title: 'La Parure — Dix années de labeur', level: 1, chapterIndex: 1, href: 'parure-2.xhtml' },
    { id: 'm-3', title: 'Boule de Suif — La diligence dans la neige', level: 0, chapterIndex: 2, href: 'boule-1.xhtml' },
    { id: 'm-4', title: 'Boule de Suif — Halte à Tôtes', level: 1, chapterIndex: 3, href: 'boule-2.xhtml' },
  ];

  const book2: Book = {
    id: 'demo-maupassant-contes',
    title: 'Contes et Nouvelles (La Parure & Boule de Suif)',
    author: 'Guy de Maupassant',
    format: 'epub',
    status: 'toRead',
    isFavorite: false,
    shelfIds: [shelfClassiques.id],
    addedAt: isoAtLocalDayOffset(referenceDate, -10, 18, 5),
    lastOpenedAt: null,
    pageCount: maupassantChapters.length,
    currentPageIndex: 0,
    currentChapterIndex: 0,
    chapterProgressFraction: 0,
    // Intentionally omitted `coverDataUrl` so the UI demonstrates the typographic fallback cover
    sha256: 'demo-sha256-maupassant-contes-nouvelles',
    isDemo: true,
    epubChapters: maupassantChapters,
    outline: maupassantOutline,
  };

  // Book 3 — PDF, reading, 8 rich multi-page demo pages with 3 top-level TOC sections
  const laFontainePages: PDFDemoPage[] = [
    {
      pageIndex: 0,
      heading: 'FABLES CHOISIES — Livre I',
      paragraphs: [
        "Édition typographique de démonstration inspirée des éditions classiques du XVIIe siècle. Chaque page met en valeur la respiration des marges, l'équilibre des titres courants et la clarté de lecture en format PDF.",
        "Dans ce recueil de huit planches, le lecteur parcourt trois grands ensembles : les fables de prévoyance et d'esprit, les récits de persévérance, puis les apologues consacrés à la mesure et à la sagesse quotidienne.",
      ],
      footer: 'Jean de La Fontaine — Page 1 / 8',
    },
    {
      pageIndex: 1,
      heading: 'La Cigale et la Fourmi — Note d’édition',
      paragraphs: [
        "Première fable du recueil de 1668, cet apologue met en scène le contraste entre l'insouciance musicale des beaux jours et l'économie rigoureuse des greniers d'hiver.",
        "En quelques vers brefs et rythmés, La Fontaine esquisse un dialogue vif où ni l'insouciance ni l'avarice ne sortent entièrement indemnes du regard amusé du lecteur.",
      ],
      footer: 'Livre I — Page 2 / 8',
    },
    {
      pageIndex: 2,
      heading: 'Le Corbeau et le Renard — Étude de la flatterie',
      paragraphs: [
        "Perché sur la haute branche d'un chêne, l'oiseau noir tient en son bec un mets convoité. L'orateur rusé qui passe au pied de l'arbre n'emploie ni force ni menace : il choisit la louange mesurée qui flatte l'orgueil.",
        "La morale demeure intemporelle : tout compliment excessif mérite un instant d'examen avant d'ouvrir le bec et de laisser échapper ce que l'on possède déjà.",
      ],
      footer: 'Livre I — Page 3 / 8',
    },
    {
      pageIndex: 3,
      heading: 'Livre II — La persévérance et l’effort',
      paragraphs: [
        "Dans le deuxième ensemble du recueil, la patience et l'entraide l'emportent sur la vanité ou la force brute. Les personnages humbles rappellent que le temps finit toujours par récompenser la constance.",
        "La mise en page aérée permet de comparer facilement le récit allégorique et la sentence finale qui en dégage la portée universelle.",
      ],
      footer: 'Livre II — Page 4 / 8',
    },
    {
      pageIndex: 4,
      heading: 'Le Lion et le Rat — L’entraide imprévue',
      paragraphs: [
        "Un minuscule rongeur sorti d'entre les herbes se trouve un jour entre les pattes du roi des animaux, qui choisit la clémence plutôt que la colère. Quelques saisons plus tard, pris dans les mailles d'un filet, le grand fauve doit son salut à la patience opiniâtre des petites dents de son protégé.",
        "La patience et la longueur de temps accomplissent souvent ce que la rage et la puissance ne parviennent pas à briser.",
      ],
      footer: 'Livre II — Page 5 / 8',
    },
    {
      pageIndex: 5,
      heading: 'Le Lièvre et la Tortue — La mesure du chemin',
      paragraphs: [
        "Persuadé que son agilité lui garantit la victoire sans effort, le coureur le plus rapide s'attarde à brouter, à écouter le vent et à remettre son départ. Pendant ce temps, sa rivale avance pas à pas, sans dévier de son sillon.",
        "Rien ne sert de s'élancer avec éclat si l'on oublie de partir à point et de soutenir son allure jusqu'au terme fixé.",
      ],
      footer: 'Livre II — Page 6 / 8',
    },
    {
      pageIndex: 6,
      heading: 'Livre III — Sagesse et souplesse',
      paragraphs: [
        "Le troisième volet rassemble les apologues dédiés à l'équilibre face aux tempêtes. Entre raideur orgueilleuse et souplesse attentive, la nature offre des leçons silencieuses à qui sait l'observer.",
      ],
      footer: 'Livre III — Page 7 / 8',
    },
    {
      pageIndex: 7,
      heading: 'Le Chêne et le Roseau — Dernière planche',
      paragraphs: [
        "Fier de son tronc immense qui touche presque les nuages, le grand arbre plaint le frêle roseau courbé par la moindre brise au bord des eaux. Mais lorsque l'ouragan du nord s'abat sur la vallée, la tige souple plie sans rompre tandis que le géant inflexible est déraciné.",
        "Ainsi s'achève cette édition typographique des Fables choisies, composée pour une lecture sereine sur écran mobile.",
      ],
      footer: 'Jean de La Fontaine — Page 8 / 8',
    },
  ];

  const laFontaineOutline: ReaderOutlineItem[] = [
    { id: 'lf-sec-1', title: 'Livre I — Esprit et prévoyance', level: 0, pageIndex: 0 },
    { id: 'lf-sec-1-1', title: 'La Cigale et la Fourmi', level: 1, pageIndex: 1 },
    { id: 'lf-sec-1-2', title: 'Le Corbeau et le Renard', level: 1, pageIndex: 2 },
    { id: 'lf-sec-2', title: 'Livre II — Persévérance et entraide', level: 0, pageIndex: 3 },
    { id: 'lf-sec-2-1', title: 'Le Lion et le Rat', level: 1, pageIndex: 4 },
    { id: 'lf-sec-2-2', title: 'Le Lièvre et la Tortue', level: 1, pageIndex: 5 },
    { id: 'lf-sec-3', title: 'Livre III — Sagesse et souplesse', level: 0, pageIndex: 6 },
    { id: 'lf-sec-3-1', title: 'Le Chêne et le Roseau', level: 1, pageIndex: 7 },
  ];

  const book3: Book = {
    id: 'demo-lafontaine-fables',
    title: 'Fables choisies — Édition typographique',
    author: 'Jean de La Fontaine',
    format: 'pdf',
    status: 'reading',
    isFavorite: false,
    shelfIds: [shelfClassiques.id, shelfPoesie.id],
    addedAt: isoAtLocalDayOffset(referenceDate, -9, 11, 30),
    lastOpenedAt: isoAtLocalDayOffset(referenceDate, -1, 21, 10),
    pageCount: laFontainePages.length,
    currentPageIndex: 2,
    currentChapterIndex: 0,
    chapterProgressFraction: 0,
    coverDataUrl: COVER_LAFONTAINE,
    sha256: 'demo-sha256-lafontaine-fables-choisies',
    isDemo: true,
    outline: laFontaineOutline,
    pdfDemoPages: laFontainePages,
    pdfPageTexts: laFontainePages.map(
      (p) => `${p.heading ?? ''} ${p.paragraphs.join(' ')}`.trim()
    ),
  };

  // Book 4 — EPUB, finished, favorite, 100% progress
  const baudelaireChapters: EPUBChapter[] = [
    makeChapter(
      'baudelaire-ch-1',
      'I — Spleen et Idéal : L’envol et l’horizon',
      'section-1.xhtml',
      [
        "Au-dessus des vallées brumeuses et des toits d'ardoise, la poésie cherche un espace clair où les parfums, les couleurs et les sons se répondent en silence. Ce premier cahier rassemble des méditations sur l'élan artistique, la solitude du créateur et la beauté fragile des instants suspendus.",
        "Dans la lumière rasante du soir, les navires immobiles dans le port invitent au départ vers des contrées d'ordre et de calme, où chaque pensée retrouve son rythme profond.",
      ]
    ),
    makeChapter(
      'baudelaire-ch-2',
      'II — Tableaux parisiens : Crépuscules et fenêtres',
      'section-2.xhtml',
      [
        "Lorsque les réverbères s'allument le long des boulevards humides, la grande ville dévoile une mélancolie particulière. Le promeneur attentif recueille les silhouettes passantes, les fumées grises montant des cheminées et le murmure sourd des pavés au bord de la Seine.",
        "Chaque façade éclairée devient une page entrouverte sur les rêves discrets des habitants, entre mémoire ancienne et modernité naissante.",
      ]
    ),
    makeChapter(
      'baudelaire-ch-3',
      'III — Le Voyage : Vers l’inconnu',
      'section-3.xhtml',
      [
        "Pour l'enfant amoureux de cartes et d'estampes, l'univers s'étend à la mesure de son imagination. Au terme du recueil, le voyage intérieur prend le relais des escales géographiques, rappelant que le désir de découvrir demeure le plus fidèle compagnon du lecteur.",
        "Ainsi se referme ce choix de poèmes dans une lumière calme et recueillie.",
      ]
    ),
  ];

  const baudelaireOutline: ReaderOutlineItem[] = [
    { id: 'b-1', title: 'I — Spleen et Idéal', level: 0, chapterIndex: 0, href: 'section-1.xhtml' },
    { id: 'b-2', title: 'II — Tableaux parisiens', level: 0, chapterIndex: 1, href: 'section-2.xhtml' },
    { id: 'b-3', title: 'III — Le Voyage', level: 0, chapterIndex: 2, href: 'section-3.xhtml' },
  ];

  const book4: Book = {
    id: 'demo-baudelaire-fleurs',
    title: 'Les Fleurs du mal — Choix de poèmes',
    author: 'Charles Baudelaire',
    format: 'epub',
    status: 'finished',
    isFavorite: true,
    shelfIds: [shelfClassiques.id, shelfPoesie.id],
    addedAt: isoAtLocalDayOffset(referenceDate, -21, 9, 0),
    lastOpenedAt: isoAtLocalDayOffset(referenceDate, -2, 20, 45),
    pageCount: baudelaireChapters.length,
    currentPageIndex: baudelaireChapters.length - 1,
    currentChapterIndex: baudelaireChapters.length - 1,
    chapterProgressFraction: 1,
    coverDataUrl: COVER_BAUDELAIRE,
    sha256: 'demo-sha256-baudelaire-fleurs-du-mal',
    isDemo: true,
    epubChapters: baudelaireChapters,
    outline: baudelaireOutline,
  };

  // Bookmarks for Book 1 (EPUB) and Book 3 (PDF)
  const bookmarks: Bookmark[] = [
    {
      id: 'bm-verne-1',
      bookId: book1.id,
      createdAt: isoAtLocalDayOffset(referenceDate, -1, 19, 15),
      chapterIndex: 0,
      chapterTitle: 'Chapitre I — Phileas Fogg et Passepartout',
      progressFraction: 0.12,
      excerpt: "Au numéro 7 de Savile Row demeurait un gentleman aussi méthodique qu'énigmatique.",
    },
    {
      id: 'bm-verne-2',
      bookId: book1.id,
      createdAt: isoAtLocalDayOffset(referenceDate, 0, 14, 10),
      chapterIndex: 1,
      chapterTitle: 'Chapitre II — Le pari du Reform-Club',
      progressFraction: 0.34,
      excerpt: "Phileas Fogg soutint que l'imprévu n'existait pas pour qui combine les horaires.",
    },
    {
      id: 'bm-lafontaine-1',
      bookId: book3.id,
      createdAt: isoAtLocalDayOffset(referenceDate, -1, 21, 5),
      pageIndex: 2,
      progressFraction: 2 / 7,
      excerpt: 'Le Corbeau et le Renard — tout compliment excessif mérite un instant d’examen.',
    },
  ];

  // Reading sessions: 5 consecutive days including today
  // Today: 35 min (2100s)
  // This week (5 days): 35 + 35 + 30 + 30 + 30 = 160 min = 2 h 40 (9600s)
  const readingSessions: ReadingSession[] = [
    {
      id: 'sess-day-0-a',
      bookId: book1.id,
      startedAt: isoAtLocalDayOffset(referenceDate, 0, 9, 15),
      durationSeconds: 1200, // 20 min
    },
    {
      id: 'sess-day-0-b',
      bookId: book3.id,
      startedAt: isoAtLocalDayOffset(referenceDate, 0, 14, 0),
      durationSeconds: 900, // 15 min -> Today total = 35 min
    },
    {
      id: 'sess-day-1',
      bookId: book1.id,
      startedAt: isoAtLocalDayOffset(referenceDate, -1, 20, 30),
      durationSeconds: 2100, // 35 min
    },
    {
      id: 'sess-day-2',
      bookId: book4.id,
      startedAt: isoAtLocalDayOffset(referenceDate, -2, 20, 15),
      durationSeconds: 1800, // 30 min
    },
    {
      id: 'sess-day-3',
      bookId: book3.id,
      startedAt: isoAtLocalDayOffset(referenceDate, -3, 19, 0),
      durationSeconds: 1800, // 30 min
    },
    {
      id: 'sess-day-4',
      bookId: book1.id,
      startedAt: isoAtLocalDayOffset(referenceDate, -4, 18, 45),
      durationSeconds: 1800, // 30 min
    },
  ];

  // Initial 2 authorized web sources: BEQ & Gallica (BnF)
  const beqPreset = RECOMMENDED_FRENCH_SOURCES[0];
  const gallicaPreset = RECOMMENDED_FRENCH_SOURCES[2];
  const webSources: WebSource[] = [
    {
      id: 'source-beq',
      name: beqPreset.name,
      baseUrl: beqPreset.baseUrl,
      allowedHosts: [...beqPreset.allowedHosts],
      isEnabled: true,
    },
    {
      id: 'source-gallica',
      name: gallicaPreset.name,
      baseUrl: gallicaPreset.baseUrl,
      allowedHosts: [...gallicaPreset.allowedHosts],
      isEnabled: true,
    },
  ];

  return {
    books: [book1, book2, book3, book4],
    shelves: [shelfClassiques, shelfVoyages, shelfPoesie],
    bookmarks,
    readingSessions,
    webSources,
    isInternetArchiveEnabled: true,
    epubSettings: {
      theme: 'papier',
      fontFamily: 'serif',
      fontSizePoints: EPUB_TYPOGRAPHY_LIMITS.defaultFontSizePoints,
      lineSpacing: 'normal',
    },
    pdfSettings: {
      theme: 'papier',
      autoCropMargins: false,
      transitionStyle: 'slide',
    },
    brightness: 1.0,
  };
}

/**
 * Helper used to verify editorial palette references remain connected.
 */
export const DEMO_DEFAULT_BACKGROUND = EDITORIAL_PALETTE.papier;
