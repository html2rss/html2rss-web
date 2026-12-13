import type { ComponentChildren } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import { COPY } from '../journey/copy';
import { buildAppRouteHref } from '../routes/appRoute';

const TOP_BAR_MENU_ID = 'top-bar-menu';

interface TopBarProperties {
  onNavigateHome: () => void;
  children: ComponentChildren;
}

/**
Shared frame top bar: brand left, task links right. Below the wide breakpoint the links fold into a
disclosure (WAI-ARIA disclosure navigation): the toggle owns aria-expanded, Escape closes and returns focus.
The links render once, so focus-return targets (#bookmarklet, #ios-shortcut) stay unique.
*/
export function TopBar({ onNavigateHome, children }: TopBarProperties) {
  const [menuOpen, setMenuOpen] = useState(false);
  const toggleReference = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!menuOpen) return;

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return;
      setMenuOpen(false);
      toggleReference.current?.focus();
    };
    document.addEventListener('keydown', onKeyDown);
    return () => document.removeEventListener('keydown', onKeyDown);
  }, [menuOpen]);

  return (
    <header class="top-bar">
      <div class="top-bar__inner">
        <a
          class="brand-lockup top-bar__brand"
          href={buildAppRouteHref({ kind: 'create' })}
          aria-label="html2rss"
          onClick={(event) => {
            event.preventDefault();
            onNavigateHome();
          }}
        >
          <span class="brand-lockup__mark" aria-hidden="true">
            <span />
            <span />
            <span />
          </span>
          <strong class="brand-lockup__wordmark">html2rss</strong>
        </a>

        <nav class="top-bar__nav" aria-label={COPY.utilities}>
          <button
            ref={toggleReference}
            type="button"
            class="utility-button top-bar__toggle"
            aria-expanded={menuOpen}
            aria-controls={TOP_BAR_MENU_ID}
            aria-label={COPY.menu}
            onClick={() => setMenuOpen((open) => !open)}
          >
            <span aria-hidden="true">☰</span>
          </button>
          <div id={TOP_BAR_MENU_ID} class="top-bar__menu" data-open={menuOpen || undefined}>
            {children}
          </div>
        </nav>
      </div>
    </header>
  );
}
