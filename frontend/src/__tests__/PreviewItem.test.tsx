import { render, screen } from '@testing-library/preact';
import { describe, expect, it } from 'vitest';
import { COPY } from '../journey/copy';
import { PreviewItem, formatPublished } from '../components/PreviewItem';

describe('PreviewItem row', () => {
  it('links the title, shows the excerpt and the date, and never clamps the title', () => {
    const title = 'A very long preview headline that wraps instead of being clamped to a single line';
    render(
      <PreviewItem
        title={title}
        url="https://example.com/news/2024/long-headline?ref=feed"
        excerpt="Battery, display and update policy side by side."
        publishedLabel="2024-03-05"
      />
    );

    expect(screen.getByRole('heading', { name: title })).toHaveClass('ui-item__title');
    const link = screen.getByRole('link', { name: title });
    expect(link).toHaveAttribute('href', 'https://example.com/news/2024/long-headline?ref=feed');
    expect(link).not.toHaveAttribute('title');
    expect(screen.getByText('Battery, display and update policy side by side.')).toHaveClass(
      'ui-item__excerpt'
    );
    expect(document.querySelector('time')).toHaveClass('ui-item__stamp');
  });

  it('renders a plain heading and no excerpt or date line when the item has neither url nor extras', () => {
    render(<PreviewItem title="Untitled" />);

    expect(screen.getByRole('heading', { name: 'Untitled' })).toBeInTheDocument();
    expect(screen.queryByRole('link')).not.toBeInTheDocument();
    expect(document.querySelector('.ui-item__excerpt')).toBeNull();
    expect(document.querySelector('.ui-item__stamp')).toBeNull();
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
