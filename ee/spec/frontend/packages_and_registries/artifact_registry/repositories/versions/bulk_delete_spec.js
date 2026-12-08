import {
  bulkDeleteIds,
  bulkDeleteNotice,
  clearSelection,
  cursorAfterBulkDelete,
  emptySelection,
  headerCheckboxState,
  isRowSelected,
  isStaleSelectionRead,
  predictsSkippedManifests,
  queryChangeClearsSelection,
  readsMatchingCount,
  resolveSelectionRead,
  selectionOffer,
  selectionReadFailedMessage,
  settleBulkDelete,
  startSelectionRead,
  toggleAllRows,
  toggleRow,
} from 'ee/packages_and_registries/artifact_registry/repositories/versions/bulk_delete';

const version = (marker) => ({
  id: `01937b2e-0000-7000-8000-0000000001${String(marker).padStart(2, '0')}`,
  version: `1.0.${marker}`,
});

const manifest = (marker, parentsPreview = []) => ({
  id: `01937b2e-0000-7000-8000-0000000002${String(marker).padStart(2, '0')}`,
  digest: `sha256:${String(marker).repeat(64)}`,
  parentsPreview,
});

const VERSIONS = [version(1), version(2), version(3)];
const NEXT_PAGE = { hasNextPage: true, hasPreviousPage: false, startCursor: 's', endCursor: 'e' };
const PREVIOUS_PAGE = { hasNextPage: false, hasPreviousPage: true, startCursor: 's' };
const ONLY_PAGE = { hasNextPage: false, hasPreviousPage: false };

const pageSelectionOf = (rows, family = 'packages') =>
  toggleAllRows({ selection: emptySelection(family), rows, checked: true });

const matchingSelectionOf = (nodes, family = 'packages') => {
  const selecting = startSelectionRead(pageSelectionOf([], family));

  return resolveSelectionRead(selecting, { generation: selecting.generation, nodes });
};

describe('Artifact Registry bulk delete rules', () => {
  describe('readsMatchingCount', () => {
    it.each`
      description                                                    | selected    | pageInfo
      ${'every rendered row is selected and a next page exists'}     | ${VERSIONS} | ${NEXT_PAGE}
      ${'every rendered row is selected and a previous page exists'} | ${VERSIONS} | ${PREVIOUS_PAGE}
    `('reads the count when $description', ({ selected, pageInfo }) => {
      expect(
        readsMatchingCount({ selection: pageSelectionOf(selected), rows: VERSIONS, pageInfo }),
      ).toBe(true);
    });

    it.each`
      description                               | selected                | rows        | pageInfo
      ${'the list has a single page'}           | ${VERSIONS}             | ${VERSIONS} | ${ONLY_PAGE}
      ${'only some rendered rows are selected'} | ${VERSIONS.slice(0, 2)} | ${VERSIONS} | ${NEXT_PAGE}
      ${'the page renders no rows'}             | ${[]}                   | ${[]}       | ${NEXT_PAGE}
    `('reads no count when $description', ({ selected, rows, pageInfo }) => {
      expect(readsMatchingCount({ selection: pageSelectionOf(selected), rows, pageInfo })).toBe(
        false,
      );
    });

    it('reads no count under a matching selection, which no offer follows', () => {
      expect(
        readsMatchingCount({
          selection: matchingSelectionOf(VERSIONS),
          rows: VERSIONS,
          pageInfo: NEXT_PAGE,
        }),
      ).toBe(false);
    });
  });

  describe('selectionOffer', () => {
    it.each`
      family          | filtered | matchingCount                     | offer
      ${'packages'}   | ${false} | ${{ count: 574, hasMore: false }} | ${'Select all 574 versions'}
      ${'packages'}   | ${true}  | ${{ count: 574, hasMore: false }} | ${'Select all 574 matching versions'}
      ${'packages'}   | ${false} | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all versions'}
      ${'packages'}   | ${true}  | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all matching versions'}
      ${'containers'} | ${false} | ${{ count: 16, hasMore: false }}  | ${'Select all 16 manifests'}
      ${'containers'} | ${true}  | ${{ count: 16, hasMore: false }}  | ${'Select all 16 matching manifests'}
      ${'containers'} | ${false} | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all manifests'}
      ${'containers'} | ${true}  | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all matching manifests'}
    `(
      'offers "$offer" on the first page of $family, filtered: $filtered',
      ({ family, filtered, matchingCount, offer }) => {
        expect(selectionOffer({ family, matchingCount, filtered, firstPage: true })).toBe(offer);
      },
    );

    it('formats a count that reaches the cap without more rows', () => {
      expect(
        selectionOffer({
          family: 'packages',
          matchingCount: { count: 1000, hasMore: false },
          filtered: false,
          firstPage: true,
        }),
      ).toBe('Select all 1,000 versions');
    });

    it.each(['packages', 'containers'])(
      'offers the first 1,000 of %s on no page but the first',
      (family) => {
        expect(
          selectionOffer({
            family,
            matchingCount: { count: 1000, hasMore: true },
            filtered: false,
            firstPage: false,
          }),
        ).toBeNull();
      },
    );

    it('offers every matching row on a later page when there are no more than 1,000', () => {
      expect(
        selectionOffer({
          family: 'packages',
          matchingCount: { count: 40, hasMore: false },
          filtered: true,
          firstPage: false,
        }),
      ).toBe('Select all 40 matching versions');
    });

    it('offers nothing when the count resolved null', () => {
      expect(
        selectionOffer({
          family: 'packages',
          matchingCount: null,
          filtered: false,
          firstPage: true,
        }),
      ).toBeNull();
    });
  });

  describe('selection state', () => {
    describe('on a page selection', () => {
      it('selects the rendered page only from the header checkbox, in row order', () => {
        const selection = pageSelectionOf(VERSIONS);

        expect(bulkDeleteIds(selection)).toEqual(VERSIONS.map(({ id }) => id));
        expect(headerCheckboxState({ selection, rows: VERSIONS })).toEqual({
          checked: true,
          indeterminate: false,
        });
      });

      it('adds and removes a row checkbox', () => {
        const added = toggleRow({
          selection: emptySelection('packages'),
          rows: VERSIONS,
          row: VERSIONS[1],
          checked: true,
        });
        const removed = toggleRow({
          selection: pageSelectionOf(VERSIONS),
          rows: VERSIONS,
          row: VERSIONS[0],
          checked: false,
        });

        expect(bulkDeleteIds(added)).toEqual([VERSIONS[1].id]);
        expect(bulkDeleteIds(removed)).toEqual([VERSIONS[1].id, VERSIONS[2].id]);
        expect(headerCheckboxState({ selection: removed, rows: VERSIONS })).toEqual({
          checked: false,
          indeterminate: true,
        });
      });

      it('clears from the header checkbox', () => {
        const selection = toggleAllRows({
          selection: pageSelectionOf(VERSIONS),
          rows: VERSIONS,
          checked: false,
        });

        expect(bulkDeleteIds(selection)).toEqual([]);
        expect(headerCheckboxState({ selection, rows: VERSIONS })).toEqual({
          checked: false,
          indeterminate: false,
        });
      });

      it('leaves the header checkbox unchecked on a page with no rows', () => {
        expect(headerCheckboxState({ selection: emptySelection('packages'), rows: [] })).toEqual({
          checked: false,
          indeterminate: false,
        });
      });
    });

    describe('queryChangeClearsSelection', () => {
      const QUERY = { sort: 'created_at_desc', after: 'cursor-1' };

      it.each`
        change                       | query
        ${'the page'}                | ${{ sort: 'created_at_desc', after: 'cursor-2' }}
        ${'the sort'}                | ${{ sort: 'version_asc' }}
        ${'a filter'}                | ${{ ...QUERY, published_before: '30' }}
        ${'the search'}              | ${{ ...QUERY, search: '1.2' }}
        ${'the referrer preference'} | ${{ ...QUERY, include_referrers: 'false' }}
      `('clears when $change changes', ({ query }) => {
        expect(queryChangeClearsSelection(QUERY, query)).toBe(true);
      });

      it('keeps the selection when the query is unchanged', () => {
        expect(queryChangeClearsSelection(QUERY, { ...QUERY })).toBe(false);
      });
    });

    describe('clearSelection', () => {
      it.each`
        type          | selection
        ${'page'}     | ${pageSelectionOf(VERSIONS)}
        ${'matching'} | ${matchingSelectionOf(VERSIONS)}
      `('clears a $type selection', ({ selection }) => {
        const cleared = clearSelection(selection);

        expect(bulkDeleteIds(cleared)).toEqual([]);
        expect(cleared).toMatchObject({ type: 'page', selecting: false });
      });
    });

    describe('choosing the offer', () => {
      it('marks the selection as selecting until the read resolves', () => {
        expect(startSelectionRead(pageSelectionOf(VERSIONS))).toMatchObject({
          selecting: true,
          type: 'page',
        });
      });

      it('applies the read as a matching selection in the order the read returned', () => {
        const nodes = [version(9), ...VERSIONS];
        const selecting = startSelectionRead(pageSelectionOf(VERSIONS));
        const selection = resolveSelectionRead(selecting, {
          generation: selecting.generation,
          nodes,
        });

        expect(selection).toMatchObject({ type: 'matching', selecting: false });
        expect(bulkDeleteIds(selection)).toEqual(nodes.map(({ id }) => id));
      });

      it('keeps the page selection when the read fails', () => {
        const selecting = startSelectionRead(pageSelectionOf(VERSIONS));
        const selection = resolveSelectionRead(selecting, {
          generation: selecting.generation,
          nodes: null,
        });

        expect(selection).toMatchObject({ type: 'page', selecting: false });
        expect(bulkDeleteIds(selection)).toEqual(VERSIONS.map(({ id }) => id));
      });

      it.each`
        change                 | apply
        ${'a clear'}           | ${(selection) => clearSelection(selection)}
        ${'a checkbox change'} | ${(selection) => toggleRow({ selection, rows: VERSIONS, row: VERSIONS[0], checked: false })}
      `('applies nothing from a read that resolves after $change', ({ apply }) => {
        const selecting = startSelectionRead(pageSelectionOf(VERSIONS));
        const changed = apply(selecting);

        expect(isStaleSelectionRead(changed, selecting.generation)).toBe(true);
        expect(
          resolveSelectionRead(changed, { generation: selecting.generation, nodes: [version(9)] }),
        ).toBe(changed);
      });

      it('applies nothing from an earlier read while a later one is pending', () => {
        const first = startSelectionRead(pageSelectionOf(VERSIONS));
        const second = startSelectionRead(
          toggleAllRows({ selection: clearSelection(first), rows: VERSIONS, checked: true }),
        );

        expect(second.selecting).toBe(true);
        expect(
          resolveSelectionRead(second, { generation: first.generation, nodes: [version(9)] }),
        ).toBe(second);
      });

      it('treats the latest read as current', () => {
        const selecting = startSelectionRead(pageSelectionOf(VERSIONS));

        expect(isStaleSelectionRead(selecting, selecting.generation)).toBe(false);
      });
    });

    describe('on a matching selection', () => {
      // Version 9 was published after the selection read, so it renders outside the selection.
      const rendered = [version(9), ...VERSIONS.slice(0, 2)];
      const selection = matchingSelectionOf([...VERSIONS, version(4)]);

      it('leaves a rendered row outside the selection unchecked', () => {
        expect(rendered.map((row) => isRowSelected(selection, row))).toEqual([false, true, true]);
      });

      it('shows a partial header checkbox when only some rendered rows are in it', () => {
        expect(headerCheckboxState({ selection, rows: rendered })).toEqual({
          checked: false,
          indeterminate: true,
        });
      });

      it('drops to a page selection of the rows then checked when a checkbox changes', () => {
        const unchecked = toggleRow({
          selection,
          rows: rendered,
          row: rendered[1],
          checked: false,
        });
        const checked = toggleRow({ selection, rows: rendered, row: rendered[0], checked: true });

        expect(unchecked.type).toBe('page');
        expect(bulkDeleteIds(unchecked)).toEqual([VERSIONS[1].id]);
        expect(checked.type).toBe('page');
        expect(bulkDeleteIds(checked)).toEqual(rendered.map(({ id }) => id));
      });

      it('drops to a page selection when the header checkbox changes', () => {
        const checked = toggleAllRows({ selection, rows: rendered, checked: true });

        expect(checked.type).toBe('page');
        expect(bulkDeleteIds(checked)).toEqual(rendered.map(({ id }) => id));
      });
    });
  });

  describe('predictsSkippedManifests', () => {
    const INDEX = manifest(1);
    const CHILD = manifest(2, [INDEX.digest]);

    it('predicts a skip when a selected manifest names a parent outside the selection', () => {
      expect(predictsSkippedManifests(pageSelectionOf([CHILD], 'containers'))).toBe(true);
    });

    it.each`
      description                              | entries
      ${'every named parent is selected'}      | ${[INDEX, CHILD]}
      ${'parentsPreview is null'}              | ${[manifest(3, null)]}
      ${'no selected manifest names a parent'} | ${[INDEX, manifest(3)]}
    `('predicts no skip when $description', ({ entries }) => {
      expect(predictsSkippedManifests(pageSelectionOf(entries, 'containers'))).toBe(false);
    });
  });

  describe('bulkDeleteIds', () => {
    it('names versions by their UUIDs', () => {
      expect(bulkDeleteIds(pageSelectionOf(VERSIONS))).toEqual([
        '01937b2e-0000-7000-8000-000000000101',
        '01937b2e-0000-7000-8000-000000000102',
        '01937b2e-0000-7000-8000-000000000103',
      ]);
    });

    it('names manifests by their full digests, in the selection order', () => {
      const selection = matchingSelectionOf([manifest(2), manifest(1)], 'containers');

      expect(bulkDeleteIds(selection)).toEqual([
        `sha256:${'2'.repeat(64)}`,
        `sha256:${'1'.repeat(64)}`,
      ]);
    });
  });

  describe('cursorAfterBulkDelete', () => {
    it('re-reads the rendered page after a page selection', () => {
      expect(
        cursorAfterBulkDelete({
          selectionType: 'page',
          pageEmptied: false,
          pageInfoBeforeDelete: PREVIOUS_PAGE,
        }),
      ).toBeNull();
    });

    it('reads the previous page when a page selection empties the rendered page', () => {
      expect(
        cursorAfterBulkDelete({
          selectionType: 'page',
          pageEmptied: true,
          pageInfoBeforeDelete: PREVIOUS_PAGE,
        }),
      ).toEqual({ before: 's' });
    });

    it('reads the first page when an emptied page has no previous page', () => {
      expect(
        cursorAfterBulkDelete({
          selectionType: 'page',
          pageEmptied: true,
          pageInfoBeforeDelete: NEXT_PAGE,
        }),
      ).toEqual({});
    });

    it('reads the first page after a matching selection', () => {
      expect(
        cursorAfterBulkDelete({
          selectionType: 'matching',
          pageEmptied: false,
          pageInfoBeforeDelete: PREVIOUS_PAGE,
        }),
      ).toEqual({});
    });
  });

  describe('bulkDeleteNotice', () => {
    it.each`
      family          | deletedCount | notice
      ${'packages'}   | ${574}       | ${'574 versions deleted.'}
      ${'packages'}   | ${1000}      | ${'1,000 versions deleted.'}
      ${'packages'}   | ${1}         | ${'1 version deleted.'}
      ${'packages'}   | ${0}         | ${'0 versions deleted.'}
      ${'containers'} | ${16}        | ${'16 manifests deleted.'}
      ${'containers'} | ${1}         | ${'1 manifest deleted.'}
      ${'packages'}   | ${null}      | ${'The selected versions were deleted.'}
      ${'containers'} | ${null}      | ${'The selected manifests were deleted, except any that other manifests reference.'}
    `(
      'reads "$notice" for $family with a count of $deletedCount',
      ({ family, deletedCount, notice }) => {
        expect(bulkDeleteNotice(family, deletedCount)).toBe(notice);
      },
    );
  });

  describe('selectionReadFailedMessage', () => {
    it.each`
      family          | message
      ${'packages'}   | ${'The versions could not be selected. Try again.'}
      ${'containers'} | ${'The manifests could not be selected. Try again.'}
    `('says the $family could not be selected', ({ family, message }) => {
      expect(selectionReadFailedMessage(family)).toBe(message);
    });
  });

  describe('settleBulkDelete', () => {
    describe('when the payload carries a count', () => {
      it('clears the selection, re-reads, and names the count', () => {
        expect(
          settleBulkDelete({ family: 'packages', payload: { errors: [], deletedCount: 574 } }),
        ).toEqual({
          alert: null,
          notice: '574 versions deleted.',
          clearsSelection: true,
          rereads: true,
          redirectsRemovedArtifact: true,
        });
      });
    });

    describe('when the payload carries no count', () => {
      it('names no number', () => {
        expect(
          settleBulkDelete({ family: 'containers', payload: { errors: [], deletedCount: null } }),
        ).toMatchObject({
          alert: null,
          notice: 'The selected manifests were deleted, except any that other manifests reference.',
          clearsSelection: true,
          rereads: true,
        });
      });
    });

    describe.each`
      description                    | errors
      ${'a namespace-state refusal'} | ${['This namespace is suspended.']}
      ${'not found'}                 | ${['Package not found.']}
    `('when the payload carries $description', ({ errors }) => {
      it('renders it and keeps the selection, with no re-read and no notice', () => {
        expect(
          settleBulkDelete({ family: 'packages', payload: { errors, deletedCount: null } }),
        ).toEqual({
          alert: { message: errors[0] },
          notice: null,
          clearsSelection: false,
          rereads: false,
          redirectsRemovedArtifact: false,
        });
      });
    });

    describe.each([undefined, null])('when the mutation returns a payload of %s', (payload) => {
      it('claims no outcome, like a failed mutation', () => {
        expect(settleBulkDelete({ family: 'packages', payload })).toEqual({
          alert: {
            message: 'Something went wrong. Please try again.',
            error: expect.any(Error),
            captureError: true,
          },
          notice: null,
          clearsSelection: true,
          rereads: true,
          redirectsRemovedArtifact: false,
        });
      });
    });

    describe.each`
      description                      | error
      ${'a not-available error'}       | ${Object.assign(new Error('not available'), { graphQLErrors: [{ message: "The resource that you are attempting to access does not exist or you don't have permission to perform this action" }] })}
      ${'a service-unavailable error'} | ${Object.assign(new Error('unavailable'), { graphQLErrors: [{ message: 'The Artifact Registry service is unavailable.' }] })}
      ${'a network error'}             | ${Object.assign(new Error('Failed to fetch'), { graphQLErrors: [], networkError: new TypeError('Failed to fetch') })}
    `('when the mutation fails with $description', ({ error }) => {
      it('renders it and clears the selection and re-reads, claiming no outcome', () => {
        expect(settleBulkDelete({ family: 'packages', error })).toEqual({
          alert: { message: 'Something went wrong. Please try again.', error, captureError: true },
          notice: null,
          clearsSelection: true,
          rereads: true,
          redirectsRemovedArtifact: false,
        });
      });
    });
  });
});
