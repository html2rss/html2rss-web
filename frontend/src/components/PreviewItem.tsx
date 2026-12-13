interface PreviewItemProperties {
  title: string;
  excerpt?: string;
  url?: string;
  publishedLabel?: string;
}

const TIME_OF_DAY = /\d:\d\d/;

export function formatPublished(label: string, locale?: string): { text: string; dateTime?: string } {
  const parsed = new Date(label);
  if (Number.isNaN(parsed.getTime())) return { text: label };

  const text = new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    ...(TIME_OF_DAY.test(label) && { timeStyle: 'short' as const }),
  }).format(parsed);
  return { text, dateTime: label };
}

export function PreviewItem({ title, excerpt, url, publishedLabel }: PreviewItemProperties) {
  const published = publishedLabel ? formatPublished(publishedLabel) : undefined;

  return (
    <>
      {published && (
        <p class="ui-item__meta">
          <time dateTime={published.dateTime}>{published.text}</time>
        </p>
      )}
      <h2 class="ui-item__title">
        {url ? (
          <a href={url} target="_blank" rel="noopener noreferrer">
            {title}
          </a>
        ) : (
          title
        )}
      </h2>
      {title && excerpt && <p class="ui-item__excerpt">{excerpt}</p>}
    </>
  );
}
