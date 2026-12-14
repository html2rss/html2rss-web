import { render, screen } from '@testing-library/preact';
import { describe, expect, it } from 'vitest';
import { COPY } from '../journey/copy';
import { PreviewItem, formatPublished } from '../components/PreviewItem';

describe('PreviewItem compact row', () => {
  it('keeps the full title as the accessible name and title attribute while clamping it visually', () => {
    const title = 'A very long preview headline that the row clamps to a single line with an ellipsis';
    render(<PreviewItem title={title} url="https://example.com/news/2024/long-headline?ref=feed" />);

    expect(screen.getByRole('heading', { name: title })).not.toHaveClass('ui-item__clamp');
    const link = screen.getByRole('link', { name: title });
    expect(link).toHaveAttribute('title', title);
    expect(link).toHaveClass('ui-item__clamp');
    expect(link).toHaveAttribute('href', 'https://example.com/news/2024/long-headline?ref=feed');
    expect(screen.getByText('example.com/news/2024/long-headline')).toHaveClass('ui-item__source-url');
  });

  it('omits the source line when there is neither url nor date', () => {
    render(<PreviewItem title="Untitled" />);

    const heading = screen.getByRole('heading', { name: 'Untitled' });
    expect(heading).toHaveClass('ui-item__clamp');
    expect(heading).toHaveAttribute('title', 'Untitled');
    expect(document.querySelector('.ui-item__source')).toBeNull();
  });
});

describe('PreviewItem dates', () => {
  it('renders ISO timestamps formatted, with a machine-readable datetime', () => {
    const iso = '2024-03-05T14:30:00Z';
    const original = process.env.TZ;
    process.env.TZ = 'UTC';
    try {
      render(<PreviewItem title="T" publishedLabel={iso} />);
    } finally {
      if (original === undefined) delete process.env.TZ;
      else process.env.TZ = original;
    }

    const time = document.querySelector('time');
    expect(time).toHaveAttribute('datetime', iso);
    expect(time?.textContent).toMatch(/^Mar 5, 2024, 2:30\s?PM$/);
    expect(screen.queryByText(iso)).not.toBeInTheDocument();
  });

  it('formats timestamps with date and short time', () => {
    expect(formatPublished('2024-03-05T14:30:00Z', 'en-US', 'UTC').text).toMatch(/^Mar 5, 2024, 2:30\s?PM$/);
    expect(formatPublished('2024-03-05T14:30:00Z', 'en-US', 'America/Los_Angeles').text).toMatch(
      /^Mar 5, 2024, 6:30\s?AM$/
    );
  });

  it('keeps the calendar day of date-only labels west of UTC', () => {
    const original = process.env.TZ;
    process.env.TZ = 'America/Los_Angeles';
    try {
      expect(formatPublished('2024-03-05', 'en-US')).toEqual({ text: 'Mar 5, 2024', dateTime: '2024-03-05' });
    } finally {
      if (original === undefined) delete process.env.TZ;
      else process.env.TZ = original;
    }
  });

  it('leaves non-ISO labels untouched and without a <time> element', () => {
    expect(formatPublished('Jan 1, 2024')).toEqual({ text: 'Jan 1, 2024' });
    expect(formatPublished('yesterday')).toEqual({ text: 'yesterday' });
    expect(formatPublished('2024-13-45')).toEqual({ text: '2024-13-45' });

    render(<PreviewItem title="T" publishedLabel="yesterday" />);
    expect(screen.getByText('yesterday')).toBeInTheDocument();
    expect(document.querySelector('time')).toBeNull();
  });
});

describe('item count copy', () => {
  it('labels a sample honestly', () => {
    expect(COPY.previewItemCount(5, 20)).toBe('5 of 20 items');
    expect(COPY.previewItemCount(4)).toBe('4 items');
  });
});
