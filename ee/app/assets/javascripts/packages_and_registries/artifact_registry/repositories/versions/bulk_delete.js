import { isEqual } from 'lodash-es';
import { VERSION_LIST_FAMILY_CONTAINERS } from 'ee/packages_and_registries/artifact_registry/constants';
import { formattedCount } from 'ee/packages_and_registries/artifact_registry/utils';
import { __, n__, s__, sprintf } from '~/locale';

export const SELECTION_TYPE_PAGE = 'page';

export const SELECTION_TYPE_MATCHING = 'matching';

// The most entries one bulk delete takes, and so the most a matching selection reads.
export const BULK_DELETE_LIMIT = 1000;

const readsManifests = (family) => family === VERSION_LIST_FAMILY_CONTAINERS;

// A bulk delete names a version by its UUID and a manifest by its full digest.
const entryKey = (family, { id, digest }) => (readsManifests(family) ? digest : id);

// `generation` moves on every clear and checkbox change, so a selection read started before
// one of them applies nothing when it resolves.
export const emptySelection = (family, generation = 0) => ({
  family,
  type: SELECTION_TYPE_PAGE,
  entries: [],
  selecting: false,
  generation,
});

const pageSelection = (selection, entries) => ({
  ...emptySelection(selection.family, selection.generation + 1),
  entries,
});

export const isRowSelected = ({ family, entries }, row) => {
  const key = entryKey(family, row);

  return entries.some((entry) => entryKey(family, entry) === key);
};

export const headerCheckboxState = ({ selection, rows }) => {
  const selected = rows.filter((row) => isRowSelected(selection, row)).length;

  return {
    checked: selected > 0 && selected === rows.length,
    indeterminate: selected > 0 && selected < rows.length,
  };
};

export const toggleRow = ({ selection, rows, row, checked }) => {
  const key = entryKey(selection.family, row);

  return pageSelection(
    selection,
    rows.filter((candidate) =>
      entryKey(selection.family, candidate) === key ? checked : isRowSelected(selection, candidate),
    ),
  );
};

export const toggleAllRows = ({ selection, rows, checked }) =>
  pageSelection(selection, checked ? [...rows] : []);

export const clearSelection = (selection) =>
  emptySelection(selection.family, selection.generation + 1);

// The selection never enters the route query, so any change there is a view change that clears it.
export const queryChangeClearsSelection = (previousQuery, query) => !isEqual(previousQuery, query);

export const startSelectionRead = (selection) => ({
  ...selection,
  selecting: true,
  generation: selection.generation + 1,
});

export const isStaleSelectionRead = (selection, generation) =>
  !selection.selecting || selection.generation !== generation;

// `nodes` is null when the read failed.
export const resolveSelectionRead = (selection, { generation, nodes }) => {
  if (isStaleSelectionRead(selection, generation)) return selection;
  if (!nodes) return { ...selection, selecting: false };

  return { ...selection, type: SELECTION_TYPE_MATCHING, entries: nodes, selecting: false };
};

// The count drives the offer alone, so it is read only when the offer can apply.
export const readsMatchingCount = ({ selection, rows, pageInfo }) =>
  selection.type === SELECTION_TYPE_PAGE &&
  rows.length > 0 &&
  rows.every((row) => isRowSelected(selection, row)) &&
  Boolean(pageInfo?.hasNextPage || pageInfo?.hasPreviousPage);

const allOffer = (family, filtered, count) => {
  if (readsManifests(family)) {
    return filtered
      ? n__(
          'ArtifactRegistry|Select all %{count} matching manifest',
          'ArtifactRegistry|Select all %{count} matching manifests',
          count,
        )
      : n__(
          'ArtifactRegistry|Select all %{count} manifest',
          'ArtifactRegistry|Select all %{count} manifests',
          count,
        );
  }

  return filtered
    ? n__(
        'ArtifactRegistry|Select all %{count} matching version',
        'ArtifactRegistry|Select all %{count} matching versions',
        count,
      )
    : n__(
        'ArtifactRegistry|Select all %{count} version',
        'ArtifactRegistry|Select all %{count} versions',
        count,
      );
};

const firstOffer = (family, filtered, count) => {
  if (readsManifests(family)) {
    return filtered
      ? n__(
          'ArtifactRegistry|Select first %{count} of all matching manifests',
          'ArtifactRegistry|Select first %{count} of all matching manifests',
          count,
        )
      : n__(
          'ArtifactRegistry|Select first %{count} of all manifests',
          'ArtifactRegistry|Select first %{count} of all manifests',
          count,
        );
  }

  return filtered
    ? n__(
        'ArtifactRegistry|Select first %{count} of all matching versions',
        'ArtifactRegistry|Select first %{count} of all matching versions',
        count,
      )
    : n__(
        'ArtifactRegistry|Select first %{count} of all versions',
        'ArtifactRegistry|Select first %{count} of all versions',
        count,
      );
};

// The first 1,000 are the start of the list under its sort, which only the first page shows,
// so that offer renders nowhere else.
export const selectionOffer = ({ family, matchingCount, filtered, firstPage }) => {
  if (!matchingCount) return null;

  if (matchingCount.hasMore) {
    if (!firstPage) return null;

    return sprintf(firstOffer(family, filtered, BULK_DELETE_LIMIT), {
      count: formattedCount(BULK_DELETE_LIMIT),
    });
  }

  return sprintf(allOffer(family, filtered, matchingCount.count), {
    count: formattedCount(matchingCount.count),
  });
};

export const selectionReadFailedMessage = (family) =>
  readsManifests(family)
    ? s__('ArtifactRegistry|The manifests could not be selected. Try again.')
    : s__('ArtifactRegistry|The versions could not be selected. Try again.');

// A prediction only: Artifact Registry decides at delete time, and `parentsPreview` names at
// most ten parents as of the read.
export const predictsSkippedManifests = ({ entries }) => {
  const digests = new Set(entries.map(({ digest }) => digest));

  return entries.some(({ parentsPreview }) =>
    (parentsPreview ?? []).some((parent) => !digests.has(parent)),
  );
};

export const bulkDeleteIds = ({ family, entries }) =>
  entries.map((entry) => entryKey(family, entry));

// Call after re-reading the rendered page (`pageEmptied`: it came back empty), with the selection
// type and page info from before the delete. Returns the cursor to move to, or null to stay. A
// matching selection can span every earlier page, so it moves to the first page (`{}`).
export const cursorAfterBulkDelete = ({ selectionType, pageEmptied, pageInfoBeforeDelete }) => {
  if (selectionType === SELECTION_TYPE_MATCHING) return {};
  if (!pageEmptied) return null;

  return pageInfoBeforeDelete?.hasPreviousPage ? { before: pageInfoBeforeDelete.startCursor } : {};
};

export const bulkDeleteNotice = (family, deletedCount) => {
  if (deletedCount == null) {
    // Artifact Registry can skip a manifest the dialog did not warn about.
    return readsManifests(family)
      ? s__(
          'ArtifactRegistry|The selected manifests were deleted, except any that other manifests reference.',
        )
      : s__('ArtifactRegistry|The selected versions were deleted.');
  }

  const notice = readsManifests(family)
    ? n__(
        'ArtifactRegistry|%{count} manifest deleted.',
        'ArtifactRegistry|%{count} manifests deleted.',
        deletedCount,
      )
    : n__(
        'ArtifactRegistry|%{count} version deleted.',
        'ArtifactRegistry|%{count} versions deleted.',
        deletedCount,
      );

  return sprintf(notice, { count: formattedCount(deletedCount) });
};

// A payload error means nothing was deleted. A top-level or network error, or no payload, says
// nothing about whether the batch committed, so the page claims no outcome, re-reads, and does
// not redirect if the artifact is gone, since this delete may not have removed it.
export const settleBulkDelete = ({ family, payload, error }) => {
  if (error || !payload) {
    return {
      alert: {
        message: __('Something went wrong. Please try again.'),
        // eslint-disable-next-line @gitlab/require-i18n-strings -- reported to Sentry, never shown
        error: error ?? new Error('The bulk delete returned no payload'),
        captureError: true,
      },
      notice: null,
      clearsSelection: true,
      rereads: true,
      redirectsRemovedArtifact: false,
    };
  }

  const errors = payload.errors ?? [];

  if (errors.length) {
    return {
      alert: { message: errors.join(' ') },
      notice: null,
      clearsSelection: false,
      rereads: false,
      redirectsRemovedArtifact: false,
    };
  }

  return {
    alert: null,
    notice: bulkDeleteNotice(family, payload.deletedCount),
    clearsSelection: true,
    rereads: true,
    redirectsRemovedArtifact: true,
  };
};
