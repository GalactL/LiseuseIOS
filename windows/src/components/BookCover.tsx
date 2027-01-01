import React, { useEffect } from 'react';
import { CloudDownload, Loader2, Star } from 'lucide-react';
import { useLiseuseStore } from '../lib/useLiseuseStore';
import type { BookView } from '../lib/types';

interface BookCoverProps {
  book: BookView;
  compact?: boolean;
  onClick?: () => void;
  ariaLabel?: string;
}

export const BookCover: React.FC<BookCoverProps> = ({
  book,
  compact = false,
  onClick,
  ariaLabel,
}) => {
  const { thumbnails, ensureThumbnail, downloadingBookIds } = useLiseuseStore();
  const thumb = thumbnails[book.id];
  const isDownloading = Boolean(downloadingBookIds[book.id]);

  useEffect(() => {
    if (book.hasThumbnail && !(book.id in thumbnails)) {
      void ensureThumbnail(book.id);
    }
  }, [book.hasThumbnail, book.id, ensureThumbnail, thumbnails]);

  const content = (
    <>
      {thumb ? (
        <img src={thumb} alt={`Couverture de ${book.title}`} />
      ) : (
        <div className="book-cover-fallback">
          <div style={{ paddingTop: compact ? 18 : 26 }}>
            <div
              className="book-cover-fallback-title"
              style={compact ? { fontSize: 12.5 } : undefined}
            >
              {book.title}
            </div>
          </div>
          {book.author && (
            <div className="book-cover-fallback-author">{book.author}</div>
          )}
        </div>
      )}

      <span className="cover-badge-top-left">{book.format.toUpperCase()}</span>

      <span className="cover-badge-top-right">
        {book.isFavorite && (
          <span
            aria-label="Favori"
            title="Favori"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: 24,
              height: 24,
              borderRadius: '999px',
              background: 'var(--cover-badge-bg)',
            }}
          >
            <Star
              size={13}
              fill="var(--favorite-star)"
              stroke="var(--favorite-star-stroke)"
            />
          </span>
        )}
        {(book.isEvicted || !book.hasLocalFile) && (
          <span
            className="cover-cloud-badge"
            data-testid={`cloud-badge-${book.id}`}
            title="Disponible dans le cloud (téléchargement à la demande)"
            aria-label="Disponible dans le cloud"
          >
            {isDownloading ? (
              <Loader2 size={12} className="spin-icon" />
            ) : (
              <CloudDownload size={12} />
            )}
            {!compact && <span>Cloud</span>}
          </span>
        )}
      </span>
    </>
  );

  if (onClick) {
    return (
      <button
        type="button"
        className="book-cover-frame"
        onClick={onClick}
        aria-label={ariaLabel ?? `Ouvrir ${book.title}`}
      >
        {content}
      </button>
    );
  }

  return <div className="book-cover-frame">{content}</div>;
};
