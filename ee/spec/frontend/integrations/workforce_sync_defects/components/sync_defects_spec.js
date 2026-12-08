import { GlAlert, GlCollapsibleListbox, GlKeysetPagination, GlTable } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import SyncDefects from 'ee/integrations/workforce_sync_defects/components/sync_defects.vue';
import workforceSyncDefectsQuery from 'ee/integrations/workforce_sync_defects/graphql/workforce_sync_defects.query.graphql';
import createMockApollo from 'helpers/mock_apollo_helper';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';

Vue.use(VueApollo);

jest.mock('~/sentry/sentry_browser_wrapper');

const defect = ({ id, ...attributes }) => ({
  __typename: 'WorkforceSyncDefect',
  id: `gid://gitlab/Workforce::SyncDefect/${id}`,
  relatedXid: null,
  rowNumber: null,
  ...attributes,
});

const DEFECTS = [
  defect({ id: 1, subjectKind: 'PERSON', reason: 'DUPLICATE_EMAIL', externalXid: '100005' }),
  defect({
    id: 2,
    subjectKind: 'PERSON',
    reason: 'MISSING_IDENTIFIER',
    externalXid: null,
    rowNumber: 12,
  }),
  defect({ id: 3, subjectKind: 'MEMBERSHIP', reason: 'MISSING_UNIT', externalXid: '1001' }),
  defect({
    id: 4,
    subjectKind: 'MEMBERSHIP',
    reason: 'UNIT_NOT_FOUND',
    externalXid: '1001',
    relatedXid: 'SUP_ORG_9',
  }),
  defect({ id: 5, subjectKind: 'WORKFORCE_UNIT', reason: 'NEW_REASON', externalXid: 'SUP_ORG_4' }),
];

const response = ({ nodes = DEFECTS, pageInfo = {} } = {}) => ({
  data: {
    group: {
      __typename: 'Group',
      id: 'gid://gitlab/Group/22',
      workforceSyncDefects: {
        __typename: 'WorkforceSyncDefectConnection',
        nodes,
        pageInfo: {
          __typename: 'PageInfo',
          hasNextPage: false,
          hasPreviousPage: false,
          startCursor: 'start',
          endCursor: 'end',
          ...pageInfo,
        },
      },
    },
  },
});

describe('WorkforceSyncDefects', () => {
  let wrapper;
  let queryHandler;

  const createComponent = async ({ handler = jest.fn().mockResolvedValue(response()) } = {}) => {
    queryHandler = handler;

    wrapper = mountExtended(SyncDefects, {
      provide: { groupFullPath: 'toolbox' },
      apolloProvider: createMockApollo([[workforceSyncDefectsQuery, queryHandler]]),
    });

    await waitForPromises();
  };

  const findTable = () => wrapper.findComponent(GlTable);
  const findRows = () => findTable().findAll('tbody tr');
  const findRowTexts = () =>
    findRows().wrappers.map((row) => row.findAll('td').wrappers.map((cell) => cell.text()));
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);
  const findFilter = () => wrapper.findComponent(GlCollapsibleListbox);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findRetryButton = () => wrapper.findByRole('button', { name: 'Try again' });

  it('requests the first page of the defects of the group', async () => {
    await createComponent();

    expect(queryHandler).toHaveBeenCalledWith({
      fullPath: 'toolbox',
      subjectKind: null,
      first: 20,
    });
  });

  it('lists each defect with its type, reason and location', async () => {
    await createComponent();

    expect(findRowTexts()).toEqual([
      ['Person', 'Duplicate email', '100005'],
      ['Person', 'No ID', 'Row 12'],
      ['Membership', 'No unit', 'Person 1001'],
      ['Membership', 'Unit not found', 'Person 1001, workforce unit SUP_ORG_9'],
      ['Workforce unit', 'NEW_REASON', 'SUP_ORG_4'],
    ]);
  });

  it('shows identifiers with special characters as they are in the report', async () => {
    const nodes = [
      defect({ id: 1, subjectKind: 'PERSON', reason: 'MISSING_NAME', externalXid: "O'Brien & Co" }),
      defect({
        id: 2,
        subjectKind: 'MEMBERSHIP',
        reason: 'UNIT_NOT_FOUND',
        externalXid: "O'Brien",
        relatedXid: 'R&D <EMEA>',
      }),
    ];

    await createComponent({ handler: jest.fn().mockResolvedValue(response({ nodes })) });

    expect(findRowTexts().map((row) => row[2])).toEqual([
      "O'Brien & Co",
      "Person O'Brien, workforce unit R&D <EMEA>",
    ]);
  });

  it('gives the table an accessible name', async () => {
    await createComponent();

    expect(findTable().attributes('aria-label')).toBe('Sync defects');
  });

  it('labels the filter', async () => {
    await createComponent();

    const labelId = findFilter().props('toggleAriaLabelledBy');

    expect(wrapper.find(`#${labelId}`).text()).toBe('Filter by type');
  });

  describe('when the latest sync left no defects', () => {
    beforeEach(() =>
      createComponent({ handler: jest.fn().mockResolvedValue(response({ nodes: [] })) }),
    );

    it('shows an empty message', () => {
      expect(findTable().text()).toContain('The latest sync found no defects.');
    });

    it('does not show pagination', () => {
      expect(findPagination().exists()).toBe(false);
    });
  });

  describe('when a subject kind is selected', () => {
    beforeEach(async () => {
      await createComponent();

      findFilter().vm.$emit('select', 'MEMBERSHIP');
      await waitForPromises();
    });

    it('requests the first page of the defects of that kind', () => {
      expect(queryHandler).toHaveBeenLastCalledWith({
        fullPath: 'toolbox',
        subjectKind: 'MEMBERSHIP',
        first: 20,
      });
    });
  });

  describe('when there are more pages', () => {
    beforeEach(() =>
      createComponent({
        handler: jest
          .fn()
          .mockResolvedValue(response({ pageInfo: { hasNextPage: true, hasPreviousPage: true } })),
      }),
    );

    it('requests the next page', async () => {
      findPagination().vm.$emit('next', 'end');
      await waitForPromises();

      expect(queryHandler).toHaveBeenLastCalledWith({
        fullPath: 'toolbox',
        subjectKind: null,
        first: 20,
        after: 'end',
      });
    });

    it('requests the previous page', async () => {
      findPagination().vm.$emit('prev', 'start');
      await waitForPromises();

      expect(queryHandler).toHaveBeenLastCalledWith({
        fullPath: 'toolbox',
        subjectKind: null,
        last: 20,
        before: 'start',
      });
    });

    it('returns to the first page when a subject kind is selected', async () => {
      findPagination().vm.$emit('next', 'end');
      await waitForPromises();
      findFilter().vm.$emit('select', 'PERSON');
      await waitForPromises();

      expect(queryHandler).toHaveBeenLastCalledWith({
        fullPath: 'toolbox',
        subjectKind: 'PERSON',
        first: 20,
      });
    });
  });

  describe('when the request fails', () => {
    const error = new Error('GraphQL error');

    beforeEach(() =>
      createComponent({
        handler: jest.fn().mockRejectedValueOnce(error).mockResolvedValue(response()),
      }),
    );

    it('shows an error instead of the table', () => {
      expect(findAlert().text()).toContain('Could not load the sync defects.');
      expect(findTable().exists()).toBe(false);
    });

    it('reports the error', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });

    it('loads the defects again when the user tries again', async () => {
      await findRetryButton().trigger('click');
      await waitForPromises();

      expect(findAlert().exists()).toBe(false);
      expect(findRows()).toHaveLength(DEFECTS.length);
    });
  });

  describe('when the request for another page fails', () => {
    beforeEach(async () => {
      await createComponent({
        handler: jest
          .fn()
          .mockResolvedValueOnce(response({ pageInfo: { hasNextPage: true } }))
          .mockRejectedValue(new Error('GraphQL error')),
      });

      findPagination().vm.$emit('next', 'end');
      await waitForPromises();
    });

    it('shows the error without pagination', () => {
      expect(findAlert().exists()).toBe(true);
      expect(findPagination().exists()).toBe(false);
    });

    it('requests the same page when the user tries again', async () => {
      await findRetryButton().trigger('click');
      await waitForPromises();

      expect(queryHandler).toHaveBeenCalledTimes(3);
      expect(queryHandler).toHaveBeenLastCalledWith({
        fullPath: 'toolbox',
        subjectKind: null,
        first: 20,
        after: 'end',
      });
    });
  });
});
