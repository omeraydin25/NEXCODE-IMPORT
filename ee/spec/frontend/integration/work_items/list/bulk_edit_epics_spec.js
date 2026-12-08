import groupLabels from 'test_fixtures/graphql/work_items/integration/group_labels.query.graphql.json';
import { restWorkItemsList } from 'ee_jest/integration/work_items/fixture_variants';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import {
  getText,
  screen,
  waitAndClick,
  waitForAssertion,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  expectListRequestParams,
  mountListWithQuery,
  useFilterSpec,
  useListFixture,
} from './filter_shared_test_helpers';

const EPICS = restWorkItemsList.GROUP_EPICS;
const EPIC_TYPE_ID = String(EPICS[0].work_item_type.id);
const DOING_LABEL_ID = groupLabels.data.namespace.labels.nodes.find(
  ({ title }) => title === 'Doing',
).id;

const findLabelChips = () =>
  [...document.querySelectorAll('.issuable-list .gl-label')].map((el) => getText(el));

const findAddLabels = () => screen.queryByTestId('bulk-edit-add-labels');
// Disabled until the selection reaches the sidebar, and a click on it then does nothing.
const findAddLabelsToggle = () => {
  const toggle = within(findAddLabels()).queryByTestId('base-dropdown-toggle');
  return toggle?.getAttribute('aria-disabled') === 'true' ? null : toggle;
};

describe('Work items list - bulk edit labels (epics)', () => {
  useFilterSpec();

  // The epics page (group_epics_path) redirects to the group list filtered to the Epic type.
  setupBeforeEach(async () => {
    useListFixture('GROUP_EPICS');
    mountListWithQuery(`?type[]=${EPIC_TYPE_ID}`, { isGroup: true });

    await waitAndClick(() => screen.queryByTestId('bulk-edit-start-button'));
    expectListRequestParams({ 'work_item_type_ids[]': EPIC_TYPE_ID });
  });

  it('adds a label to every epic picked with select all', async () => {
    await waitAndClick(() => screen.queryByRole('checkbox', { name: 'Select all' }));
    await waitAndClick(findAddLabelsToggle);
    await waitAndClick(() => within(findAddLabels()).queryByRole('option', { name: 'Doing' }));

    useListFixture('AFTER_ADD_DOING_TO_EPICS');
    await waitAndClick(() => screen.queryByRole('button', { name: 'Update selected' }));

    await waitForAssertion(() => {
      expect(findLabelChips()).toEqual(EPICS.map(() => 'Doing'));
    });
    const { input } = lastRequestVariables('workItemBulkUpdate');
    expect(input.ids.sort()).toEqual(EPICS.map(({ global_id: id }) => id).sort());
    expect(input.labelsWidget).toEqual({ addLabelIds: [DOING_LABEL_ID], removeLabelIds: [] });
  });
});
