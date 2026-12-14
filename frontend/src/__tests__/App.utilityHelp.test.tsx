import { describe, it, expect, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/preact';
import { App } from '../components/App';
import { COPY } from '../journey/copy';

describe('App utility help from the top bar', () => {
  beforeEach(() => {
    history.replaceState({}, '', 'http://localhost:3000/#/create');
    localStorage.clear();
    sessionStorage.clear();
  });

  it.each([
    ['iOS Shortcut', '#ios-shortcut', COPY.iosShortcutTitle],
    ['Bookmarklet', '#bookmarklet', COPY.bookmarkletTitle],
  ])('keeps the %s help open after it is opened', async (_name, selector, title) => {
    render(<App />);
    await screen.findByLabelText(COPY.urlLabel);
    const control = document.querySelector<HTMLElement>(selector)!;

    fireEvent.pointerDown(control);
    control.focus();
    fireEvent.click(control);

    await waitFor(() => expect(screen.getAllByText(title).length).toBeGreaterThan(1));
    await new Promise((resolve) => setTimeout(resolve, 300));
    expect(control).toHaveAttribute('aria-expanded', 'true');
    expect(screen.getAllByText(title).length).toBeGreaterThan(1);
  });

  it('keeps help open when opened from a non-create frame', async () => {
    render(<App />);
    const input = await screen.findByLabelText(COPY.urlLabel);
    fireEvent.input(input, { target: { value: 'not a url' } });
    fireEvent.submit(input.closest('form')!);
    await waitFor(() => expect(input.closest('form')).toHaveAttribute('data-state', 'error'));

    const control = document.querySelector<HTMLElement>('#ios-shortcut')!;
    fireEvent.click(control);

    await new Promise((resolve) => setTimeout(resolve, 100));
    expect(control).toHaveAttribute('aria-expanded', 'true');
    expect(screen.getAllByText(COPY.iosShortcutTitle).length).toBeGreaterThan(1);
  });
});
