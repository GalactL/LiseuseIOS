import '@testing-library/jest-dom/vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import App from '../App';
import { demoBridge, setBridgeForTesting } from '../lib/bridge';

describe('Sources, Statistiques & Réglages UI parity', () => {
  beforeEach(() => {
    demoBridge.reset();
    setBridgeForTesting(demoBridge);
  });

  afterEach(() => {
    cleanup();
    setBridgeForTesting(null);
  });

  it('displays all 5 French public-domain presets and respects Internet Archive toggle', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    fireEvent.click(screen.getByRole('tab', { name: /Sources/i }));
    expect(await screen.findByText(/Internet Archive \(sans DRM\)/i)).toBeInTheDocument();
    expect(screen.getByText(/Bibliothèque électronique du Québec \(BEQ\)/i)).toBeInTheDocument();
    expect(screen.getByText(/Ebooks libres et gratuits \(ELG\)/i)).toBeInTheDocument();
    expect(screen.getByText(/Gallica \(BnF\)/i)).toBeInTheDocument();
    expect(screen.getByText(/Wikisource francophone/i)).toBeInTheDocument();
    expect(screen.getByText(/Nos Livres/i)).toBeInTheDocument();

    // Disable Internet Archive in Réglages -> hidden in Sources
    fireEvent.click(screen.getByRole('tab', { name: /Réglages/i }));
    const iaCheckbox = await screen.findByRole('checkbox', {
      name: /Afficher Internet Archive dans Sources/i,
    });
    fireEvent.click(iaCheckbox);

    fireEvent.click(screen.getByRole('tab', { name: /Sources/i }));
    await waitFor(() => {
      expect(screen.queryByText(/Internet Archive \(sans DRM\)/i)).not.toBeInTheDocument();
    });
  });

  it('renders Statistiques with merged totals including orphaned deleted-book sessions', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    fireEvent.click(screen.getByRole('tab', { name: /Statistiques/i }));
    // Seeded sessions: 1620s + 2100s + 1800s + 1500s (orphaned) = 7020s = 117 min = 1 h 57
    expect(await screen.findByTestId('stat-total')).toHaveTextContent('1 h 57');
    expect(screen.getByTestId('stat-streak')).toHaveTextContent('4 jours');
    expect(screen.getByText(/livres supprimés dans les totaux/i)).toBeInTheDocument();
  });

  it('toggles Dark mode, Reduced Glass, palette swatches, and Eye Protection overlay', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    fireEvent.click(screen.getByRole('tab', { name: /Réglages/i }));

    // Switch to Sombre + Lavande + Verre réduit
    fireEvent.click(await screen.findByRole('button', { name: 'Sombre' }));
    fireEvent.click(screen.getByRole('button', { name: 'Lavande' }));
    fireEvent.click(screen.getByRole('checkbox', { name: /Verre réduit/i }));

    await waitFor(() => {
      expect(document.documentElement.dataset.mode).toBe('dark');
      expect(document.documentElement.dataset.palette).toBe('lavande');
      expect(document.documentElement.dataset.reducedGlass).toBe('true');
      expect(document.documentElement.style.getPropertyValue('--canvas-bg')).toBe('#161221');
    });

    // Enable Eye Protection -> global pointer-events-none overlay mounts
    expect(screen.queryByTestId('eye-protection-overlay')).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole('checkbox', { name: /Filtre chaleureux ambré/i }));
    expect(await screen.findByTestId('eye-protection-overlay')).toBeInTheDocument();
  });
});
