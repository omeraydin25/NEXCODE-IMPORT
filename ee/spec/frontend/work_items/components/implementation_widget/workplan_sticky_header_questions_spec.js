import { GlIcon } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import WorkplanStickyHeaderQuestions from 'ee/work_items/components/implementation_widget/workplan_sticky_header_questions.vue';
import WorkplanQuestionNavigator from 'ee/work_items/components/implementation_widget/workplan_question_navigator.vue';
import WorkplanQuestionsMenu from 'ee/work_items/components/implementation_widget/workplan_questions_menu.vue';
import workItemAgentPlanQuery from 'ee/work_items/graphql/work_item_agent_plan.query.graphql';
import { buildAgentPlanWidgetMock } from 'ee_jest/work_items/mock_data';

Vue.use(VueApollo);

describe('WorkplanStickyHeaderQuestions', () => {
  let wrapper;

  const workItemId = 'gid://gitlab/WorkItem/1';
  const questionNodes = [
    {
      __typename: 'WorkItemAgentPlanQuestion',
      noteId: 'gid://gitlab/DiscussionNote/1',
      answered: false,
      userPermissions: { __typename: 'NotePermissions', resolveNote: true },
    },
    {
      __typename: 'WorkItemAgentPlanQuestion',
      noteId: 'gid://gitlab/DiscussionNote/2',
      answered: false,
      userPermissions: { __typename: 'NotePermissions', resolveNote: true },
    },
  ];

  // Stands in for the Workplan widget, which is what fetches the plan this component reads.
  const cacheWorkplan = (apolloProvider, workplan = {}) => {
    const agentPlan = buildAgentPlanWidgetMock({
      generationStatus: 'NEEDS_INPUT',
      openQuestionsCount: 2,
      questions: { __typename: 'WorkItemAgentPlanQuestionConnection', nodes: questionNodes },
      ...workplan,
    });

    apolloProvider.clients.defaultClient.cache.writeQuery({
      query: workItemAgentPlanQuery,
      variables: { id: workItemId },
      data: {
        workItem: {
          __typename: 'WorkItem',
          id: workItemId,
          iid: '1',
          features: { __typename: 'WorkItemFeatures', agentPlan },
        },
      },
    });
  };

  const createComponent = async ({ workplan, canUpdate = true, canRunWorkplan = true } = {}) => {
    const apolloProvider = createMockApollo();
    if (workplan) {
      cacheWorkplan(apolloProvider, workplan);
    }

    wrapper = shallowMountExtended(WorkplanStickyHeaderQuestions, {
      apolloProvider,
      propsData: {
        workItemId,
        workItemIid: '1',
        workItemFullPath: 'group/project',
        canUpdate,
        canRunWorkplan,
      },
    });
    await waitForPromises();
  };

  const findQuestions = () => wrapper.findByTestId('sticky-header-workplan-questions');
  const findQuestionsMenu = () => wrapper.findComponent(WorkplanQuestionsMenu);

  describe('when the cached run is awaiting input with open questions', () => {
    beforeEach(async () => {
      await createComponent({ workplan: {} });
    });

    it('renders the awaiting-input icon', () => {
      expect(findQuestions().findComponent(GlIcon).props()).toMatchObject({
        name: 'status',
        variant: 'warning',
      });
    });

    it('renders the count, described for screen readers', () => {
      expect(wrapper.findByTestId('sticky-header-open-questions-count').text()).toBe('2');
      expect(findQuestions().text()).toContain('Awaiting input (2 questions)');
    });

    it('renders the navigator with the questions for the sticky header', () => {
      expect(wrapper.findComponent(WorkplanQuestionNavigator).props()).toMatchObject({
        questions: questionNodes,
        surface: 'sticky_header',
      });
    });

    it('renders the menu with the work item and its questions', () => {
      expect(findQuestionsMenu().props()).toEqual({
        workItemId,
        workItemIid: '1',
        workItemFullPath: 'group/project',
        questions: questionNodes,
      });
    });

    it('emits questions-resolved when the menu resolves the questions', () => {
      findQuestionsMenu().vm.$emit('resolved');

      expect(wrapper.emitted('questions-resolved')).toHaveLength(1);
    });
  });

  describe('when the user cannot resolve the open questions', () => {
    beforeEach(async () => {
      await createComponent({
        workplan: {
          questions: {
            __typename: 'WorkItemAgentPlanQuestionConnection',
            nodes: questionNodes.map((node) => ({
              ...node,
              userPermissions: { __typename: 'NotePermissions', resolveNote: false },
            })),
          },
        },
      });
    });

    it('still renders the questions', () => {
      expect(findQuestions().exists()).toBe(true);
    });

    it('does not render the menu', () => {
      expect(findQuestionsMenu().exists()).toBe(false);
    });
  });

  describe('when the workplan cannot run', () => {
    beforeEach(async () => {
      await createComponent({ workplan: {}, canRunWorkplan: false });
    });

    it('does not render the menu', () => {
      expect(findQuestionsMenu().exists()).toBe(false);
    });
  });

  describe('when the user cannot update the work item', () => {
    beforeEach(async () => {
      await createComponent({ workplan: {}, canUpdate: false });
    });

    it('still renders the questions', () => {
      expect(findQuestions().exists()).toBe(true);
    });

    it('does not render the menu', () => {
      expect(findQuestionsMenu().exists()).toBe(false);
    });
  });

  it.each`
    scenario                        | workplan
    ${'the run is generating'}      | ${{ generationStatus: 'GENERATING' }}
    ${'every question is answered'} | ${{ openQuestionsCount: 0 }}
    ${'no plan is cached'}          | ${undefined}
  `('renders nothing when $scenario', async ({ workplan }) => {
    await createComponent({ workplan });

    expect(findQuestions().exists()).toBe(false);
  });
});
