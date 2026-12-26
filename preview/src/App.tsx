import { EDITORIAL_PALETTE, IPHONE_DEVICES } from './tokens/editorialTokens';
import { LiseuseStoreProvider, useLiseuseStore } from './store/useLiseuseStore';

function PreviewFoundationStatus() {
  const { state } = useLiseuseStore();
  const device = IPHONE_DEVICES.standard;

  return (
    <main
      style={{
        minHeight: '100vh',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: '24px',
        backgroundColor: EDITORIAL_PALETTE.papier,
        color: EDITORIAL_PALETTE.encre,
        boxSizing: 'border-box',
      }}
    >
      <section
        style={{
          maxWidth: '460px',
          width: '100%',
          backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
          border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
          borderRadius: '18px',
          padding: '24px',
        }}
      >
        <p
          style={{
            margin: '0 0 6px',
            fontSize: '12px',
            letterSpacing: '0.08em',
            textTransform: 'uppercase',
            color: EDITORIAL_PALETTE.pierre,
          }}
        >
          Liseuse · Aperçu Windows local
        </p>
        <h1
          style={{
            margin: '0 0 12px',
            fontFamily: 'Georgia, serif',
            fontSize: '26px',
            fontWeight: 600,
          }}
        >
          Fondation prête
        </h1>
        <p style={{ margin: '0 0 16px', lineHeight: 1.55, color: EDITORIAL_PALETTE.pierre }}>
          Bibliothèque de démonstration chargée ({state.books.length} livres, {state.shelves.length}{' '}
          étagères) · Gabarit par défaut : {device.name} ({device.width} × {device.height} px).
        </p>
        <p style={{ margin: 0, fontSize: '13px', color: EDITORIAL_PALETTE.pierre }}>
          100 % local — aucun fichier n’est envoyé sur Internet.
        </p>
      </section>
    </main>
  );
}

export function App() {
  return (
    <LiseuseStoreProvider>
      <PreviewFoundationStatus />
    </LiseuseStoreProvider>
  );
}

export default App;
