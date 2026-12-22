import { afterEach, describe, expect, it, vi } from 'vitest';
import { render, waitFor } from '@testing-library/preact';
import { useActionBarHeight } from '../customize/useActionBarHeight';

function Probe({ isActive = true }: { isActive?: boolean }) {
  useActionBarHeight(isActive);
  return <div class="workbench__actions" />;
}

const property = () => document.documentElement.style.getPropertyValue('--action-bar-height');

describe('useActionBarHeight', () => {
  const originalHeight = Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'offsetHeight');
  afterEach(() => {
    if (originalHeight) Object.defineProperty(HTMLElement.prototype, 'offsetHeight', originalHeight);
    vi.unstubAllGlobals();
  });

  function stage(isNarrow: boolean) {
    let height = 120;
    Object.defineProperty(HTMLElement.prototype, 'offsetHeight', { configurable: true, get: () => height });
    const observed: Array<() => void> = [];
    vi.stubGlobal(
      'ResizeObserver',
      class {
        constructor(callback: () => void) {
          observed.push(callback);
        }
        observe() {}
        disconnect() {}
      }
    );
    vi.stubGlobal(
      'matchMedia',
      vi.fn().mockReturnValue({ matches: isNarrow, addEventListener: vi.fn(), removeEventListener: vi.fn() })
    );
    return {
      grow: (next: number) => {
        height = next;
        for (const callback of observed) callback();
      },
    };
  }

  it('sets the bar height while stacked, follows resizes, and clears on cleanup', async () => {
    const { grow } = stage(true);
    const view = render(<Probe />);
    expect(property()).toBe('120px');
    grow(188);
    expect(property()).toBe('188px');
    view.unmount();
    await waitFor(() => expect(property()).toBe(''));
  });

  it('leaves the variable unset when side by side', () => {
    stage(false);
    render(<Probe />);
    expect(property()).toBe('');
  });
});
