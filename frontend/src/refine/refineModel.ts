import { COPY } from '../journey/copy';
import type { RefineFailureKind, RefineIssue } from './refineService';
import { issueField, type RefineFieldId } from './selectorDraft';

export const FIELD_LABELS: Record<'items' | RefineFieldId, string> = {
  items: COPY.refineItemsLabel,
  title: COPY.refineTitleLabel,
  link: COPY.refineLinkLabel,
  published: COPY.refinePublishedLabel,
};

/**
One plain sentence that names the problem and the next step.
*/
export function describeFailure(kind: RefineFailureKind): string {
  switch (kind) {
    case 'schema': {
      return COPY.refineFailureSchema;
    }
    case 'execution': {
      return COPY.refineFailureExecution;
    }
    case 'min_items': {
      return COPY.refineFailureMinItems;
    }
    case 'quality': {
      return COPY.refineFailureQuality;
    }
  }
}

/**
`host/path` without scheme, query or fragment: enough to recognise a page, short enough for one line.
*/
export function compactUrl(url: string): string {
  try {
    const { host, pathname } = new URL(url);
    return `${host}${pathname === '/' ? '' : pathname}`;
  } catch {
    return url;
  }
}

export function groupIssues(issues: readonly RefineIssue[]) {
  const groups: Partial<Record<'items' | RefineFieldId | 'other', RefineIssue[]>> = {};
  // eslint-disable-next-line unicorn/prefer-group-by -- Object.groupBy is outside the configured TypeScript lib.
  for (const issue of issues) {
    const place = issueField(issue.path) ?? 'other';
    (groups[place] ??= []).push(issue);
  }
  return groups;
}

export function describeIssue(issue: RefineIssue): string {
  return issue.message;
}
