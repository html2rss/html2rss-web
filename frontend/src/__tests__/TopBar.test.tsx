import { fireEvent, render, screen } from '@testing-library/preact';
import { describe, expect, it, vi } from 'vitest';
import { focusTopBarControl, TopBar } from '../components/TopBar';
import { COPY } from '../journey/copy';

function renderTopBar() {
  return render(
    <div>
      <TopBar onNavigateHome={vi.fn()} routeKey="create:0">
        <a href="#item" id="item">
          Item
        </a>
      </TopBar>
      <button type="button">Outside</button>
    </div>
  );
}

describe('TopBar', () => {
  it('toggles aria-expanded and closes on item activation', () => {
    renderTopBar();
    const toggle = screen.getByRole('button', { name: COPY.menu });

    expect(toggle).toHaveAttribute('aria-expanded', 'false');
    fireEvent.click(toggle);
    expect(toggle).toHaveAttribute('aria-expanded', 'true');

    fireEvent.click(screen.getByRole('link', { name: 'Item' }));
    expect(toggle).toHaveAttribute('aria-expanded', 'false');
  });

  it('closes on Escape only when the event comes from inside the nav', () => {
    renderTopBar();
    const toggle = screen.getByRole('button', { name: COPY.menu });
    fireEvent.click(toggle);

    fireEvent.keyDown(screen.getByRole('button', { name: 'Outside' }), { key: 'Escape' });
    expect(toggle).toHaveAttribute('aria-expanded', 'true');

    fireEvent.keyDown(screen.getByRole('link', { name: 'Item' }), { key: 'Escape' });
    expect(toggle).toHaveAttribute('aria-expanded', 'false');
    expect(document.activeElement).toBe(toggle);
  });

  it('closes on outside pointerdown and on route change', () => {
    const { rerender } = renderTopBar();
    const toggle = screen.getByRole('button', { name: COPY.menu });

    fireEvent.click(toggle);
    fireEvent.pointerDown(screen.getByRole('button', { name: 'Outside' }));
    expect(toggle).toHaveAttribute('aria-expanded', 'false');

    fireEvent.click(toggle);
    rerender(
      <TopBar onNavigateHome={vi.fn()} routeKey="result:0">
        <a href="#item">Item</a>
      </TopBar>
    );
    expect(screen.getByRole('button', { name: COPY.menu })).toHaveAttribute('aria-expanded', 'false');
  });

  it('falls back to the toggle when the focus target is gone', () => {
    renderTopBar();
    focusTopBarControl(undefined);
    expect(document.activeElement).toBe(screen.getByRole('button', { name: COPY.menu }));
  });
});
