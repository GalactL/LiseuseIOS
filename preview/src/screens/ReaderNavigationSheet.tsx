import React, { useEffect, useState } from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { SFSymbol } from '../ios/SFSymbol';
import { useEffectiveReducedGlass } from '../store/useLiseuseStore';
import type { ReadingThemeTokens } from '../tokens/editorialTokens';
import {
  GLASS_RADII,
  READER_GLASS_THEMES,
  getReaderGlassStyle,
  type ReaderGlassTokens,
} from '../tokens/liquidGlassTokens';
import type { BookFormat, Bookmark, ReaderOutlineItem } from '../types/models';
import { formatFrenchShortDate } from '../utils/bookSearch';

export type ReaderNavigationTab = 'outline' | 'bookmarks';

export interface ReaderNavigationSheetProps {
  isOpen: boolean;
  onClose: () => void;
  initialTab?: ReaderNavigationTab;
  theme: ReadingThemeTokens;
  bookFormat: BookFormat;
  outlineItems: readonly ReaderOutlineItem[];
  bookmarks: readonly Bookmark[];
  currentChapterIndex?: number;
  currentPageIndex?: number;
  onSelectOutline: (item: ReaderOutlineItem) => void;
  onSelectBookmark: (bookmark: Bookmark) => void;
  onDeleteBookmark: (bookmarkId: string) => void;
}

/**
 * Exact 1:1 replica of `ReaderNavigationSheet.swift`:
 * Segmented Sommaire | Marque-pages (N), hierarchical indented TOC with active gold dot
 * and trailing p. X, and bookmarks list with italic excerpt, date, and delete button.
 */
export function ReaderNavigationSheet({
  isOpen,
  onClose,
  initialTab = 'outline',
  theme,
  bookFormat,
  outlineItems,
  bookmarks,
  currentChapterIndex,
  currentPageIndex,
  onSelectOutline,
  onSelectBookmark,
  onDeleteBookmark,
}: ReaderNavigationSheetProps): React.ReactElement | null {
  const [selectedTab, setSelectedTab] = useState<ReaderNavigationTab>(initialTab);
  const reducedGlass = useEffectiveReducedGlass();
  const readerGlass = READER_GLASS_THEMES[theme.id];

  useEffect(() => {
    if (isOpen) {
      setSelectedTab(initialTab);
    }
  }, [isOpen, initialTab]);

  if (!isOpen) return null;

  const activeOutlineId = (() => {
    if (outlineItems.length === 0) return null;
    if (bookFormat === 'pdf' && currentPageIndex !== undefined) {
      let bestId: string | null = null;
      let bestPage = -1;
      for (const item of outlineItems) {
        if (
          item.pageIndex !== undefined &&
          item.pageIndex <= currentPageIndex &&
          item.pageIndex >= bestPage
        ) {
          bestPage = item.pageIndex;
          bestId = item.id;
        }
      }
      return bestId;
    }
    if (bookFormat === 'epub' && currentChapterIndex !== undefined) {
      return outlineItems.find((item) => item.chapterIndex === currentChapterIndex)?.id ?? null;
    }
    return null;
  })();

  const activeRowBg = readerGlass.isDark
    ? 'rgba(10, 132, 255, 0.14)'
    : 'rgba(0, 122, 255, 0.08)';

  const bookmarksLabel =
    bookmarks.length === 0 ? 'Marque-pages' : `Marque-pages (${bookmarks.length})`;

  return (
    <IOSBottomSheet isOpen={isOpen} onClose={onClose} title="Navigation" theme={theme}>
      <div
        style={
          {
            display: 'flex',
            flexDirection: 'column',
            flex: 1,
            minHeight: 0,
            '--lg-focus-ring': readerGlass.accentText,
            '--lg-reader-fallback': readerGlass.reducedTransparencyBg,
            '--lg-reader-fallback-border': readerGlass.hairline,
          } as React.CSSProperties
        }
      >
        {/* Segmented Control */}
        <div
          style={{
            padding: '10px 16px 12px',
            borderBottom: `1px solid ${readerGlass.hairline}`,
            flexShrink: 0,
          }}
        >
          <div
            role="tablist"
            aria-label="Section de navigation"
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr',
              padding: 3,
              borderRadius: GLASS_RADII.segmentedTrack,
              backgroundColor: readerGlass.segmentedTrackBg,
            }}
          >
            {(
              [
                { id: 'outline', label: 'Sommaire' },
                { id: 'bookmarks', label: bookmarksLabel },
              ] as const
            ).map((tab) => {
              const active = selectedTab === tab.id;
              return (
                <button
                  key={tab.id}
                  type="button"
                  role="tab"
                  className="lg-pressable"
                  aria-selected={active}
                  onClick={() => setSelectedTab(tab.id)}
                  style={{
                    minHeight: 32,
                    borderRadius: 9,
                    border: 'none',
                    backgroundColor: active ? readerGlass.cardBg : 'transparent',
                    color: active ? readerGlass.accentText : readerGlass.textSecondary,
                    fontSize: 13.5,
                    fontWeight: active ? 600 : 500,
                    boxShadow: active
                      ? `${readerGlass.insetHighlight}, 0 1px 4px rgba(0, 0, 0, ${
                          readerGlass.isDark ? '0.32' : '0.10'
                        })`
                      : 'none',
                    cursor: 'pointer',
                  }}
                >
                  {tab.label}
                </button>
              );
            })}
          </div>
        </div>

        {/* Content */}
        {selectedTab === 'outline' ? (
          outlineItems.length === 0 ? (
            <EmptyCard
              readerGlass={readerGlass}
              reducedGlass={reducedGlass}
              icon="list.bullet.indent"
              title="Aucun sommaire disponible"
              description="Ce livre ne contient pas de table des matières intégrée."
            />
          ) : (
            <div style={{ padding: '6px 0 24px' }}>
              {outlineItems.map((item) => {
                const isActive = item.id === activeOutlineId;
                const indent = Math.min(item.level, 5) * 16;
                return (
                  <div key={item.id}>
                    <button
                      type="button"
                      onClick={() => {
                        onSelectOutline(item);
                        onClose();
                      }}
                      style={{
                        width: '100%',
                        minHeight: 44,
                        paddingTop: 10,
                        paddingBottom: 10,
                        paddingLeft: 16 + indent,
                        paddingRight: 16,
                        border: 'none',
                        backgroundColor: isActive ? activeRowBg : 'transparent',
                        display: 'flex',
                        alignItems: 'baseline',
                        gap: 10,
                        textAlign: 'left',
                        cursor: 'pointer',
                      }}
                    >
                      {isActive && (
                        <span
                          aria-hidden="true"
                          style={{
                            width: 6,
                            height: 6,
                            borderRadius: '50%',
                            backgroundColor: readerGlass.bookmarkAccent,
                            flexShrink: 0,
                            alignSelf: 'center',
                          }}
                        />
                      )}
                      <span
                        style={{
                          flex: 1,
                          fontFamily:
                            item.level === 0 ? 'var(--font-ios-serif)' : 'var(--font-ios-sans)',
                          fontSize: item.level === 0 ? 15 : 14,
                          fontWeight: item.level === 0 || isActive ? 600 : 400,
                          color: isActive
                            ? readerGlass.textPrimary
                            : item.level === 0
                              ? readerGlass.textPrimary
                              : readerGlass.textSecondary,
                          lineHeight: 1.35,
                        }}
                      >
                        {item.title}
                      </span>
                      {bookFormat === 'pdf' && item.pageIndex !== undefined && (
                        <span
                          style={{
                            fontSize: 12,
                            fontVariantNumeric: 'tabular-nums',
                            color: isActive ? readerGlass.textPrimary : readerGlass.textSecondary,
                            flexShrink: 0,
                          }}
                        >
                          p. {item.pageIndex + 1}
                        </span>
                      )}
                    </button>
                    <div
                      style={{
                        height: 1,
                        backgroundColor: readerGlass.hairline,
                        marginLeft: 16 + indent,
                      }}
                    />
                  </div>
                );
              })}
            </div>
          )
        ) : bookmarks.length === 0 ? (
          <EmptyCard
            readerGlass={readerGlass}
            reducedGlass={reducedGlass}
            icon="bookmark"
            title="Aucun marque-page"
            description="Touchez l'icône marque-page dans la barre supérieure pour enregistrer un passage."
          />
        ) : (
          <div style={{ padding: '12px 16px 28px', display: 'flex', flexDirection: 'column', gap: 10 }}>
            {bookmarks.map((bm) => {
              const pct = Math.min(Math.max(Math.round(bm.progressFraction * 100), 0), 100);
              const locationText =
                bookFormat === 'pdf'
                  ? `Page ${(bm.pageIndex ?? 0) + 1}`
                  : bm.chapterTitle
                    ? `Chapitre ${(bm.chapterIndex ?? 0) + 1} · ${bm.chapterTitle}`
                    : `Chapitre ${(bm.chapterIndex ?? 0) + 1}`;

              return (
                <div
                  key={bm.id}
                  className="lg-glass-reader"
                  style={{
                    borderRadius: 16,
                    ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
                    padding: '12px 12px 12px 14px',
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: 10,
                  }}
                >
                  <button
                    type="button"
                    onClick={() => {
                      onSelectBookmark(bm);
                      onClose();
                    }}
                    style={{
                      flex: 1,
                      minWidth: 0,
                      border: 'none',
                      background: 'transparent',
                      padding: 0,
                      textAlign: 'left',
                      cursor: 'pointer',
                      display: 'flex',
                      flexDirection: 'column',
                      gap: 5,
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                      <SFSymbol name="bookmark.fill" size={13} color={readerGlass.bookmarkAccent} />
                      <span
                        style={{
                          fontSize: 12.5,
                          fontWeight: 600,
                          color: readerGlass.textPrimary,
                          whiteSpace: 'nowrap',
                          overflow: 'hidden',
                          textOverflow: 'ellipsis',
                        }}
                      >
                        {locationText}
                      </span>
                      <span
                        style={{
                          fontSize: 11.5,
                          color: readerGlass.textSecondary,
                          fontVariantNumeric: 'tabular-nums',
                          flexShrink: 0,
                        }}
                      >
                        · {pct} %
                      </span>
                    </div>

                    {bm.excerpt && (
                      <div
                        style={{
                          fontFamily: 'var(--font-ios-serif)',
                          fontStyle: 'italic',
                          fontSize: 13.5,
                          lineHeight: 1.4,
                          color: readerGlass.textPrimary,
                          display: '-webkit-box',
                          WebkitLineClamp: 2,
                          WebkitBoxOrient: 'vertical',
                          overflow: 'hidden',
                        }}
                      >
                        « {bm.excerpt} »
                      </div>
                    )}

                    <div style={{ fontSize: 11.5, color: readerGlass.textSecondary }}>
                      {formatFrenchShortDate(bm.createdAt)}
                    </div>
                  </button>

                  <button
                    type="button"
                    className="lg-pressable"
                    aria-label="Supprimer ce marque-page"
                    onClick={() => onDeleteBookmark(bm.id)}
                    style={{
                      width: 34,
                      height: 34,
                      borderRadius: GLASS_RADII.circleBtn,
                      border: 'none',
                      backgroundColor: 'transparent',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      cursor: 'pointer',
                      flexShrink: 0,
                    }}
                  >
                    <SFSymbol name="trash" size={15} color={readerGlass.destructive} />
                  </button>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </IOSBottomSheet>
  );
}

function EmptyCard({
  readerGlass,
  reducedGlass,
  icon,
  title,
  description,
}: {
  readerGlass: ReaderGlassTokens;
  reducedGlass: boolean;
  icon: 'list.bullet.indent' | 'bookmark';
  title: string;
  description: string;
}) {
  return (
    <div style={{ padding: '32px 20px', display: 'flex', justifyContent: 'center' }}>
      <div
        className="lg-glass-reader"
        style={{
          width: '100%',
          borderRadius: GLASS_RADII.sectionCard,
          ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
          padding: '24px 18px',
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          textAlign: 'center',
          gap: 8,
        }}
      >
        <SFSymbol name={icon} size={28} color={readerGlass.textSecondary} />
        <div
          style={{
            fontFamily: 'var(--font-ios-serif)',
            fontSize: 16.5,
            fontWeight: 500,
            color: readerGlass.textPrimary,
          }}
        >
          {title}
        </div>
        <div style={{ fontSize: 13.5, lineHeight: 1.45, color: readerGlass.textSecondary }}>
          {description}
        </div>
      </div>
    </div>
  );
}
