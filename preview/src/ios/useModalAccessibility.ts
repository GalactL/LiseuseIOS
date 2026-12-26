import { useEffect, useRef } from 'react';

const FOCUSABLE_SELECTOR = [
  'a[href]',
  'button:not([disabled])',
  'input:not([disabled]):not([type="hidden"])',
  'select:not([disabled])',
  'textarea:not([disabled])',
  '[tabindex]:not([tabindex="-1"])',
].join(', ');

/**
 * Module-level stack of currently open modals so that only the topmost modal
 * handles Escape dismissal and Tab focus trapping (e.g., an alert opened above a sheet).
 */
const openModalStack: symbol[] = [];

function isElementFocusable(el: HTMLElement): boolean {
  if (el.hasAttribute('disabled') || el.hasAttribute('inert')) return false;
  if (el.getAttribute('aria-hidden') === 'true') return false;
  if (el.closest('[inert], [aria-hidden="true"]')) return false;
  if (el.style.display === 'none' || el.style.visibility === 'hidden') return false;
  return true;
}

function getFocusableElements(container: HTMLElement): HTMLElement[] {
  const candidates = Array.from(container.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR));
  return candidates.filter(isElementFocusable);
}

export interface UseModalAccessibilityOptions {
  isOpen: boolean;
  onClose: () => void;
  containerRef: React.RefObject<HTMLElement | null>;
}

/**
 * Shared accessibility hook for iOS simulator modals (sheets, alerts, action sheets,
 * and full-screen overlays):
 * 1. Tracks a module-level modal stack so only the topmost open modal reacts to Escape.
 * 2. Moves initial focus inside the modal when opened (respecting autoFocus).
 * 3. Traps Tab / Shift+Tab keyboard navigation within the modal.
 * 4. Restores focus to the triggering element when the modal closes.
 */
export function useModalAccessibility({
  isOpen,
  onClose,
  containerRef,
}: UseModalAccessibilityOptions): void {
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useEffect(() => {
    if (!isOpen) return;

    const modalId = Symbol('liseuse-modal');
    openModalStack.push(modalId);

    const previouslyFocused =
      document.activeElement instanceof HTMLElement ? document.activeElement : null;

    const container = containerRef.current;
    if (container && !container.contains(document.activeElement)) {
      const focusables = getFocusableElements(container);
      const autoFocusEl = focusables.find((el) => el.hasAttribute('autofocus'));
      if (autoFocusEl) {
        autoFocusEl.focus();
      } else if (focusables.length > 0) {
        focusables[0].focus();
      } else {
        if (!container.hasAttribute('tabindex')) {
          container.setAttribute('tabindex', '-1');
        }
        container.focus();
      }
    }

    const handleKeyDown = (e: KeyboardEvent) => {
      if (openModalStack[openModalStack.length - 1] !== modalId) {
        return;
      }

      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onCloseRef.current();
        return;
      }

      if (e.key === 'Tab') {
        const activeContainer = containerRef.current;
        if (!activeContainer) return;

        const focusables = getFocusableElements(activeContainer);
        if (focusables.length === 0) {
          e.preventDefault();
          activeContainer.focus();
          return;
        }

        const first = focusables[0];
        const last = focusables[focusables.length - 1];
        const active = document.activeElement instanceof HTMLElement ? document.activeElement : null;

        if (e.shiftKey) {
          if (!active || active === first || !activeContainer.contains(active)) {
            e.preventDefault();
            last.focus();
          }
        } else if (!active || active === last || !activeContainer.contains(active)) {
          e.preventDefault();
          first.focus();
        }
      }
    };

    window.addEventListener('keydown', handleKeyDown);

    return () => {
      window.removeEventListener('keydown', handleKeyDown);
      const idx = openModalStack.lastIndexOf(modalId);
      if (idx !== -1) {
        openModalStack.splice(idx, 1);
      }

      if (
        previouslyFocused &&
        previouslyFocused.isConnected &&
        isElementFocusable(previouslyFocused)
      ) {
        previouslyFocused.focus();
      }
    };
  }, [isOpen, containerRef]);
}
