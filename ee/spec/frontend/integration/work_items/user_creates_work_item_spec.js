import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { screen, within } from '@testing-library/vue';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import {
  waitForAssertion,
  waitAndSetValue,
  waitForElement,
  waitAndClick,
  getText,
} from 'ee_jest/integration/helpers/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  RELATED_ITEM_SHORT_REFERENCE,
  workItemRelatedItem as workItemRelatedItemVariants,
  projectMilestones as projectMilestonesVariants,
  MARKUP_MILESTONE_TITLE,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  createPortalElement,
  firstLabel,
  startEditing,
  closeListbox,
} from 'ee_jest/integration/work_items/test_helpers';
import { mountWorkItemCreatePage } from 'ee_jest/integration/work_items/test_setup';
import { capturedRequests, lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';

Vue.use(VueApollo);

describe('Work items - create from new page', () => {
  // Polled after the create, so found by test ID: a role query computes every heading's name.
  const findTitles = () =>
    screen.queryAllByTestId('work-item-title').map((title) => getText(title));

  beforeAll(() => {
    createPortalElement();
  });

  beforeEach(async () => {
    await apolloProvider.defaultClient.cache.reset();
  });

  describe('with the default form', () => {
    setupBeforeEach(() => mountWorkItemCreatePage());

    it('renders expected widgets for an issue', () => {
      expect(screen.queryByTestId('work-item-title-input')).not.toBe(null);
      expect(screen.queryByTestId('work-item-description-wrapper')).not.toBe(null);
      expect(screen.queryByTestId('work-item-assignees')).not.toBe(null);
      expect(screen.queryByTestId('work-item-labels')).not.toBe(null);
      expect(screen.queryByTestId('work-item-milestone')).not.toBe(null);
    });

    it('supports label keyboard shortcut', async () => {
      const labelsWidget = screen.queryByTestId('work-item-labels');
      expect(labelsWidget).not.toBe(null);

      const editButton = labelsWidget.querySelector('[data-testid="edit-button"]');
      expect(editButton).not.toBe(null);

      document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'l', bubbles: true }));

      await waitForAssertion(() => {
        const dropdown = document.querySelector('.gl-new-dropdown-panel');
        expect(dropdown).not.toBe(null);
      });
    });

    it('creates work item with title', async () => {
      const findTitleInput = () => screen.queryByTestId('work-item-title-input');
      await waitAndSetValue(findTitleInput, 'New test issue');

      const createButton = screen.queryByRole('button', { name: /create issue/i });
      expect(createButton).not.toBe(null);
      createButton.click();

      await waitForAssertion(() => {
        const variables = lastRequestVariables('createWorkItem');
        expect(variables).toMatchObject({
          input: expect.objectContaining({
            title: 'New test issue',
          }),
        });
      });

      await waitForAssertion(() => {
        expect(findTitles()).toContain('New test issue');
      });
    });
  });

  describe('when opened from a related issue', () => {
    const relatedIssue = workItemRelatedItemVariants.BASE.data.workItem;

    setupBeforeEach(async () => {
      setQueryVariant(workItemRelatedItemVariants).inCurrentNamespace();
      await mountWorkItemCreatePage({ relatedIssueId: getIdFromGraphQLId(relatedIssue.id) });
      await screen.findByTestId('relates-to-checkbox');
    });

    it('links the new work item to the issue it was opened from', async () => {
      const relatesTo = within(screen.getByTestId('relates-to-checkbox').parentElement);
      const checkbox = relatesTo.getByRole('checkbox', {
        name: `Mark this item as related to: issue ${RELATED_ITEM_SHORT_REFERENCE}`,
      });
      expect(checkbox.checked).toBe(true);
      expect(relatesTo.getByRole('link', { name: RELATED_ITEM_SHORT_REFERENCE })).not.toBe(null);

      await waitAndSetValue(() => screen.queryByTestId('work-item-title-input'), 'New test issue');
      screen.getByRole('button', { name: /create issue/i }).click();

      await waitForAssertion(() => {
        expect(findTitles()).toContain('New test issue');
      });

      expect(capturedRequests.createWorkItem).toHaveLength(1);
      expect(lastRequestVariables('createWorkItem').input).toMatchObject({
        title: 'New test issue',
        linkedItemsWidget: { workItemsIds: [relatedIssue.id] },
      });
    });
  });

  describe('labels', () => {
    const findLabelsWidget = () => screen.queryByTestId('work-item-labels');
    const findLabelOption = () => {
      const widget = findLabelsWidget();
      return widget ? within(widget).queryByRole('option', { name: firstLabel.title }) : null;
    };
    const findSelectedLabel = () => findLabelsWidget()?.querySelector('.gl-label') ?? null;

    describe('when a label is selected', () => {
      setupBeforeEach(async () => {
        await mountWorkItemCreatePage();

        await startEditing(findLabelsWidget);
        (await waitForElement(findLabelOption)).click();
        closeListbox(findLabelsWidget);

        await waitForElement(findSelectedLabel);
      });

      it('removes the label when it is deselected in the dropdown', async () => {
        expect(findSelectedLabel().textContent).toContain(firstLabel.title);

        await startEditing(findLabelsWidget);
        (await waitForElement(findLabelOption)).click();
        closeListbox(findLabelsWidget);

        await waitForAssertion(() => {
          expect(findLabelsWidget().textContent).toContain('None');
        });
        expect(findSelectedLabel()).toBe(null);
      });

      it('creates the work item with the selected label', async () => {
        await waitAndSetValue(
          () => screen.queryByTestId('work-item-title-input'),
          'New test issue',
        );
        screen.getByRole('button', { name: /create issue/i }).click();

        await waitForAssertion(() => {
          expect(findTitles()).toContain('New test issue');
        });

        expect(lastRequestVariables('createWorkItem').input).toMatchObject({
          labelsWidget: { labelIds: [firstLabel.id] },
        });
      });
    });
  });

  describe('milestone', () => {
    const findMilestoneWidget = () => screen.queryByTestId('work-item-milestone');
    const findMilestoneOption = () => {
      const widget = findMilestoneWidget();
      return (
        (widget ? within(widget).queryAllByRole('option') : []).find(
          (option) => getText(option) === MARKUP_MILESTONE_TITLE,
        ) ?? null
      );
    };

    describe('when a milestone title contains markup', () => {
      setupBeforeEach(async () => {
        setQueryVariant(projectMilestonesVariants).withMarkup();
        await mountWorkItemCreatePage();
      });

      it('renders the title as text', async () => {
        await startEditing(findMilestoneWidget);
        await waitAndClick(findMilestoneOption);

        await waitForAssertion(() => {
          const link = within(findMilestoneWidget()).queryByRole('link');
          expect(link && getText(link)).toBe(MARKUP_MILESTONE_TITLE);
        });
      });
    });
  });
});
