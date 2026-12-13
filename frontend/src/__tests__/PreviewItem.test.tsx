import { render, screen } from '@testing-library/preact';
import { describe, expect, it } from 'vitest';
import { COPY } from '../journey/copy';
import { PreviewItem, formatPublished } from '../components/PreviewItem';

describe('PreviewItem dates', () => {
  it('formats ISO timestamps for the locale and keeps a machine-readable datetime', () => {
    const iso = '2024-03-05T14:30:00Z';
    render(<PreviewItem title="T" publishedLabel={iso} />);

    const time = document.querySelector('time');
    expect(time).toHaveAttribute('datetime', iso);
    expect(time?.textContent).not.toContain('T14:30');
    expect(time?.textContent).toBe(formatPublished(iso).text);
    expect(screen.queryByText(iso)).not.toBeInTheDocument();
  });

  it('formats en-US with date and short time', () => {
    const { text } = formatPublished('2024-03-05T14:30:00', 'en-US');
    expect(text).toMatch(/^Mar 5, 2024, 2:30\s?PM$/);
  });

  it('keeps unparseable labels as-is', () => {
    expect(formatPublished('yesterday')).toEqual({ text: 'yesterday' });
  });
});

describe('item count copy', () => {
  it('labels a sample honestly', () => {
    expect(COPY.previewItemCount(5, 20)).toBe('5 of 20 items');
    expect(COPY.previewItemCount(4)).toBe('4 items');
  });
});
