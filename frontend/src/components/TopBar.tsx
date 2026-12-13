import type { ComponentChildren } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import { COPY } from '../journey/copy';
import { buildAppRouteHref } from '../routes/appRoute';

const TOP_BAR_MENU_ID = 'top-bar-menu';
const TOP_BAR_TOGGLE_ID = 'top-bar-toggle';

/**
Returns focus to a top-bar control, or to the ☰ toggle when that control is hidden in the closed
menu or no longer mounted (Logout), so focus never falls back to <body>.
*/
export function focusTopBarControl(control: HTMLElement | null | undefined): void {
  const visible = control?.isConnected === true && (control.checkVisibility?.() ?? true);
  const target = visible ? control : document.querySelector<HTMLElement>(`#${TOP_BAR_TOGGLE_ID}`);
  target?.focus();
}

interface TopBarProperties {
  onNavigateHome: () => void;
  /**
  Changes on every route change; the open menu closes when it does.
  */
  routeKey: string;
  children: ComponentChildren;
}

/**
Shared frame top bar: brand left, task links right. Below the wide breakpoint the links fold into a
disclosure (WAI-ARIA disclosure navigation). The menu closes on item activation, route change, outside
click, focus leaving the nav, and Escape inside the nav (which returns focus to the toggle).
The links render once, so focus-return targets (#bookmarklet, #ios-shortcut) stay unique.
*/
export function TopBar({ onNavigateHome, routeKey, children }: TopBarProperties) {
  const [menuOpen, setMenuOpen] = useState(false);
  const navReference = useRef<HTMLElement>(null);
  const toggleReference = useRef<HTMLButtonElement>(null);

  useEffect(() => setMenuOpen(false), [routeKey]);

  useEffect(() => {
    if (!menuOpen) return;

    const onPointerDown = (event: PointerEvent) => {
      if (!navReference.current?.contains(event.target as Node)) setMenuOpen(false);
    };
    document.addEventListener('pointerdown', onPointerDown);
    return () => document.removeEventListener('pointerdown', onPointerDown);
  }, [menuOpen]);

  return (
    <header class="top-bar">
      <div class="top-bar__inner">
        <a
          class="brand-lockup brand-lockup--inline"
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

        <nav
          ref={navReference}
          class="top-bar__nav"
          aria-label={COPY.utilities}
          onKeyDown={(event) => {
            if (!menuOpen || event.key !== 'Escape') return;
            setMenuOpen(false);
            toggleReference.current?.focus();
          }}
          onFocusOut={(event) => {
            if (!navReference.current?.contains(event.relatedTarget as Node | null)) setMenuOpen(false);
          }}
        >
          <button
            ref={toggleReference}
            id={TOP_BAR_TOGGLE_ID}
            type="button"
            class="utility-button top-bar__toggle"
            aria-expanded={menuOpen}
            aria-controls={TOP_BAR_MENU_ID}
            aria-label={COPY.menu}
            onClick={() => setMenuOpen((open) => !open)}
          >
            <span aria-hidden="true">☰</span>
          </button>
          <div
            id={TOP_BAR_MENU_ID}
            class="top-bar__menu"
            data-open={menuOpen || undefined}
            onClick={(event) => {
              if ((event.target as Element).closest('a, button')) setMenuOpen(false);
            }}
          >
            {children}
          </div>
        </nav>
      </div>
    </header>
  );
}
