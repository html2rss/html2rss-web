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

const ZONES = ['UTC', 'America/Los_Angeles', 'Pacific/Auckland', 'Asia/Tokyo'];

function inZone<T>(zone: string, run: () => T): T {
  const original = process.env.TZ;
  process.env.TZ = zone;
  try {
    return run();
  } finally {
    if (original === undefined) delete process.env.TZ;
    else process.env.TZ = original;
  }
}

describe('PreviewItem dates', () => {
  it.each(ZONES)('shows the calendar day of a date without a time in %s', (zone) => {
    for (const label of [
      '2024-03-05',
      '2024-03-05T00:00:00Z',
      '2024-03-05T00:00:00+00:00',
      '2024-03-05T00:00:00.000Z',
    ]) {
      expect(inZone(zone, () => formatPublished(label, 'en-US').text)).toBe('Mar 5, 2024');
    }
  });

  it.each(ZONES)(
    'renders the same date-only text through the row in %s, keeping the exact value in dateTime',
    (zone) => {
      const iso = '2024-03-05T00:00:00Z';
      inZone(zone, () => render(<PreviewItem title="T" publishedLabel={iso} />));

      const time = document.querySelector('time');
      expect(time).toHaveAttribute('datetime', iso);
      expect(time?.textContent).toMatch(/^Mar 5, 2024$/);
      expect(screen.queryByText(iso)).not.toBeInTheDocument();
    }
  );

  it.each(['UTC', 'America/Los_Angeles', 'Asia/Tokyo'])(
    'shows the calendar day of a midnight with any offset in %s',
    (zone) => {
      for (const label of [
        '2024-03-04T00:00:00+02:00',
        '2024-03-04T00:00:00-05:00',
        '2024-03-04 00:00:00-0500',
      ]) {
        expect(inZone(zone, () => formatPublished(label, 'en-US').text)).toBe('Mar 4, 2024');
        expect(inZone(zone, () => formatPublished(label, 'en-US', zone).dateTime)).toBe(label);
      }
    }
  );

  it('shows a timestamp as the date it falls on in the reader zone, without the time', () => {
    const label = '2024-03-05T14:30:00Z';
    expect(formatPublished(label, 'en-US', 'UTC')).toEqual({ text: 'Mar 5, 2024', dateTime: label });
    expect(formatPublished(label, 'en-US', 'America/Los_Angeles').text).toBe('Mar 5, 2024');
    expect(formatPublished('2024-03-05T23:30:00Z', 'en-US', 'Asia/Tokyo').text).toBe('Mar 6, 2024');
    expect(formatPublished('2024-03-05T01:00:00Z', 'en-US', 'America/Los_Angeles').text).toBe('Mar 4, 2024');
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
