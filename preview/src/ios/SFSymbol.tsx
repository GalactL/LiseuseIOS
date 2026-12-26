import React from 'react';

export type SFSymbolName =
  | 'books.vertical'
  | 'globe'
  | 'chart.bar'
  | 'gearshape'
  | 'folder'
  | 'list.bullet'
  | 'square.grid.2x2'
  | 'plus'
  | 'star'
  | 'star.fill'
  | 'star.slash'
  | 'ellipsis'
  | 'book'
  | 'pencil'
  | 'bookmark'
  | 'bookmark.fill'
  | 'trash'
  | 'chevron.backward'
  | 'chevron.forward'
  | 'chevron.right'
  | 'magnifyingglass'
  | 'textformat.size'
  | 'crop'
  | 'sun.max'
  | 'sun.max.fill'
  | 'moon'
  | 'calendar'
  | 'flame'
  | 'lock.fill'
  | 'lock.shield'
  | 'safari'
  | 'hand.raised'
  | 'hand.raised.fill'
  | 'eye.slash'
  | 'arrow.clockwise'
  | 'xmark'
  | 'xmark.circle.fill'
  | 'checkmark'
  | 'checkmark.circle.fill'
  | 'exclamationmark.triangle.fill'
  | 'line.3.horizontal.decrease.circle'
  | 'list.bullet.indent';

export interface SFSymbolProps {
  name: SFSymbolName;
  size?: number;
  color?: string;
  strokeWidth?: number;
  className?: string;
  style?: React.CSSProperties;
}

/**
 * Clean, thin-stroke SVG primitives faithfully matching every SF Symbol used in Liseuse on iOS 18.
 */
export function SFSymbol({
  name,
  size = 18,
  color = 'currentColor',
  strokeWidth = 1.75,
  className,
  style,
}: SFSymbolProps): React.ReactElement {
  const common = {
    width: size,
    height: size,
    viewBox: '0 0 24 24',
    fill: 'none',
    stroke: color,
    strokeWidth,
    strokeLinecap: 'round' as const,
    strokeLinejoin: 'round' as const,
    'aria-hidden': true as const,
    focusable: false,
    className,
    style: { display: 'inline-block', flexShrink: 0, ...style },
  };

  switch (name) {
    case 'books.vertical':
      return (
        <svg {...common}>
          <rect x="3.5" y="4" width="4" height="16" rx="1" />
          <rect x="9.5" y="5.5" width="4" height="14.5" rx="1" />
          <path d="M15.2 6.2l3.8-0.9 2.2 14.2-3.8 0.9z" />
          <line x1="3.5" y1="8" x2="7.5" y2="8" />
          <line x1="9.5" y1="9.5" x2="13.5" y2="9.5" />
        </svg>
      );

    case 'globe':
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="9" />
          <ellipse cx="12" cy="12" rx="4" ry="9" />
          <line x1="3.4" y1="9" x2="20.6" y2="9" />
          <line x1="3.4" y1="15" x2="20.6" y2="15" />
        </svg>
      );

    case 'chart.bar':
      return (
        <svg {...common}>
          <rect x="3.5" y="12.5" width="4" height="7.5" rx="1" />
          <rect x="10" y="8" width="4" height="12" rx="1" />
          <rect x="16.5" y="4" width="4" height="16" rx="1" />
        </svg>
      );

    case 'gearshape':
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="3.2" />
          <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a1.9 1.9 0 1 1-2.69 2.69l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a1.9 1.9 0 0 1-3.8 0v-.09A1.65 1.65 0 0 0 9.4 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a1.9 1.9 0 1 1-2.69-2.69l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3.6a1.9 1.9 0 0 1 0-3.8h.09A1.65 1.65 0 0 0 5.2 9.4a1.65 1.65 0 0 0-.33-1.82l-.06-.06a1.9 1.9 0 1 1 2.69-2.69l.06.06a1.65 1.65 0 0 0 1.82.33H9.4a1.65 1.65 0 0 0 1-1.51V3.6a1.9 1.9 0 0 1 3.8 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a1.9 1.9 0 1 1 2.69 2.69l-.06.06a1.65 1.65 0 0 0-.33 1.82V9.4a1.65 1.65 0 0 0 1.51 1H21a1.9 1.9 0 0 1 0 3.8h-.09a1.65 1.65 0 0 0-1.51 1z" />
        </svg>
      );

    case 'folder':
      return (
        <svg {...common}>
          <path d="M3 7.5A2 2 0 0 1 5 5.5h4.2l1.8 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-10z" />
        </svg>
      );

    case 'list.bullet':
      return (
        <svg {...common}>
          <circle cx="4.5" cy="7" r="1.1" fill={color} stroke="none" />
          <circle cx="4.5" cy="12" r="1.1" fill={color} stroke="none" />
          <circle cx="4.5" cy="17" r="1.1" fill={color} stroke="none" />
          <line x1="8.5" y1="7" x2="20" y2="7" />
          <line x1="8.5" y1="12" x2="20" y2="12" />
          <line x1="8.5" y1="17" x2="20" y2="17" />
        </svg>
      );

    case 'list.bullet.indent':
      return (
        <svg {...common}>
          <circle cx="4.5" cy="6.5" r="1.1" fill={color} stroke="none" />
          <line x1="8.5" y1="6.5" x2="20" y2="6.5" />
          <circle cx="8" cy="12" r="1.1" fill={color} stroke="none" />
          <line x1="12" y1="12" x2="20" y2="12" />
          <circle cx="8" cy="17.5" r="1.1" fill={color} stroke="none" />
          <line x1="12" y1="17.5" x2="20" y2="17.5" />
        </svg>
      );

    case 'square.grid.2x2':
      return (
        <svg {...common}>
          <rect x="4" y="4" width="6.5" height="6.5" rx="1.5" />
          <rect x="13.5" y="4" width="6.5" height="6.5" rx="1.5" />
          <rect x="4" y="13.5" width="6.5" height="6.5" rx="1.5" />
          <rect x="13.5" y="13.5" width="6.5" height="6.5" rx="1.5" />
        </svg>
      );

    case 'plus':
      return (
        <svg {...common}>
          <line x1="12" y1="5" x2="12" y2="19" />
          <line x1="5" y1="12" x2="19" y2="12" />
        </svg>
      );

    case 'star':
      return (
        <svg {...common}>
          <polygon points="12 3.2 14.7 8.7 20.8 9.6 16.4 13.8 17.4 19.9 12 17 6.6 19.9 7.6 13.8 3.2 9.6 9.3 8.7 12 3.2" />
        </svg>
      );

    case 'star.fill':
      return (
        <svg {...common}>
          <polygon
            points="12 3.2 14.7 8.7 20.8 9.6 16.4 13.8 17.4 19.9 12 17 6.6 19.9 7.6 13.8 3.2 9.6 9.3 8.7 12 3.2"
            fill={color}
          />
        </svg>
      );

    case 'star.slash':
      return (
        <svg {...common}>
          <path d="M12 3.2l2.7 5.5 6.1.9-3.6 3.5" />
          <path d="M16.9 17.2l.5 2.7L12 17l-5.4 2.9 1-6.1L3.2 9.6l4.6-.7" />
          <line x1="3.5" y1="3.5" x2="20.5" y2="20.5" />
        </svg>
      );

    case 'ellipsis':
      return (
        <svg {...common}>
          <circle cx="6" cy="12" r="1.5" fill={color} stroke="none" />
          <circle cx="12" cy="12" r="1.5" fill={color} stroke="none" />
          <circle cx="18" cy="12" r="1.5" fill={color} stroke="none" />
        </svg>
      );

    case 'book':
      return (
        <svg {...common}>
          <path d="M4.5 5.5A2.5 2.5 0 0 1 7 3h12.5v16H7a2.5 2.5 0 0 0-2.5 2.5v-16z" />
          <path d="M4.5 19.5A2.5 2.5 0 0 1 7 17h12.5" />
        </svg>
      );

    case 'pencil':
      return (
        <svg {...common}>
          <path d="M16.5 4.2l3.3 3.3L8.3 19l-4.3 1 1-4.3L16.5 4.2z" />
        </svg>
      );

    case 'bookmark':
      return (
        <svg {...common}>
          <path d="M6.5 4.5A1.5 1.5 0 0 1 8 3h8a1.5 1.5 0 0 1 1.5 1.5V21l-5.5-3.8L6.5 21V4.5z" />
        </svg>
      );

    case 'bookmark.fill':
      return (
        <svg {...common}>
          <path
            d="M6.5 4.5A1.5 1.5 0 0 1 8 3h8a1.5 1.5 0 0 1 1.5 1.5V21l-5.5-3.8L6.5 21V4.5z"
            fill={color}
          />
        </svg>
      );

    case 'trash':
      return (
        <svg {...common}>
          <polyline points="4 7 20 7" />
          <path d="M9 7V4.8A1.3 1.3 0 0 1 10.3 3.5h3.4A1.3 1.3 0 0 1 15 4.8V7" />
          <path d="M6.5 7l1 12.5A1.5 1.5 0 0 0 9 21h6a1.5 1.5 0 0 0 1.5-1.5L17.5 7" />
          <line x1="10" y1="11" x2="10" y2="17" />
          <line x1="14" y1="11" x2="14" y2="17" />
        </svg>
      );

    case 'chevron.backward':
      return (
        <svg {...common}>
          <polyline points="15 5 8 12 15 19" />
        </svg>
      );

    case 'chevron.forward':
    case 'chevron.right':
      return (
        <svg {...common}>
          <polyline points="9 5 16 12 9 19" />
        </svg>
      );

    case 'magnifyingglass':
      return (
        <svg {...common}>
          <circle cx="10.8" cy="10.8" r="6.8" />
          <line x1="15.8" y1="15.8" x2="20.5" y2="20.5" />
        </svg>
      );

    case 'textformat.size':
      return (
        <svg {...common}>
          <path d="M3.5 18l3.2-8.5L9.9 18" />
          <line x1="4.7" y1="15" x2="8.7" y2="15" />
          <path d="M12.2 18l4.2-12 4.2 12" />
          <line x1="13.8" y1="14" x2="19" y2="14" />
        </svg>
      );

    case 'crop':
      return (
        <svg {...common}>
          <path d="M7 3v14h14" />
          <path d="M3 7h14v14" />
        </svg>
      );

    case 'sun.max':
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="4.2" />
          <line x1="12" y1="2.8" x2="12" y2="5" />
          <line x1="12" y1="19" x2="12" y2="21.2" />
          <line x1="2.8" y1="12" x2="5" y2="12" />
          <line x1="19" y1="12" x2="21.2" y2="12" />
          <line x1="5.5" y1="5.5" x2="7.1" y2="7.1" />
          <line x1="16.9" y1="16.9" x2="18.5" y2="18.5" />
          <line x1="18.5" y1="5.5" x2="16.9" y2="7.1" />
          <line x1="7.1" y1="16.9" x2="5.5" y2="18.5" />
        </svg>
      );

    case 'sun.max.fill':
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="4.2" fill={color} />
          <line x1="12" y1="2.8" x2="12" y2="5" />
          <line x1="12" y1="19" x2="12" y2="21.2" />
          <line x1="2.8" y1="12" x2="5" y2="12" />
          <line x1="19" y1="12" x2="21.2" y2="12" />
          <line x1="5.5" y1="5.5" x2="7.1" y2="7.1" />
          <line x1="16.9" y1="16.9" x2="18.5" y2="18.5" />
          <line x1="18.5" y1="5.5" x2="16.9" y2="7.1" />
          <line x1="7.1" y1="16.9" x2="5.5" y2="18.5" />
        </svg>
      );

    case 'moon':
      return (
        <svg {...common}>
          <path d="M20.2 14.4A8.5 8.5 0 0 1 9.6 3.8a8.5 8.5 0 1 0 10.6 10.6z" />
        </svg>
      );

    case 'calendar':
      return (
        <svg {...common}>
          <rect x="3.5" y="5" width="17" height="15.5" rx="2.2" />
          <line x1="3.5" y1="9.8" x2="20.5" y2="9.8" />
          <line x1="8" y1="3" x2="8" y2="6.5" />
          <line x1="16" y1="3" x2="16" y2="6.5" />
        </svg>
      );

    case 'flame':
      return (
        <svg {...common}>
          <path d="M12.5 3c.5 3.6-2.4 5.2-2.4 7.7 0 1.4 1 2.4 2.2 2.4 1.5 0 2.4-1.3 2.3-3.1 2.2 1.7 3.4 4.1 3.4 6.4A6 6 0 0 1 6 16.4c0-3.5 2.4-6.4 6.5-13.4z" />
        </svg>
      );

    case 'lock.fill':
      return (
        <svg {...common}>
          <path d="M8 10.5V7.5a4 4 0 0 1 8 0v3" />
          <rect x="5.5" y="10.5" width="13" height="10" rx="2.2" fill={color} />
        </svg>
      );

    case 'lock.shield':
      return (
        <svg {...common}>
          <path d="M12 3l7.5 3v5.8c0 4.6-3.1 8-7.5 9.4-4.4-1.4-7.5-4.8-7.5-9.4V6L12 3z" />
          <rect x="9.3" y="11.2" width="5.4" height="4.4" rx="1" />
          <path d="M10.4 11.2V9.8a1.6 1.6 0 0 1 3.2 0v1.4" />
        </svg>
      );

    case 'safari':
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="9" />
          <polygon points="15.8 8.2 13.4 13.4 8.2 15.8 10.6 10.6 15.8 8.2" />
        </svg>
      );

    case 'hand.raised':
      return (
        <svg {...common}>
          <path d="M8 12V6.2a1.2 1.2 0 1 1 2.4 0V11" />
          <path d="M10.4 11V4.8a1.2 1.2 0 1 1 2.4 0V11" />
          <path d="M12.8 11V5.6a1.2 1.2 0 1 1 2.4 0V11" />
          <path d="M15.2 11V8a1.2 1.2 0 1 1 2.4 0v6.2a6 6 0 0 1-6 6H10a4.8 4.8 0 0 1-4.2-2.6l-1.9-3.6a1.2 1.2 0 0 1 2.1-1.2L8 14.5V12z" />
        </svg>
      );

    case 'hand.raised.fill':
      return (
        <svg {...common}>
          <path
            d="M8 12V6.2a1.2 1.2 0 1 1 2.4 0V11V4.8a1.2 1.2 0 1 1 2.4 0V11V5.6a1.2 1.2 0 1 1 2.4 0V11V8a1.2 1.2 0 1 1 2.4 0v6.2a6 6 0 0 1-6 6H10a4.8 4.8 0 0 1-4.2-2.6l-1.9-3.6a1.2 1.2 0 0 1 2.1-1.2L8 14.5V12z"
            fill={color}
          />
        </svg>
      );

    case 'eye.slash':
      return (
        <svg {...common}>
          <path d="M3 12s3.6-6 9-6c1.9 0 3.6.7 5 1.7" />
          <path d="M21 12s-3.6 6-9 6c-2 0-3.8-.8-5.3-1.9" />
          <circle cx="12" cy="12" r="2.4" />
          <line x1="3.5" y1="3.5" x2="20.5" y2="20.5" />
        </svg>
      );

    case 'arrow.clockwise':
      return (
        <svg {...common}>
          <path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3L19.5 9" />
          <polyline points="19.5 4.5 19.5 9 15 9" />
        </svg>
      );

    case 'xmark':
      return (
        <svg {...common}>
          <line x1="6" y1="6" x2="18" y2="18" />
          <line x1="18" y1="6" x2="6" y2="18" />
        </svg>
      );

    case 'xmark.circle.fill':
      return (
        <svg {...common} stroke="none">
          <circle cx="12" cy="12" r="9.5" fill={color} />
          <line x1="8.8" y1="8.8" x2="15.2" y2="15.2" stroke="#FFFFFF" strokeWidth="2" strokeLinecap="round" />
          <line x1="15.2" y1="8.8" x2="8.8" y2="15.2" stroke="#FFFFFF" strokeWidth="2" strokeLinecap="round" />
        </svg>
      );

    case 'checkmark':
      return (
        <svg {...common}>
          <polyline points="4.8 12.6 9.8 17.5 19.2 6.8" />
        </svg>
      );

    case 'checkmark.circle.fill':
      return (
        <svg {...common} stroke="none">
          <circle cx="12" cy="12" r="9.5" fill={color} />
          <polyline
            points="7.8 12.4 10.7 15.3 16.4 9"
            fill="none"
            stroke="#FFFFFF"
            strokeWidth="2"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
      );

    case 'exclamationmark.triangle.fill':
      return (
        <svg {...common} stroke="none">
          <path
            d="M10.4 4.2a1.8 1.8 0 0 1 3.2 0l8 14.3A1.8 1.8 0 0 1 20 21H4a1.8 1.8 0 0 1-1.6-2.5l8-14.3z"
            fill={color}
          />
          <line x1="12" y1="9.2" x2="12" y2="14" stroke="#FFFFFF" strokeWidth="2" strokeLinecap="round" />
          <circle cx="12" cy="17.2" r="1.15" fill="#FFFFFF" />
        </svg>
      );

    case 'line.3.horizontal.decrease.circle':
      return (
        <svg {...common}>
          <circle cx="12" cy="12" r="9" />
          <line x1="7.5" y1="9.2" x2="16.5" y2="9.2" />
          <line x1="9.2" y1="12.2" x2="14.8" y2="12.2" />
          <line x1="10.8" y1="15.2" x2="13.2" y2="15.2" />
        </svg>
      );
  }
}
