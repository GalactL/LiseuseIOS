import '@testing-library/jest-dom/vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import App from '../App';
import { demoBridge, setBridgeForTesting } from '../lib/bridge';
import { OFFLINE_EVICTED_MESSAGE } from '../lib/libraryHelpers';

describe('Bibliothèque UI & workflows', () => {
  beforeEach(() => {
    demoBridge.reset();
    setBridgeForTesting(demoBridge);
  });

  afterEach(() => {
    cleanup();
    setBridgeForTesting(null);
  });

  it('excludes paused books from "Continuer la lecture" and displays cloud badge on evicted book', async () => {
    render(<App />);

    // Wait for initial library hydration
    const hero = await screen.findByTestId('continue-reading-hero');
    // "Les Fleurs du mal" is paused (opened 5 min ago), so "Les Misérables" (status: reading) MUST win!
    expect(within(hero).getByText('Continuer la lecture')).toBeInTheDocument();
    expect(within(hero).getByRole('heading', { name: 'Les Misérables' })).toBeInTheDocument();
    expect(within(hero).queryByText('Les Fleurs du mal')).not.toBeInTheDocument();

    // Evicted book ("Le Comte de Monte-Cristo") displays its Cloud badge
    const cloudBadge = screen.getByTestId('cloud-badge-11111111-1111-4111-8111-111111111104');
    expect(cloudBadge).toBeInTheDocument();
    expect(cloudBadge).toHaveTextContent('Cloud');
  });

  it('shows exact French offline notice when opening an evicted book offline', async () => {
    demoBridge.setSimulatedOffline(true);
    render(<App />);

    await screen.findByTestId('books-grid');
    const openEvictedBtn = screen.getByRole('button', {
      name: /Ouvrir Le Comte de Monte-Cristo/i,
    });
    fireEvent.click(openEvictedBtn);

    await waitFor(() => {
      expect(screen.getByText(OFFLINE_EVICTED_MESSAGE)).toBeInTheDocument();
    });
    expect(screen.queryByTestId('pdf-reader-view')).not.toBeInTheDocument();
  });

  it('shows 2-option delete modal (Supprimer partout vs Libérer l’espace) and supports local eviction', async () => {
    render(<App />);

    await screen.findByTestId('books-grid');

    // Open details drawer for "Le Petit Prince" (synced local file -> canEvict === true)
    fireEvent.click(screen.getByRole('button', { name: /Détails de Le Petit Prince/i }));
    fireEvent.click(screen.getByRole('button', { name: /Supprimer ou libérer l’espace/i }));

    const modal = await screen.findByTestId('delete-book-modal');
    expect(
      within(modal).getByRole('button', { name: /Libérer l'espace sur cet appareil/i })
    ).toBeInTheDocument();
    expect(
      within(modal).getByRole('button', { name: /Supprimer partout/i })
    ).toBeInTheDocument();

    // Evict local file -> book remains in catalog with Cloud badge
    fireEvent.click(
      within(modal).getByRole('button', { name: /Libérer l'espace sur cet appareil/i })
    );

    await waitFor(() => {
      expect(
        within(screen.getByTestId('books-grid')).getByTestId(
          'cloud-badge-11111111-1111-4111-8111-111111111105'
        )
      ).toBeInTheDocument();
    });
  });

  it('shows only "Supprimer partout" when deleting an already-evicted book', async () => {
    render(<App />);

    await screen.findByTestId('books-grid');
    fireEvent.click(screen.getByRole('button', { name: /Détails de Le Comte de Monte-Cristo/i }));
    fireEvent.click(screen.getByRole('button', { name: /Supprimer ou libérer l’espace/i }));

    const modal = await screen.findByTestId('delete-book-modal');
    expect(
      within(modal).queryByRole('button', { name: /Libérer l'espace sur cet appareil/i })
    ).not.toBeInTheDocument();
    expect(
      within(modal).getByRole('button', { name: /Supprimer partout/i })
    ).toBeInTheDocument();
  });
});
