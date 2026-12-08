import { GlBadge } from '@gitlab/ui';
import getAgentFlowLinkedItemsFixture from 'test_fixtures/graphql/ai/duo_agents_platform/get_agent_flow_linked_items.query.graphql.json';
import getAgentFlowLinkedItemsTriggeredNoteFixture from 'test_fixtures/graphql/ai/duo_agents_platform/get_agent_flow_linked_items_triggered_note.query.graphql.json';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import waitForPromises from 'helpers/wait_for_promises';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import AgentFlowLinkedItems from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_linked_items.vue';
import { AGENTS_PLATFORM_SHOW_ROUTE } from 'ee/ai/duo_agents_platform/router/constants';

import { mockWorkItem, mockMergeRequest, mockFlowTrigger } from 'ee_jest/ai/mocks';

const linkedItemsNode = getAgentFlowLinkedItemsFixture.data.duoWorkflowWorkflows.edges[0].node;
const fixtureWorkItemLinks = linkedItemsNode.workItemLinks.nodes;
const fixtureMergeRequestLinks = linkedItemsNode.mergeRequestLinks.nodes;
const fixtureNoteLinks = linkedItemsNode.noteLinks.nodes;
const fixturePipelineLinks = linkedItemsNode.pipelineLinks.nodes;
const fixtureWorkflowLinks = linkedItemsNode.workflowLinks.nodes;
const fixtureTriggeredNoteLinks =
  getAgentFlowLinkedItemsTriggeredNoteFixture.data.duoWorkflowWorkflows.edges[0].node.noteLinks
    .nodes;

const sourceWorkItem = fixtureWorkItemLinks.find(({ linkType }) => linkType === 'SOURCE').workItem;
const createdWorkItem = fixtureWorkItemLinks.find(
  ({ linkType }) => linkType === 'CREATED',
).workItem;
const createdMergeRequest = fixtureMergeRequestLinks[0].mergeRequest;
const createdNote = fixtureNoteLinks[0].note;
const triggeredNote = fixtureTriggeredNoteLinks[0].note;
const { pipeline } = fixturePipelineLinks[0];
const pipelineId = getIdFromGraphQLId(pipeline.id);
const { linkedWorkflow } = fixtureWorkflowLinks[0];
const linkedWorkflowId = getIdFromGraphQLId(linkedWorkflow.id);

describe('AgentFlowLinkedItems', () => {
  let wrapper;
  let mockRouter;

  beforeEach(() => {
    mockRouter = { push: jest.fn() };
  });

  const createComponent = ({ props = {}, provide = {} } = {}) => {
    wrapper = shallowMountExtended(AgentFlowLinkedItems, {
      propsData: {
        workItemLinks: fixtureWorkItemLinks,
        mergeRequestLinks: fixtureMergeRequestLinks,
        noteLinks: fixtureNoteLinks,
        pipelineLinks: fixturePipelineLinks,
        ...props,
      },
      provide: {
        isSidePanelView: false,
        ...provide,
      },
      directives: {
        GlResizeObserver: createMockDirective('gl-resize-observer'),
      },
      mocks: { $router: mockRouter },
    });
  };

  const findSection = () => wrapper.findByTestId('linked-items-section');
  const findHeading = () => wrapper.findByTestId('linked-items-heading');
  const findCount = () => wrapper.findByTestId('linked-items-count');
  const findSourceBadges = () =>
    wrapper.findByTestId('linked-items-source').findAllComponents(GlBadge);
  const findCreatedBadges = () =>
    wrapper.findByTestId('linked-items-created').findAllComponents(GlBadge);

  describe('when there are linked items', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the section with the total item count', () => {
      expect(findSection().exists()).toBe(true);
      expect(findCount().text()).toBe('5 items');
    });

    it('renders the heading as an h2', () => {
      expect(findHeading().element.tagName).toBe('H2');
    });

    it('renders source work items and pipelines as badges', () => {
      const badges = findSourceBadges();

      expect(badges).toHaveLength(2);
      expect(badges.at(0).text()).toBe(`${sourceWorkItem.reference} ${sourceWorkItem.title}`);
      expect(badges.at(0).props('icon')).toBe('work-item-issue');
      expect(badges.at(0).attributes('href')).toBe(sourceWorkItem.webPath);
      expect(badges.at(1).text()).toBe(`#${pipelineId} ${pipeline.name}`);
      expect(badges.at(1).props('icon')).toBe('pipeline');
      expect(badges.at(1).attributes('href')).toBe(pipeline.path);
    });

    it('renders created work items, merge requests, and notes as badges', () => {
      const badges = findCreatedBadges();

      expect(badges).toHaveLength(3);
      expect(badges.at(0).text()).toBe(`${createdWorkItem.reference} ${createdWorkItem.title}`);
      expect(badges.at(0).props('icon')).toBe('work-item-task');
      expect(badges.at(1).text()).toBe(
        `${createdMergeRequest.reference} ${createdMergeRequest.title}`,
      );
      expect(badges.at(1).props('icon')).toBe('git-merge');
      expect(badges.at(1).attributes('href')).toBe(createdMergeRequest.webPath);
      expect(badges.at(2).text()).toBe(`Note on ${createdNote.discussion.noteable.reference}`);
      expect(badges.at(2).props('icon')).toBe('comment');
      expect(badges.at(2).attributes('href')).toBe(createdNote.url);
    });
  });

  describe('when in side panel view', () => {
    beforeEach(() => {
      createComponent({ provide: { isSidePanelView: true } });
    });

    it('renders the heading as an h4', () => {
      expect(findHeading().element.tagName).toBe('H4');
    });
  });

  describe.each`
    triggerSource  | icon                | text
    ${'SCHEDULED'} | ${'clock'}          | ${'Schedule: Nightly dependency audit'}
    ${'SYSTEM'}    | ${'trigger-source'} | ${'Trigger: Nightly dependency audit'}
  `(
    'when the session was started by a $triggerSource flow trigger',
    ({ triggerSource, icon, text }) => {
      beforeEach(() => {
        createComponent({ props: { triggerSource, flowTrigger: mockFlowTrigger } });
      });

      it('renders the flow trigger linked to the automation before the other source items', () => {
        const badges = findSourceBadges();

        expect(findCount().text()).toBe('6 items');
        expect(badges).toHaveLength(3);
        expect(badges.at(0).text()).toBe(text);
        expect(badges.at(0).props('icon')).toBe(icon);
        expect(badges.at(0).attributes('href')).toBe(
          '/gitlab-org/test-project/-/automate/triggers/7',
        );
        expect(badges.at(1).text()).toBe(`${sourceWorkItem.reference} ${sourceWorkItem.title}`);
      });
    },
  );

  it('does not render a flow trigger badge when the trigger is deleted or not readable', () => {
    createComponent({ props: { triggerSource: 'SCHEDULED', flowTrigger: null } });

    expect(findCount().text()).toBe('5 items');
    expect(findSourceBadges()).toHaveLength(2);
    expect(findSourceBadges().at(0).text()).toBe(
      `${sourceWorkItem.reference} ${sourceWorkItem.title}`,
    );
  });

  it('renders the unescaped trigger name without a link when the trigger has no namespace', () => {
    createComponent({
      props: {
        flowTrigger: { ...mockFlowTrigger, description: 'Audit & fix', project: null, group: null },
      },
    });

    const badge = findSourceBadges().at(0);

    expect(badge.text()).toBe('Trigger: Audit & fix');
    expect(badge.attributes('href')).toBeUndefined();
  });

  it('links a group flow trigger to the group automation', () => {
    createComponent({
      props: {
        flowTrigger: {
          ...mockFlowTrigger,
          project: null,
          group: { id: 'gid://gitlab/Group/1', fullPath: 'gitlab-org' },
        },
      },
    });

    expect(findSourceBadges().at(0).attributes('href')).toBe(
      '/groups/gitlab-org/-/automate/triggers/7',
    );
  });

  describe('when the session was triggered from a comment', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: [],
          noteLinks: fixtureTriggeredNoteLinks,
          pipelineLinks: [],
        },
      });
    });

    it('renders the triggering comment in the source row', () => {
      const badge = findSourceBadges().at(0);

      expect(findSourceBadges()).toHaveLength(1);
      expect(badge.text()).toBe(`Note on ${triggeredNote.discussion.noteable.reference}`);
      expect(badge.props('icon')).toBe('comment');
      expect(badge.attributes('href')).toBe(triggeredNote.url);
    });
  });

  describe('when the session was triggered from a pipeline', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: [],
          noteLinks: [],
          pipelineLinks: fixturePipelineLinks,
        },
      });
    });

    it('renders the triggering pipeline in the source row', () => {
      const badge = findSourceBadges().at(0);

      expect(findSourceBadges()).toHaveLength(1);
      expect(badge.text()).toBe(`#${pipelineId} ${pipeline.name}`);
      expect(badge.props('icon')).toBe('pipeline');
      expect(badge.attributes('href')).toBe(pipeline.path);
    });
  });

  describe('when the session was restarted from another session', () => {
    const findSessionBadge = () => findSourceBadges().at(2);

    beforeEach(() => {
      createComponent({ props: { workflowLinks: fixtureWorkflowLinks } });
    });

    it('renders the source session after the other source items', () => {
      const badges = findSourceBadges();

      expect(badges).toHaveLength(3);
      expect(badges.at(0).text()).toBe(`${sourceWorkItem.reference} ${sourceWorkItem.title}`);
      expect(badges.at(1).text()).toBe(`#${pipelineId} ${pipeline.name}`);
      expect(findSessionBadge().text()).toBe(`${linkedWorkflow.title} #${linkedWorkflowId}`);
      expect(findSessionBadge().props('icon')).toBe('tanuki-ai');
      expect(findSessionBadge().attributes('href')).toBe(linkedWorkflow.webPath);
    });

    it('opens the source session with the router on a plain click', async () => {
      const event = { metaKey: false, ctrlKey: false, shiftKey: false, preventDefault: jest.fn() };
      await findSessionBadge().vm.$emit('click', event);

      expect(event.preventDefault).toHaveBeenCalledTimes(1);
      expect(mockRouter.push).toHaveBeenCalledWith({
        name: AGENTS_PLATFORM_SHOW_ROUTE,
        params: { id: linkedWorkflowId },
      });
    });

    describe.each(['metaKey', 'ctrlKey', 'shiftKey', 'altKey'])(
      'when %s is pressed',
      (modifier) => {
        let event;

        beforeEach(async () => {
          event = {
            metaKey: false,
            ctrlKey: false,
            shiftKey: false,
            [modifier]: true,
            preventDefault: jest.fn(),
          };
          await findSessionBadge().vm.$emit('click', event);
        });

        it('leaves the default alone, so the browser handles the click', () => {
          expect(event.preventDefault).not.toHaveBeenCalled();
        });

        it('does not navigate with the router', () => {
          expect(mockRouter.push).not.toHaveBeenCalled();
        });
      },
    );

    describe('when another source item is clicked', () => {
      let event;

      beforeEach(async () => {
        event = { metaKey: false, ctrlKey: false, shiftKey: false, preventDefault: jest.fn() };
        await findSourceBadges().at(0).vm.$emit('click', event);
      });

      it('follows the href', () => {
        expect(event.preventDefault).not.toHaveBeenCalled();
        expect(mockRouter.push).not.toHaveBeenCalled();
      });
    });
  });

  describe('when the source session is not readable', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: [],
          noteLinks: [],
          pipelineLinks: [],
          workflowLinks: [{ ...fixtureWorkflowLinks[0], linkedWorkflow: null }],
        },
      });
    });

    it('does not render the linked items section', () => {
      expect(findSection().exists()).toBe(false);
    });
  });

  describe('when a pipeline is linked as created', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: [],
          noteLinks: [],
          pipelineLinks: [{ ...fixturePipelineLinks[0], linkType: 'CREATED' }],
        },
      });
    });

    it('renders the pipeline in the created row', () => {
      expect(findCreatedBadges()).toHaveLength(1);
      expect(findCreatedBadges().at(0).text()).toBe(`#${pipelineId} ${pipeline.name}`);
    });
  });

  describe('when the triggering pipeline has no name', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: [],
          noteLinks: [],
          pipelineLinks: [{ ...fixturePipelineLinks[0], pipeline: { ...pipeline, name: null } }],
        },
      });
    });

    it('falls back to the pipeline reference alone', () => {
      expect(findSourceBadges().at(0).text()).toBe(`#${pipelineId}`);
    });
  });

  describe('when badges overflow the first row in the side panel', () => {
    const findToggleButton = () => wrapper.findComponentByTestId('linked-items-created-toggle');

    const mockLayout = ({ firstRowCount, badgeRight = 100, containerRight = 1000 }) => {
      const container = wrapper.findByTestId('linked-items-created').element;
      container.getBoundingClientRect = () => ({ right: containerRight });
      Array.from(container.children).forEach((child, index) => {
        Object.defineProperty(child, 'offsetTop', {
          value: index < firstRowCount ? 0 : 24,
          configurable: true,
        });
        // eslint-disable-next-line no-param-reassign
        child.getBoundingClientRect = () => ({ right: badgeRight });
      });
    };

    const triggerResize = async () => {
      getBinding(findSection().element, 'gl-resize-observer').value();
      await waitForPromises();
    };

    beforeEach(async () => {
      createComponent({ provide: { isSidePanelView: true } });
      await waitForPromises();
      mockLayout({ firstRowCount: 1 });
      await triggerResize();
    });

    it('collapses the overflowing badges behind the toggle button', () => {
      const badges = findCreatedBadges();

      expect(findToggleButton().text()).toBe('+2 more');
      expect(findToggleButton().attributes('aria-expanded')).toBe('false');
      expect(badges.at(0).isVisible()).toBe(true);
      expect(badges.at(1).isVisible()).toBe(false);
      expect(badges.at(2).isVisible()).toBe(false);
    });

    describe('when the toggle button is clicked', () => {
      beforeEach(async () => {
        await findToggleButton().vm.$emit('click');
      });

      it('shows all badges behind a show less button', () => {
        const badges = findCreatedBadges();

        expect(badges.at(1).isVisible()).toBe(true);
        expect(badges.at(2).isVisible()).toBe(true);
        expect(findToggleButton().text()).toBe('Show less');
        expect(findToggleButton().attributes('aria-expanded')).toBe('true');
      });

      describe('when the toggle button is clicked again', () => {
        beforeEach(async () => {
          await findToggleButton().vm.$emit('click');
        });

        it('collapses the overflowing badges again', () => {
          expect(findCreatedBadges().at(1).isVisible()).toBe(false);
          expect(findToggleButton().text()).toBe('+2 more');
        });
      });

      describe('when a re-measure finds that all badges fit', () => {
        beforeEach(async () => {
          mockLayout({ firstRowCount: Infinity });
          await triggerResize();
        });

        it('removes the toggle button and keeps all badges visible', () => {
          expect(findCreatedBadges().at(2).isVisible()).toBe(true);
          expect(findToggleButton().exists()).toBe(false);
        });
      });
    });

    describe('when the last fitting badge leaves no room for the toggle button', () => {
      beforeEach(async () => {
        mockLayout({ firstRowCount: 2, badgeRight: 950 });
        await triggerResize();
      });

      it('hides the last fitting badge to make room', () => {
        expect(findToggleButton().text()).toBe('+2 more');
        expect(findCreatedBadges().at(1).isVisible()).toBe(false);
      });
    });

    describe('when the linked items change', () => {
      it('re-measures the rows', async () => {
        expect(findToggleButton().text()).toBe('+2 more');

        mockLayout({ firstRowCount: Infinity });
        await wrapper.setProps({ noteLinks: [] });
        await waitForPromises();

        expect(findToggleButton().exists()).toBe(false);
      });
    });
  });

  describe('in full page view', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows all badges without a show-more button', () => {
      expect(findCreatedBadges().at(1).isVisible()).toBe(true);
      expect(wrapper.findByTestId('linked-items-created-show-more').exists()).toBe(false);
    });
  });

  describe('when a note has no resolvable noteable', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: [],
          pipelineLinks: [],
          noteLinks: [
            {
              linkType: 'CREATED',
              note: {
                id: 'gid://gitlab/Note/60',
                url: 'https://gitlab.com/gitlab-org/test-project/-/snippets/1#note_60',
                discussion: null,
              },
            },
          ],
        },
      });
    });

    it('falls back to a generic note label', () => {
      expect(findCreatedBadges().at(0).text()).toBe('Note');
    });
  });

  describe('when there are no linked items', () => {
    beforeEach(() => {
      createComponent({
        props: { workItemLinks: [], mergeRequestLinks: [], noteLinks: [], pipelineLinks: [] },
      });
    });

    it('does not render the section', () => {
      expect(findSection().exists()).toBe(false);
    });
  });

  describe('when there are no source links but legacy associations exist', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: fixtureMergeRequestLinks,
          noteLinks: [],
          pipelineLinks: [],
          workItem: mockWorkItem,
          mergeRequest: mockMergeRequest,
        },
      });
    });

    it('falls back to the legacy work item and merge request for the source row', () => {
      const badges = findSourceBadges();

      expect(badges).toHaveLength(2);
      expect(badges.at(0).text()).toBe('#42 Legacy work item');
      expect(badges.at(0).attributes('href')).toBe('/gitlab-org/test-project/-/work_items/42');
      expect(badges.at(1).text()).toBe('!7 Legacy merge request');
      expect(badges.at(1).attributes('href')).toBe('/gitlab-org/test-project/-/merge_requests/7');
    });
  });

  describe('when source links and legacy associations both exist', () => {
    beforeEach(() => {
      createComponent({
        props: {
          pipelineLinks: [],
          workItem: mockWorkItem,
          mergeRequest: mockMergeRequest,
        },
      });
    });

    it('does not duplicate the source row with legacy items', () => {
      expect(findSourceBadges()).toHaveLength(1);
      expect(findSourceBadges().at(0).text()).toBe(
        `${sourceWorkItem.reference} ${sourceWorkItem.title}`,
      );
    });
  });

  describe('when a row has no items', () => {
    beforeEach(() => {
      createComponent({
        props: {
          workItemLinks: [],
          mergeRequestLinks: fixtureMergeRequestLinks,
          noteLinks: [],
          pipelineLinks: [],
        },
      });
    });

    it('does not render the empty row', () => {
      expect(wrapper.findByTestId('linked-items-source').exists()).toBe(false);
      expect(findCount().text()).toBe('1 item');
    });
  });
});
