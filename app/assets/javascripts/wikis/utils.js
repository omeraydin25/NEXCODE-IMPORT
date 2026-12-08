import { getDraft, clearDraft } from '~/lib/utils/autosave';
import { escapeFileUrl, mergeUrlParams } from '~/lib/utils/url_utility';
import { BACK_URL_PARAM } from './constants';

export function isTemplate() {
  // eslint-disable-next-line @gitlab/no-hardcoded-urls -- Boolean check, not generating a URL
  return window.location.href.includes('/wikis/templates');
}

function deslugify(slug) {
  return slug.replace(/-+/g, ' ');
}

function compareSlugs(slugA, slugB) {
  const partsA = slugA.split('/');
  const partsB = slugB.split('/');

  for (let i = 0; i < Math.min(partsA.length, partsB.length); i += 1) {
    const order = partsA[i].localeCompare(partsB[i], undefined, {
      numeric: true,
      sensitivity: 'base',
    });
    if (order !== 0) return order;
  }

  return partsA.length - partsB.length;
}

export function sidebarEntriesToTree(
  entries,
  { sort = true, descending = false, getPath, allEntries = entries } = {},
) {
  if (!entries.length) return [];

  const pageSlugs = new Set(allEntries.map((entry) => entry.slug));

  const { path, slug: firstSlug } = entries[0];
  // Rails preserves slug separators when escaping the wiki page path.
  const slugDepth = firstSlug.split('/').length;
  const rootPath = `${path.split('/').slice(0, -slugDepth).join('/')}/`;
  const buildPath = getPath || ((slug) => `${rootPath}${escapeFileUrl(slug)}`);
  const entriesMap = entries.reduce((acc, entry) => {
    acc[entry.slug] = entry;
    return acc;
  }, {});

  const sortedEntries = sort
    ? entries.sort(({ slug: slugA }, { slug: slugB }) => {
        const order = compareSlugs(slugA, slugB);
        return descending ? -order : order;
      })
    : entries;

  return sortedEntries.reduce((acc, entry) => {
    const parts = entry.slug.split('/');
    let parent = acc;

    for (let i = 0; i < parts.length; i += 1) {
      const part = parts[i];
      const subSlug = parts.slice(0, i + 1).join('/');
      const existing = parent.find((child) => child.slug === subSlug);

      if (existing) {
        parent = existing.children;
      } else {
        const subEntry = entriesMap[subSlug];
        const node = {
          slug: subSlug,
          path: subEntry?.path || buildPath(subSlug),
          title: subEntry?.title || deslugify(part),
          hasPage: pageSlugs.has(subSlug),
          children: [],
        };

        parent.push(node);
        parent = node.children;
      }
    }

    return acc;
  }, []);
}

export const DRAFT_FIELDS = ['title', 'format', 'content', 'commit'];

// Front matter is passed through raw, so the title can be any YAML value. Like
// WikiPage#front_matter_title, only strings and numbers count as a title.
export const getUpstreamTitle = (pageInfo, frontMatter) => {
  const title = frontMatter?.title;
  const frontMatterTitle =
    typeof title === 'string' || typeof title === 'number' ? String(title).trim() : '';

  return frontMatterTitle || pageInfo.title?.trim() || '';
};

// The server saves LF, but pages written before that or pushed over Git can hold CRLF.
// Trimmed, so edits to leading or trailing whitespace alone count as saved and get cleared.
const normalizeDraftField = (text) => text.replace(/\r\n?/g, '\n').trim();

const draftFieldMatches = (path, field, upstream) => {
  const draft = getDraft(`${path}/${field}`);
  return draft === null || normalizeDraftField(draft) === normalizeDraftField(upstream);
};

// Drafts are written on every submit, so a successful save leaves one behind that matches the page.
export const draftMatchesPage = (path, pageInfo) =>
  draftFieldMatches(path, 'title', getUpstreamTitle(pageInfo, pageInfo.frontMatter)) &&
  draftFieldMatches(path, 'content', pageInfo.content || '') &&
  draftFieldMatches(path, 'format', pageInfo.format || 'markdown');

export const clearDraftsAt = (path) => {
  DRAFT_FIELDS.forEach((field) => clearDraft(`${path}/${field}`));
  clearDraft([path, 'collaboration']);
};

// Lets the create form's Cancel button return to the page the user came from.
export const withBackUrl = (url) =>
  url ? mergeUrlParams({ [BACK_URL_PARAM]: window.location.href }, url) : url;

export const flattenHeadings = (headings, depth = 0) =>
  headings.flatMap(({ text, href, subHeadings }) => [
    ...(text ? [{ id: href.slice(1), text, href, depth }] : []),
    ...flattenHeadings(subHeadings || [], depth + 1),
  ]);
