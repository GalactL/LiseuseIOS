import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  CheckSquare,
  CloudDownload,
  Edit3,
  FolderPlus,
  HardDrive,
  MoreHorizontal,
  Plus,
  Search,
  Star,
  Trash2,
  Upload,
  X,
} from 'lucide-react';
import {
  computeBookProgressPercent,
  computeContinueReadingBook,
  filterAndSortBooks,
  formatFileSizeFr,
  statusLabelFr,
} from '../lib/libraryHelpers';
import { useDialogFocusTrap } from '../lib/useDialogFocusTrap';
import { useLiseuseStore } from '../lib/useLiseuseStore';
import type {
  BookView,
  LibrarySortOption,
  LibraryStatusFilter,
  ReadingStatus,
} from '../lib/types';
import { BookCover } from './BookCover';

const STATUS_FILTERS: { id: LibraryStatusFilter; label: string }[] = [
  { id: 'all', label: 'Tous' },
  { id: 'favorites', label: 'Favoris' },
  { id: 'toRead', label: 'À lire' },
  { id: 'reading', label: 'En cours' },
  { id: 'paused', label: 'En pause' },
  { id: 'finished', label: 'Terminé' },
];

const ALL_STATUSES: ReadingStatus[] = ['toRead', 'reading', 'paused', 'finished'];

export const LibraryTab: React.FC = () => {
  const {
    books,
    shelves,
    syncStatus,
    downloadingBookIds,
    pendingDuplicate,
    openBook,
    importFiles,
    confirmDuplicate,
    cancelDuplicate,
    updateBookMetadata,
    setBookStatus,
    toggleFavorite,
    setBookShelves,
    createShelf,
    renameShelf,
    deleteShelf,
    evictBookFile,
    deleteBookEverywhere,
    deleteBookLocalOnly,
    pushToast,
  } = useLiseuseStore();

  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const detailDrawerRef = useRef<HTMLDivElement | null>(null);
  const deleteModalRef = useRef<HTMLDivElement | null>(null);
  const duplicateModalRef = useRef<HTMLDivElement | null>(null);
  const shelfModalRef = useRef<HTMLDivElement | null>(null);

  const [searchQuery, setSearchQuery] = useState('');
  const [statusFilter, setStatusFilter] = useState<LibraryStatusFilter>('all');
  const [selectedShelfId, setSelectedShelfId] = useState<string | null>(null);
  const [sortOption, setSortOption] = useState<LibrarySortOption>('recentlyRead');
  const [isDragOver, setIsDragOver] = useState(false);

  // Multi-select batch mode
  const [selectionMode, setSelectionMode] = useState(false);
  const [selectedIds, setSelectedIds] = useState<string[]>([]);

  // Drawers & Modals
  const [detailBookId, setDetailBookId] = useState<string | null>(null);
  const [editTitle, setEditTitle] = useState('');
  const [editAuthor, setEditAuthor] = useState('');
  const [deleteTargetBook, setDeleteTargetBook] = useState<BookView | null>(null);
  const [shelfManagerOpen, setShelfManagerOpen] = useState(false);
  const [newShelfName, setNewShelfName] = useState('');
  const [editingShelfId, setEditingShelfId] = useState<string | null>(null);
  const [editingShelfName, setEditingShelfName] = useState('');
  const [busyAction, setBusyAction] = useState(false);

  const continueReadingBook = useMemo(() => computeContinueReadingBook(books), [books]);

  const filteredBooks = useMemo(
    () =>
      filterAndSortBooks(books, {
        query: searchQuery,
        statusFilter,
        shelfId: selectedShelfId,
        sortOption,
      }),
    [books, searchQuery, statusFilter, selectedShelfId, sortOption]
  );

  const detailBook = useMemo(
    () => (detailBookId ? books.find((b) => b.id === detailBookId) ?? null : null),
    [books, detailBookId]
  );

  useDialogFocusTrap(deleteModalRef, Boolean(deleteTargetBook));
  useDialogFocusTrap(duplicateModalRef, Boolean(pendingDuplicate));
  useDialogFocusTrap(shelfModalRef, shelfManagerOpen && !deleteTargetBook && !pendingDuplicate);
  useDialogFocusTrap(
    detailDrawerRef,
    Boolean(detailBook) && !deleteTargetBook && !pendingDuplicate && !shelfManagerOpen
  );

  useEffect(() => {
    if (!deleteTargetBook && !pendingDuplicate && !shelfManagerOpen && !detailBookId) {
      return;
    }
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key !== 'Escape') {
        return;
      }
      if (deleteTargetBook) {
        e.preventDefault();
        setDeleteTargetBook(null);
      } else if (pendingDuplicate) {
        e.preventDefault();
        cancelDuplicate();
      } else if (shelfManagerOpen) {
        e.preventDefault();
        setEditingShelfId(null);
        setShelfManagerOpen(false);
      } else if (detailBookId) {
        e.preventDefault();
        setDetailBookId(null);
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [cancelDuplicate, deleteTargetBook, detailBookId, pendingDuplicate, shelfManagerOpen]);

  const openDetails = (book: BookView) => {
    setDetailBookId(book.id);
    setEditTitle(book.title);
    setEditAuthor(book.author ?? '');
  };

  const toggleSelectBook = (bookId: string) => {
    setSelectedIds((prev) =>
      prev.includes(bookId) ? prev.filter((id) => id !== bookId) : [...prev, bookId]
    );
  };

  const exitSelectionMode = () => {
    setSelectionMode(false);
    setSelectedIds([]);
  };

  const handleDrop = async (e: React.DragEvent<HTMLElement>) => {
    e.preventDefault();
    setIsDragOver(false);
    if (e.dataTransfer.files && e.dataTransfer.files.length > 0) {
      await importFiles(e.dataTransfer.files);
    }
  };

  const handleSaveDetails = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!detailBook || !editTitle.trim()) {
      return;
    }
    setBusyAction(true);
    try {
      await updateBookMetadata({
        bookId: detailBook.id,
        title: editTitle.trim(),
        author: editAuthor.trim() ? editAuthor.trim() : null,
      });
      pushToast('Informations enregistrées.', 'success');
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setBusyAction(false);
    }
  };

  const handleToggleShelfOnDetailBook = async (shelfId: string) => {
    if (!detailBook) {
      return;
    }
    const next = detailBook.shelfIDs.includes(shelfId)
      ? detailBook.shelfIDs.filter((id) => id !== shelfId)
      : [...detailBook.shelfIDs, shelfId];
    await setBookShelves(detailBook.id, next);
  };

  const handleDeleteEverywhere = async () => {
    if (!deleteTargetBook) {
      return;
    }
    setBusyAction(true);
    try {
      if (syncStatus.isConfigured) {
        await deleteBookEverywhere(deleteTargetBook.id);
      } else {
        await deleteBookLocalOnly(deleteTargetBook.id);
      }
      if (detailBookId === deleteTargetBook.id) {
        setDetailBookId(null);
      }
      setDeleteTargetBook(null);
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setBusyAction(false);
    }
  };

  const handleEvictLocal = async () => {
    if (!deleteTargetBook) {
      return;
    }
    setBusyAction(true);
    try {
      await evictBookFile(deleteTargetBook.id);
      setDeleteTargetBook(null);
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setBusyAction(false);
    }
  };

  // Batch operations
  const handleBatchFavorite = async () => {
    for (const id of selectedIds) {
      await toggleFavorite(id);
    }
    exitSelectionMode();
  };

  const handleBatchStatus = async (status: ReadingStatus) => {
    for (const id of selectedIds) {
      await setBookStatus(id, status);
    }
    exitSelectionMode();
  };

  const handleBatchAssignShelf = async (shelfId: string) => {
    if (!shelfId) {
      return;
    }
    for (const id of selectedIds) {
      const book = books.find((b) => b.id === id);
      if (book && !book.shelfIDs.includes(shelfId)) {
        await setBookShelves(id, [...book.shelfIDs, shelfId]);
      }
    }
    pushToast("Livres ajoutés à l'étagère.", 'success');
    exitSelectionMode();
  };

  const handleBatchDelete = async () => {
    for (const id of selectedIds) {
      if (syncStatus.isConfigured) {
        await deleteBookEverywhere(id);
      } else {
        await deleteBookLocalOnly(id);
      }
    }
    exitSelectionMode();
  };

  const handleCreateShelf = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newShelfName.trim()) {
      return;
    }
    try {
      await createShelf(newShelfName.trim());
      setNewShelfName('');
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    }
  };

  const handleRenameShelf = async (shelfId: string) => {
    if (!editingShelfName.trim()) {
      return;
    }
    try {
      await renameShelf(shelfId, editingShelfName.trim());
      setEditingShelfId(null);
      setEditingShelfName('');
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    }
  };

  return (
    <section
      id="panel-bibliotheque"
      role="tabpanel"
      aria-labelledby="tab-bibliotheque"
      onDragOver={(e) => {
        e.preventDefault();
        setIsDragOver(true);
      }}
      onDragLeave={(e) => {
        if (e.currentTarget === e.target) {
          setIsDragOver(false);
        }
      }}
      onDrop={(e) => void handleDrop(e)}
    >
      <header className="page-header">
        <h1 className="page-title">Bibliothèque</h1>

        <div style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
          <input
            ref={fileInputRef}
            type="file"
            accept=".pdf,.epub,application/pdf,application/epub+zip"
            multiple
            style={{ display: 'none' }}
            onChange={(e) => {
              if (e.target.files && e.target.files.length > 0) {
                void importFiles(e.target.files);
                e.target.value = '';
              }
            }}
          />
          <button
            type="button"
            className="btn"
            onClick={() => {
              if (selectionMode) {
                exitSelectionMode();
              } else {
                setSelectionMode(true);
              }
            }}
          >
            <CheckSquare size={15} />
            {selectionMode ? 'Terminer' : 'Sélectionner'}
          </button>
          <button
            type="button"
            className="btn"
            onClick={() => setShelfManagerOpen(true)}
            aria-label="Gérer les étagères"
          >
            <FolderPlus size={15} />
            Étagères
          </button>
          <button
            type="button"
            className="btn btn-primary"
            onClick={() => fileInputRef.current?.click()}
          >
            <Plus size={16} />
            Importer
          </button>
        </div>
      </header>

      {/* Compact iOS-style Continue Reading Card */}
      {continueReadingBook && !searchQuery.trim() && statusFilter === 'all' && !selectedShelfId && (
        <article
          className="glass-hero continue-hero"
          data-testid="continue-reading-hero"
        >
          <div className="continue-hero-cover">
            <BookCover
              book={continueReadingBook}
              compact
              showBadges={false}
            />
          </div>
          <div className="continue-hero-body">
            <div className="continue-kicker">Continuer la lecture</div>
            <h2 className="continue-hero-title">
              <button
                type="button"
                className="continue-hero-trigger"
                onClick={() => void openBook(continueReadingBook)}
              >
                {continueReadingBook.title}
              </button>
            </h2>
            {continueReadingBook.author && (
              <div style={{ fontSize: 13.5, color: 'var(--text-secondary)' }}>
                {continueReadingBook.author}
              </div>
            )}
            <div className="continue-hero-meta">
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
                <span className="continue-hero-format">
                  {continueReadingBook.format.toUpperCase()}
                </span>
                <span>
                  {downloadingBookIds[continueReadingBook.id]
                    ? 'Téléchargement…'
                    : statusLabelFr(continueReadingBook.status)}
                </span>
              </div>
              <strong style={{ color: 'var(--text-primary)', fontVariantNumeric: 'tabular-nums' }}>
                {computeBookProgressPercent(continueReadingBook)} %
              </strong>
            </div>
            <div className="progress-track" style={{ marginTop: 4 }}>
              <div
                className="progress-fill"
                style={{ width: `${computeBookProgressPercent(continueReadingBook)}%` }}
              />
            </div>
          </div>
        </article>
      )}

      {/* Unboxed Search, Sort & Single-Line Filter Strip (matching iOS) */}
      <div className="library-controls">
        <div className="library-search-row">
          <div className="library-search-wrap">
            <Search
              size={15}
              style={{
                position: 'absolute',
                left: 13,
                top: '50%',
                transform: 'translateY(-50%)',
                color: 'var(--text-secondary)',
                pointerEvents: 'none',
              }}
            />
            <input
              type="search"
              className="input"
              style={{ paddingLeft: 36, borderRadius: 999 }}
              placeholder="Rechercher un titre ou un auteur"
              aria-label="Rechercher un livre"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
            />
          </div>

          <select
            className="select"
            aria-label="Trier les livres"
            value={sortOption}
            onChange={(e) => setSortOption(e.target.value as LibrarySortOption)}
          >
            <option value="recentlyRead">Récemment lus</option>
            <option value="recentlyAdded">Ajoutés récemment</option>
            <option value="title">Titre (A–Z)</option>
            <option value="author">Auteur (A–Z)</option>
          </select>
        </div>

        <div className="library-filter-strip" role="group" aria-label="Filtres de bibliothèque">
          {STATUS_FILTERS.map((f) => (
            <button
              key={f.id}
              type="button"
              className="pill"
              aria-pressed={statusFilter === f.id}
              onClick={() => setStatusFilter(f.id)}
            >
              {f.label}
            </button>
          ))}

          {shelves.length > 0 && (
            <>
              <span className="filter-divider" aria-hidden="true" />
              {shelves.map((shelf) => (
                <button
                  key={shelf.id}
                  type="button"
                  className="pill"
                  aria-pressed={selectedShelfId === shelf.id}
                  onClick={() =>
                    setSelectedShelfId((prev) => (prev === shelf.id ? null : shelf.id))
                  }
                >
                  {shelf.name}
                </button>
              ))}
            </>
          )}
        </div>
      </div>

      {/* Borderless Editorial Book Grid (matching iOS LibraryView) */}
      {filteredBooks.length === 0 ? (
        <div
          className="glass-card"
          style={{
            marginTop: 12,
            padding: '44px 24px',
            textAlign: 'center',
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            gap: 12,
          }}
        >
          <p className="editorial-heading" style={{ margin: 0, fontSize: 19 }}>
            {books.length === 0 ? 'Votre bibliothèque est vide' : 'Aucun livre trouvé'}
          </p>
          <p style={{ margin: 0, fontSize: 13.5, color: 'var(--text-secondary)', maxWidth: 380 }}>
            {books.length === 0
              ? 'Déposez un fichier EPUB ou PDF ici pour commencer.'
              : 'Aucun livre ne correspond à ce filtre.'}
          </p>
          {books.length === 0 && (
            <button
              type="button"
              className="btn btn-primary"
              onClick={() => fileInputRef.current?.click()}
            >
              <Upload size={15} />
              Importer un livre
            </button>
          )}
        </div>
      ) : (
        <div className="books-grid" data-testid="books-grid">
          {filteredBooks.map((book) => {
            const pct = computeBookProgressPercent(book);
            const isSelected = selectedIds.includes(book.id);
            const isDownloading = Boolean(downloadingBookIds[book.id]);
            return (
              <article
                key={book.id}
                className={`book-grid-item${isSelected ? ' is-selected' : ''}`}
                data-testid={`book-card-${book.id}`}
              >
                <BookCover
                  book={book}
                  onClick={() => {
                    if (selectionMode) {
                      toggleSelectBook(book.id);
                    } else {
                      void openBook(book);
                    }
                  }}
                />

                <div style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
                  <h3 className="book-grid-title">{book.title}</h3>
                  {book.author && <div className="book-grid-author">{book.author}</div>}

                  <div className="book-grid-meta-row">
                    <span>
                      {isDownloading
                        ? 'Téléchargement…'
                        : `${statusLabelFr(book.status)} · ${pct} %`}
                    </span>
                    <button
                      type="button"
                      className="btn btn-ghost btn-icon-compact"
                      aria-label={`Détails de ${book.title}`}
                      onClick={() => openDetails(book)}
                    >
                      <MoreHorizontal size={16} />
                    </button>
                  </div>
                </div>
              </article>
            );
          })}
        </div>
      )}

      {/* Multi-select batch toolbar */}
      {selectionMode && selectedIds.length > 0 && (
        <div className="batch-toolbar" role="toolbar" aria-label="Actions groupées">
          <span style={{ fontSize: 13, fontWeight: 700, paddingInline: 6 }}>
            {selectedIds.length} sélectionné{selectedIds.length > 1 ? 's' : ''}
          </span>
          <button type="button" className="btn" onClick={() => void handleBatchFavorite()}>
            <Star size={14} />
            Favoris
          </button>
          <select
            className="select"
            aria-label="Changer le statut des livres sélectionnés"
            defaultValue=""
            onChange={(e) => {
              if (e.target.value) {
                void handleBatchStatus(e.target.value as ReadingStatus);
              }
            }}
          >
            <option value="" disabled>
              Statut…
            </option>
            {ALL_STATUSES.map((st) => (
              <option key={st} value={st}>
                {statusLabelFr(st)}
              </option>
            ))}
          </select>
          {shelves.length > 0 && (
            <select
              className="select"
              aria-label="Ajouter à une étagère"
              defaultValue=""
              onChange={(e) => {
                if (e.target.value) {
                  void handleBatchAssignShelf(e.target.value);
                }
              }}
            >
              <option value="" disabled>
                Étagère…
              </option>
              {shelves.map((sh) => (
                <option key={sh.id} value={sh.id}>
                  {sh.name}
                </option>
              ))}
            </select>
          )}
          <button
            type="button"
            className="btn btn-destructive"
            onClick={() => void handleBatchDelete()}
          >
            <Trash2 size={14} />
            Supprimer
          </button>
        </div>
      )}

      {/* Drag & Drop Overlay */}
      {isDragOver && (
        <div
          className="drop-overlay"
          onDragOver={(e) => e.preventDefault()}
          onDrop={(e) => void handleDrop(e)}
        >
          <div className="glass-sheet drop-overlay-box">
            <Upload size={32} style={{ color: 'var(--accent-fill)', marginBottom: 10 }} />
            <h2 className="editorial-heading" style={{ margin: '0 0 6px', fontSize: 20 }}>
              Déposez vos livres ici
            </h2>
            <p style={{ margin: 0, fontSize: 13.5, color: 'var(--text-secondary)' }}>
              Formats PDF et EPUB
            </p>
          </div>
        </div>
      )}

      {/* Book Details Drawer */}
      {detailBook && (
        <div
          className="drawer-scrim"
          role="dialog"
          aria-modal="true"
          aria-label={`Détails de ${detailBook.title}`}
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              setDetailBookId(null);
            }
          }}
        >
          <div
            ref={detailDrawerRef}
            tabIndex={-1}
            className="glass-sheet drawer-panel"
            style={{ display: 'flex', flexDirection: 'column', gap: 18 }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <h2 className="editorial-heading" style={{ margin: 0, fontSize: 19 }}>
                Détails
              </h2>
              <button
                type="button"
                className="btn btn-ghost btn-icon"
                aria-label="Fermer les détails"
                onClick={() => setDetailBookId(null)}
              >
                <X size={18} />
              </button>
            </div>

            <div style={{ display: 'flex', gap: 14, alignItems: 'center' }}>
              <div style={{ width: 68, flexShrink: 0 }}>
                <BookCover book={detailBook} compact showBadges={false} />
              </div>
              <div style={{ minWidth: 0 }}>
                <div className="editorial-heading" style={{ fontSize: 16 }}>
                  {detailBook.title}
                </div>
                <div style={{ fontSize: 13, color: 'var(--text-secondary)', marginTop: 2 }}>
                  {detailBook.format.toUpperCase()} · {formatFileSizeFr(detailBook.fileSizeBytes)}
                </div>
                {detailBook.isEvicted && (
                  <div style={{ fontSize: 12.5, color: 'var(--accent-text)', marginTop: 4 }}>
                    Non téléchargé localement
                  </div>
                )}
              </div>
            </div>

            <form
              onSubmit={(e) => void handleSaveDetails(e)}
              style={{ display: 'flex', flexDirection: 'column', gap: 10 }}
            >
              <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>Titre</span>
                <input
                  className="input"
                  value={editTitle}
                  onChange={(e) => setEditTitle(e.target.value)}
                  required
                />
              </label>
              <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>Auteur</span>
                <input
                  className="input"
                  value={editAuthor}
                  onChange={(e) => setEditAuthor(e.target.value)}
                  placeholder="Inconnu"
                />
              </label>
              <button type="submit" className="btn btn-primary" disabled={busyAction}>
                <Edit3 size={15} />
                Enregistrer
              </button>
            </form>

            <div>
              <div className="section-label">Statut</div>
              <div className="pill-row">
                {ALL_STATUSES.map((st) => (
                  <button
                    key={st}
                    type="button"
                    className="pill"
                    aria-pressed={detailBook.status === st}
                    onClick={() => void setBookStatus(detailBook.id, st)}
                  >
                    {statusLabelFr(st)}
                  </button>
                ))}
              </div>
            </div>

            <div className="setting-row">
              <span style={{ fontSize: 14, fontWeight: 600 }}>Favori</span>
              <button
                type="button"
                className="btn"
                onClick={() => void toggleFavorite(detailBook.id)}
              >
                <Star
                  size={15}
                  fill={detailBook.isFavorite ? 'var(--favorite-star)' : 'none'}
                />
                {detailBook.isFavorite ? 'Retirer' : 'Ajouter'}
              </button>
            </div>

            <div>
              <div className="section-label">Étagères</div>
              {shelves.length === 0 ? (
                <p style={{ margin: 0, fontSize: 13, color: 'var(--text-secondary)' }}>
                  Aucune étagère.
                </p>
              ) : (
                <div className="pill-row">
                  {shelves.map((shelf) => {
                    const assigned = detailBook.shelfIDs.includes(shelf.id);
                    return (
                      <button
                        key={shelf.id}
                        type="button"
                        className="pill"
                        aria-pressed={assigned}
                        onClick={() => void handleToggleShelfOnDetailBook(shelf.id)}
                      >
                        {shelf.name}
                      </button>
                    );
                  })}
                </div>
              )}
            </div>

            <div
              style={{
                marginTop: 'auto',
                paddingTop: 14,
                borderTop: '1px solid var(--hairline)',
                display: 'flex',
                flexDirection: 'column',
                gap: 10,
              }}
            >
              <button
                type="button"
                className="btn btn-destructive"
                onClick={() => setDeleteTargetBook(detailBook)}
              >
                <Trash2 size={15} />
                Supprimer ou libérer l’espace…
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Delete / Evict Confirmation Modal */}
      {deleteTargetBook && (
        <div
          className="modal-scrim"
          role="dialog"
          aria-modal="true"
          aria-labelledby="delete-book-modal-title"
          data-testid="delete-book-modal"
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              setDeleteTargetBook(null);
            }
          }}
        >
          <div
            ref={deleteModalRef}
            tabIndex={-1}
            className="glass-sheet modal-dialog"
            style={{ display: 'flex', flexDirection: 'column', gap: 14 }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <h2 id="delete-book-modal-title" className="editorial-heading" style={{ margin: 0, fontSize: 19 }}>
                {syncStatus.isConfigured && deleteTargetBook.canEvict
                  ? 'Retirer ce livre'
                  : 'Supprimer ce livre ?'}
              </h2>
              <button
                type="button"
                className="btn btn-ghost btn-icon"
                aria-label="Annuler"
                onClick={() => setDeleteTargetBook(null)}
              >
                <X size={18} />
              </button>
            </div>

            <p style={{ margin: 0, fontSize: 14, color: 'var(--text-secondary)', lineHeight: 1.45 }}>
              <strong>{deleteTargetBook.title}</strong> — Vos statistiques de lecture sont conservées.
            </p>

            {syncStatus.isConfigured && deleteTargetBook.canEvict && (
              <div
                style={{
                  padding: 14,
                  borderRadius: 14,
                  background: 'var(--glass-subtle-bg)',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 8,
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: 8, fontWeight: 600, fontSize: 14 }}>
                  <HardDrive size={15} />
                  <span>Garder dans le catalogue</span>
                </div>
                <p style={{ margin: 0, fontSize: 13, color: 'var(--text-secondary)' }}>
                  Retire le fichier local ; retéléchargeable à tout moment.
                </p>
                <button
                  type="button"
                  className="btn"
                  disabled={busyAction}
                  onClick={() => void handleEvictLocal()}
                >
                  <CloudDownload size={15} />
                  Libérer l&apos;espace sur cet appareil
                </button>
              </div>
            )}

            {syncStatus.isConfigured && !deleteTargetBook.canEvict && !deleteTargetBook.isEvicted && (
              <p style={{ margin: 0, fontSize: 12.5, color: 'var(--text-secondary)' }}>
                Synchronisez d’abord ce livre pour pouvoir libérer uniquement l’espace local.
              </p>
            )}

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10, marginTop: 4 }}>
              <button
                type="button"
                className="btn"
                onClick={() => setDeleteTargetBook(null)}
              >
                Annuler
              </button>
              <button
                type="button"
                className="btn btn-destructive-solid"
                disabled={busyAction}
                onClick={() => void handleDeleteEverywhere()}
              >
                <Trash2 size={15} />
                {syncStatus.isConfigured ? 'Supprimer partout' : 'Supprimer'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Duplicate Confirmation Modal */}
      {pendingDuplicate && (
        <div
          className="modal-scrim"
          role="dialog"
          aria-modal="true"
          aria-labelledby="duplicate-modal-title"
          data-testid="duplicate-import-modal"
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              cancelDuplicate();
            }
          }}
        >
          <div
            ref={duplicateModalRef}
            tabIndex={-1}
            className="glass-sheet modal-dialog"
            style={{ display: 'flex', flexDirection: 'column', gap: 14 }}
          >
            <h2 id="duplicate-modal-title" className="editorial-heading" style={{ margin: 0, fontSize: 19 }}>
              Livre déjà présent
            </h2>
            <p style={{ margin: 0, fontSize: 14, color: 'var(--text-secondary)', lineHeight: 1.45 }}>
              <strong>« {pendingDuplicate.existingBook.title} »</strong> existe déjà dans votre
              bibliothèque.
            </p>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10, flexWrap: 'wrap' }}>
              <button type="button" className="btn" onClick={cancelDuplicate}>
                Annuler
              </button>
              <button
                type="button"
                className="btn"
                onClick={() => {
                  const target = books.find((b) => b.id === pendingDuplicate.existingBook.id);
                  cancelDuplicate();
                  if (target) {
                    void openBook(target);
                  }
                }}
              >
                Ouvrir l’existant
              </button>
              <button
                type="button"
                className="btn btn-primary"
                onClick={() => void confirmDuplicate()}
              >
                Importer une copie
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Shelf Manager Modal */}
      {shelfManagerOpen && (
        <div
          className="modal-scrim"
          role="dialog"
          aria-modal="true"
          aria-label="Gérer les étagères"
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              setShelfManagerOpen(false);
            }
          }}
        >
          <div
            ref={shelfModalRef}
            tabIndex={-1}
            className="glass-sheet modal-dialog"
            style={{ display: 'flex', flexDirection: 'column', gap: 14 }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <h2 className="editorial-heading" style={{ margin: 0, fontSize: 19 }}>
                Étagères
              </h2>
              <button
                type="button"
                className="btn btn-ghost btn-icon"
                aria-label="Fermer"
                onClick={() => setShelfManagerOpen(false)}
              >
                <X size={18} />
              </button>
            </div>

            <form onSubmit={(e) => void handleCreateShelf(e)} style={{ display: 'flex', gap: 8 }}>
              <input
                className="input"
                placeholder="Nouvelle étagère…"
                aria-label="Nom de la nouvelle étagère"
                value={newShelfName}
                onChange={(e) => setNewShelfName(e.target.value)}
              />
              <button type="submit" className="btn btn-primary">
                <Plus size={15} />
                Créer
              </button>
            </form>

            <div className="grouped-list">
              {shelves.map((shelf) => (
                <div key={shelf.id} className="grouped-row">
                  {editingShelfId === shelf.id ? (
                    <>
                      <input
                        className="input"
                        aria-label={`Renommer l'étagère ${shelf.name}`}
                        value={editingShelfName}
                        onChange={(e) => setEditingShelfName(e.target.value)}
                      />
                      <button
                        type="button"
                        className="btn btn-primary"
                        onClick={() => void handleRenameShelf(shelf.id)}
                      >
                        OK
                      </button>
                    </>
                  ) : (
                    <>
                      <span style={{ fontWeight: 600, fontSize: 14 }}>{shelf.name}</span>
                      <div style={{ display: 'flex', gap: 4 }}>
                        <button
                          type="button"
                          className="btn btn-ghost btn-icon-compact"
                          aria-label={`Renommer ${shelf.name}`}
                          onClick={() => {
                            setEditingShelfId(shelf.id);
                            setEditingShelfName(shelf.name);
                          }}
                        >
                          <Edit3 size={15} />
                        </button>
                        <button
                          type="button"
                          className="btn btn-ghost btn-icon-compact"
                          aria-label={`Supprimer ${shelf.name}`}
                          onClick={() => void deleteShelf(shelf.id)}
                        >
                          <Trash2 size={15} />
                        </button>
                      </div>
                    </>
                  )}
                </div>
              ))}
            </div>
          </div>
        </div>
      )}
    </section>
  );
};
