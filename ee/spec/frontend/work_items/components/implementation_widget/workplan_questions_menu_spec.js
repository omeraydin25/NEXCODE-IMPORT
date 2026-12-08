import { GlDisclosureDropdown } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { stubComponent } from 'helpers/stub_component';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { createAlert } from '~/alert';
import toast from '~/vue_shared/plugins/global_toast';
import workItemNoteQuery from '~/work_items/graphql/notes/work_item_note.query.graphql';
import WorkplanQuestionsMenu from 'ee/work_items/components/implementation_widget/workplan_questions_menu.vue';
import workItemAgentPlanQuery from 'ee/work_items/graphql/work_item_agent_plan.query.graphql';
import { resolveDuoQuestionDecisionOrThrow } from 'ee/work_items/utils/duo_question_decision';
import workItemResolveWorkplanQuestionsMutation from 'ee/work_items/graphql/work_item_resolve_workplan_questions.mutation.graphql';
import workItemResumeWorkplanMutation from 'ee/work_items/graphql/work_item_resume_workplan.mutation.graphql';
import { buildAgentPlanWidgetMock, mockWorkItemCommentNote } from 'ee_jest/work_items/mock_data';

jest.mock('~/alert');
jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('~/vue_shared/plugins/global_toast');
jest.mock('ee/work_items/utils/duo_question_decision', () => ({
  resolveDuoQuestionDecisionOrThrow: jest.fn(),
}));

Vue.use(VueApollo);

describe('WorkplanQuestionsMenu', () => {
  let wrapper;

  const workItemId = 'gid://gitlab/WorkItem/1';
  const workItemIid = '1';
  const workItemFullPath = 'group/project';
  const decisionLogAlert =
    'The questions were resolved, but the decision log could not be updated. Update the decisions from the decision log instead.';
  const questions = [
    { noteId: 'gid://gitlab/DiscussionNote/1', answered: false },
    { noteId: 'gid://gitlab/DiscussionNote/2', answered: true },
    { noteId: 'gid://gitlab/Note/3', answered: false },
  ];

  const resolveResponse = (errors = []) => ({
    data: {
      workItemResolveWorkplanQuestions: {
        __typename: 'WorkItemResolveWorkplanQuestionsPayload',
        workItem: { __typename: 'WorkItem', id: workItemId },
        errors,
      },
    },
  });

  const planResponse = (openQuestionsCount) => ({
    data: {
      workItem: {
        __typename: 'WorkItem',
        id: workItemId,
        iid: '1',
        features: {
          __typename: 'WorkItemFeatures',
          agentPlan: buildAgentPlanWidgetMock({
            generationStatus: 'NEEDS_INPUT',
            openQuestionsCount,
            questions: { __typename: 'WorkItemAgentPlanQuestionConnection', nodes: [] },
          }),
        },
      },
    },
  });

  const buildNote = ({ id, body }) => ({
    ...mockWorkItemCommentNote,
    __typename: 'Note',
    id,
    body,
    bodyHtml: `<p>${body}</p>`,
    imported: false,
    externalAuthor: null,
    lastEditedBy: null,
    awardEmoji: { __typename: 'AwardEmojiConnection', nodes: [] },
    userPermissions: { __typename: 'NotePermissions', adminNote: false, awardEmoji: false },
    systemNoteMetadata: null,
    duoCreatedSession: null,
    duoTriggeredSession: null,
    agentPresence: null,
  });

  const noteResponse = (id) => ({
    data: {
      note: {
        __typename: 'Note',
        id,
        noteableType: 'Issue',
        noteableId: 1,
        discussion: {
          __typename: 'Discussion',
          id: `gid://gitlab/Discussion/${id}`,
          resolved: true,
          resolvable: true,
          resolvedBy: null,
          userPermissions: { __typename: 'DiscussionPermissions', resolveNote: true },
          notes: {
            __typename: 'NoteConnection',
            nodes: [
              buildNote({ id, body: 'Question?' }),
              buildNote({ id: `${id}-reply`, body: 'Reply' }),
            ],
          },
        },
      },
    },
  });

  let resolveHandler;
  let planHandler;
  let noteHandler;
  let resumeHandler;
  let apolloProvider;
  const close = jest.fn();

  const createComponent = () => {
    apolloProvider = createMockApollo([
      [workItemResolveWorkplanQuestionsMutation, resolveHandler],
      [workItemAgentPlanQuery, planHandler],
      [workItemNoteQuery, noteHandler],
      [workItemResumeWorkplanMutation, resumeHandler],
    ]);
    wrapper = shallowMountExtended(WorkplanQuestionsMenu, {
      apolloProvider,
      propsData: { workItemId, workItemIid, workItemFullPath, questions },
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
      stubs: { GlDisclosureDropdown: stubComponent(GlDisclosureDropdown, { methods: { close } }) },
    });
  };

  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const selectResolveAll = () => findDropdown().props('items')[0].action();
  const resolveAll = async () => {
    selectResolveAll();
    await waitForPromises();
  };

  beforeEach(() => {
    resolveHandler = jest.fn().mockResolvedValue(resolveResponse());
    planHandler = jest.fn().mockResolvedValue(planResponse(0));
    noteHandler = jest.fn().mockImplementation(({ id }) => Promise.resolve(noteResponse(id)));
    resumeHandler = jest.fn();
    resolveDuoQuestionDecisionOrThrow.mockResolvedValue(null);
  });

  describe('when rendered', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders a kebab toggle described for screen readers', () => {
      expect(findDropdown().props()).toMatchObject({
        icon: 'ellipsis_v',
        toggleText: 'Question actions',
        textSrOnly: true,
        noCaret: true,
        category: 'tertiary',
        loading: false,
      });
    });

    it('shows the toggle label in a tooltip', () => {
      expect(getBinding(findDropdown().element, 'gl-tooltip').value).toBe('Question actions');
    });

    describe('when the menu is open', () => {
      beforeEach(async () => {
        findDropdown().vm.$emit('shown');
        await nextTick();
      });

      it('hides the tooltip', () => {
        expect(getBinding(findDropdown().element, 'gl-tooltip').value).toBe('');
      });

      describe('when the menu closes', () => {
        beforeEach(async () => {
          findDropdown().vm.$emit('hidden');
          await nextTick();
        });

        it('shows the tooltip again', () => {
          expect(getBinding(findDropdown().element, 'gl-tooltip').value).toBe('Question actions');
        });
      });
    });

    it('offers to resolve all questions', () => {
      expect(findDropdown().props('items')).toEqual([
        expect.objectContaining({
          text: 'Resolve all questions',
          extraAttrs: { 'data-testid': 'resolve-all-questions-item' },
        }),
      ]);
    });
  });

  describe('when resolving all questions', () => {
    beforeEach(() => {
      createComponent();
    });

    it('closes the dropdown at once', () => {
      selectResolveAll();

      expect(close).toHaveBeenCalledTimes(1);
    });

    it('marks the toggle as loading until the request settles', async () => {
      selectResolveAll();
      await nextTick();

      expect(findDropdown().props('loading')).toBe(true);

      await waitForPromises();

      expect(findDropdown().props('loading')).toBe(false);
    });

    it('resolves the questions of the work item in one request', async () => {
      await resolveAll();

      expect(resolveHandler).toHaveBeenCalledTimes(1);
      expect(resolveHandler).toHaveBeenCalledWith({ input: { id: workItemId } });
    });

    it('ignores a second click while the request is in flight', async () => {
      selectResolveAll();
      selectResolveAll();
      await waitForPromises();

      expect(resolveHandler).toHaveBeenCalledTimes(1);
    });

    it('re-reads the plan from the server', async () => {
      await resolveAll();

      expect(planHandler).toHaveBeenCalledWith({ id: workItemId });
    });

    it('writes the re-read plan to the cache, which the Workplan surfaces read', async () => {
      await resolveAll();

      const cached = apolloProvider.clients.defaultClient.readQuery({
        query: workItemAgentPlanQuery,
        variables: { id: workItemId },
      });

      expect(cached.workItem.features.agentPlan.openQuestionsCount).toBe(0);
    });

    it('refreshes the thread of every question that was open', async () => {
      await resolveAll();

      expect(noteHandler).toHaveBeenCalledTimes(2);
      expect(noteHandler).toHaveBeenCalledWith({ id: 'gid://gitlab/DiscussionNote/1' });
      expect(noteHandler).toHaveBeenCalledWith({ id: 'gid://gitlab/Note/3' });
    });

    it('resolves the decision of every resolved question thread', async () => {
      await resolveAll();

      expect(resolveDuoQuestionDecisionOrThrow).toHaveBeenCalledTimes(2);
      expect(resolveDuoQuestionDecisionOrThrow).toHaveBeenCalledWith({
        apolloClient: expect.any(Object),
        fullPath: workItemFullPath,
        workItemIid,
        discussionId: 'gid://gitlab/Discussion/gid://gitlab/DiscussionNote/1',
        questionNote: expect.objectContaining({ body: 'Question?' }),
        replies: [expect.objectContaining({ body: 'Reply' })],
      });
    });

    it('confirms with a toast', async () => {
      await resolveAll();

      expect(toast).toHaveBeenCalledWith('All questions resolved.');
    });

    it('emits resolved', async () => {
      await resolveAll();

      expect(wrapper.emitted('resolved')).toHaveLength(1);
    });

    it('does not resume the flow', async () => {
      await resolveAll();

      expect(resumeHandler).not.toHaveBeenCalled();
    });

    it('does not show an alert', async () => {
      await resolveAll();

      expect(createAlert).not.toHaveBeenCalled();
    });
  });

  describe('when some questions stay open', () => {
    beforeEach(async () => {
      planHandler = jest.fn().mockResolvedValue(planResponse(1));
      createComponent();
      await resolveAll();
    });

    it('says which step to take next', () => {
      expect(createAlert).toHaveBeenCalledWith({
        message:
          'Some questions could not be resolved. Try again, or resolve them in their threads.',
      });
    });

    it('does not confirm with a toast', () => {
      expect(toast).not.toHaveBeenCalled();
    });

    it('does not emit resolved', () => {
      expect(wrapper.emitted('resolved')).toBeUndefined();
    });
  });

  describe('when the plan cannot be re-read', () => {
    beforeEach(async () => {
      planHandler = jest.fn().mockRejectedValue(new Error('Network error'));
      createComponent();
      await resolveAll();
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledTimes(1);
    });

    it('does not emit resolved, since the outcome is unknown', () => {
      expect(wrapper.emitted('resolved')).toBeUndefined();
    });

    it('neither confirms nor alerts', () => {
      expect(toast).not.toHaveBeenCalled();
      expect(createAlert).not.toHaveBeenCalled();
    });
  });

  describe('when a thread fails to refresh', () => {
    beforeEach(async () => {
      noteHandler = jest
        .fn()
        .mockRejectedValueOnce(new Error('Network error'))
        .mockResolvedValue(noteResponse('3'));
      createComponent();
      await resolveAll();
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledTimes(1);
    });

    it('still emits resolved', () => {
      expect(wrapper.emitted('resolved')).toHaveLength(1);
    });

    it('says the decision log is out of sync', () => {
      expect(createAlert).toHaveBeenCalledTimes(1);
      expect(createAlert).toHaveBeenCalledWith({ message: decisionLogAlert });
    });
  });

  describe('when several decisions fail to resolve', () => {
    beforeEach(async () => {
      resolveDuoQuestionDecisionOrThrow.mockRejectedValue(new Error('Network error'));
      createComponent();
      await resolveAll();
    });

    it('reports each error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledTimes(2);
    });

    it('shows a single alert', () => {
      expect(createAlert).toHaveBeenCalledTimes(1);
      expect(createAlert).toHaveBeenCalledWith({ message: decisionLogAlert });
    });

    it('still confirms with a toast and emits resolved', () => {
      expect(toast).toHaveBeenCalledWith('All questions resolved.');
      expect(wrapper.emitted('resolved')).toHaveLength(1);
    });
  });

  describe('when a decision fails to resolve and some questions stay open', () => {
    beforeEach(async () => {
      resolveDuoQuestionDecisionOrThrow.mockRejectedValue(new Error('Network error'));
      planHandler = jest.fn().mockResolvedValue(planResponse(1));
      createComponent();
      await resolveAll();
    });

    it('shows only the alert about the open questions', () => {
      expect(createAlert).toHaveBeenCalledTimes(1);
      expect(createAlert).toHaveBeenCalledWith({
        message:
          'Some questions could not be resolved. Try again, or resolve them in their threads.',
      });
    });
  });

  describe.each`
    scenario                         | mockHandler
    ${'the request fails'}           | ${() => jest.fn().mockRejectedValue(new Error('Network error'))}
    ${'the response returns errors'} | ${() => jest.fn().mockResolvedValue(resolveResponse(['Workplan disabled']))}
  `('when $scenario', ({ mockHandler }) => {
    beforeEach(async () => {
      resolveHandler = mockHandler();
      createComponent();
      await resolveAll();
    });

    it('shows a generic alert and reports the error', () => {
      expect(createAlert).toHaveBeenCalledWith({
        message: 'Could not resolve the questions. Try again.',
        captureError: true,
        error: expect.any(Error),
      });
    });

    it('does not emit resolved', () => {
      expect(wrapper.emitted('resolved')).toBeUndefined();
    });

    it('re-reads neither the plan nor the threads', () => {
      expect(planHandler).not.toHaveBeenCalled();
      expect(noteHandler).not.toHaveBeenCalled();
    });

    it('stops loading', () => {
      expect(findDropdown().props('loading')).toBe(false);
    });
  });
});
