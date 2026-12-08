import workItemDevelopmentWithMergeRequest from 'test_fixtures/graphql/work_items/integration/work_item_development_with_merge_request_anonymous_features.query.graphql.json';
import {
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  findActionsDropdown,
  findInDrawer,
  findIssueToEdit,
  findTodosToggle,
  findWorkItemTitle,
  selectIssue,
} from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant, setUserSession } from 'ee_jest/integration/helpers/setup_utils';
import {
  namespaceWorkItemFeatures,
  workItemDevelopmentFeatures,
  workItemMetadata,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

const [{ mergeRequest: linkedMergeRequest }] =
  workItemDevelopmentWithMergeRequest.data.workItem.features.development.closingMergeRequests.nodes;

describe('Work item drawer for a signed-out visitor', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const findNote = () => findInDrawer('note-wrapper');
  const findDevelopmentWidget = () => findInDrawer('work-item-development');
  const findMergeRequestLink = () => findDevelopmentWidget()?.querySelector('li a') ?? null;
  const findChangeTypeAction = () => findInDrawer('change-type-action');

  beforeEach(async () => {
    setUserSession(false);
    setQueryVariant(workItemMetadata).anonymous();
    setQueryVariant(namespaceWorkItemFeatures).anonymous();
    setQueryVariant(workItemDevelopmentFeatures).anonymousWithMergeRequest();

    mountWorkItemsListApp({ router, isSignedIn: false });
    await waitForElement(findIssueToEdit);
    await selectIssue();
    await waitForElement(findWorkItemTitle);
  });

  it('does not render the to-do toggle', () => {
    expect(getText(findWorkItemTitle())).not.toBe('');
    expect(findTodosToggle()).toBe(null);
  });

  it('renders the existing comment', async () => {
    await waitForAssertion(() => {
      expect(getText(findNote())).toContain('Reaction note');
    });
  });

  it('does not offer to change the type', async () => {
    await waitAndClick(findActionsDropdown);

    await waitForAssertion(() => {
      expect(findInDrawer('copy-reference-action')).not.toBe(null);
    });
    expect(findChangeTypeAction()).toBe(null);
  });

  it('links to the merge request in the development widget', async () => {
    const link = await waitForElement(findMergeRequestLink);

    expect(link.getAttribute('href')).toBe(linkedMergeRequest.webUrl);
  });
});
