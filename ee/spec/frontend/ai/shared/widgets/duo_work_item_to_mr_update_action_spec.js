import { shallowMount } from '@vue/test-utils';
import DuoWorkItemToMrUpdateAction from 'ee/ai/shared/widgets/duo_work_item_to_mr_update_action.vue';
import DuoWorkflowAction from 'ee/ai/shared/widgets/duo_workflow_action.vue';

describe('DuoWorkItemToMrUpdateAction component', () => {
  let wrapper;

  const openMergeRequest = { iid: '7', state: 'opened', sourceBranch: 'duo/feature-7' };
  const mergedMergeRequest = { iid: '8', state: 'merged', sourceBranch: 'duo/feature-8' };

  const defaultProps = {
    projectPath: 'group/project',
    workItemIid: '42',
    workItemWebUrl: 'http://gdk.test/group/project/-/work_items/42',
    mergeRequests: [mergedMergeRequest, openMergeRequest],
  };

  const createComponent = ({ props = {}, attrs = {}, listeners = {} } = {}) => {
    wrapper = shallowMount(DuoWorkItemToMrUpdateAction, {
      propsData: {
        ...defaultProps,
        ...props,
      },
      attrs,
      listeners,
    });
  };

  const findDuoWorkflowAction = () => wrapper.findComponent(DuoWorkflowAction);
  const findGoal = () => findDuoWorkflowAction().props('goal');

  beforeEach(() => {
    window.gon = { current_user_id: 1, current_username: 'root' };
  });

  describe('default', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders DuoWorkflowAction as a dropdown item that starts a Developer flow session', () => {
      expect(findDuoWorkflowAction().props()).toMatchObject({
        renderAs: 'dropdown-item',
        projectPath: 'group/project',
        workflowDefinition: 'developer/v1',
        agentPrivileges: [1, 2, 3, 4, 5],
        workItemIid: '42',
        source: 'work_item_update_implementation',
      });
    });

    it('starts the session on the branch of the first open merge request', () => {
      expect(findDuoWorkflowAction().props('sourceBranch')).toBe('duo/feature-7');
    });

    it('renders slot text', () => {
      expect(findDuoWorkflowAction().text()).toBe('Update implementation');
    });

    it('names the current user and the work item in the goal', () => {
      expect(findGoal()).toContain(
        '@root asked you to update the implementation of the following work item: http://gdk.test/group/project/-/work_items/42',
      );
    });

    it('lists each merge request with its state and source branch in the goal', () => {
      expect(findGoal()).toContain('- !7 (open), source branch `duo/feature-7`');
      expect(findGoal()).toContain('- !8 (merged), source branch `duo/feature-8`');
    });

    it('asks Duo to push to the existing branches instead of opening a new merge request', () => {
      expect(findGoal()).toContain(
        'Commit and push to that same branch. Do not create a new branch and do not open a new merge request for this work.',
      );
    });

    it('asks Duo to comment on the work item when nothing needs to change', () => {
      expect(findGoal()).toContain(
        'If nothing needs to change, add a comment on the work item that says so, and do not push anything.',
      );
    });

    it('asks Duo to notify the current user once the work is done', () => {
      expect(findGoal()).toContain(
        'When you have finished, @mention @root in a comment on the work item to notify them.',
      );
    });
  });

  describe('when every merge request is merged', () => {
    beforeEach(() => {
      createComponent({ props: { mergeRequests: [mergedMergeRequest] } });
    });

    it('starts the session without a source branch', () => {
      expect(findDuoWorkflowAction().props('sourceBranch')).toBe('');
    });
  });

  describe('when the parent provides unavailable-flow content', () => {
    beforeEach(() => {
      createComponent({
        attrs: {
          'disabled-flow-message': 'This flow is unavailable.',
          'disabled-flow-help-path': '/help/flows',
        },
      });
    });

    it('passes the unavailable message and help path to DuoWorkflowAction', () => {
      expect(findDuoWorkflowAction().props()).toMatchObject({
        disabledFlowMessage: 'This flow is unavailable.',
        disabledFlowHelpPath: '/help/flows',
      });
    });
  });

  describe.each`
    event                   | payload
    ${'agent-flow-started'} | ${{ id: 1 }}
    ${'render-mode-change'} | ${true}
  `('when DuoWorkflowAction emits $event', ({ event, payload }) => {
    const handler = jest.fn();

    beforeEach(() => {
      createComponent({ listeners: { [event]: handler } });
      findDuoWorkflowAction().vm.$emit(event, payload);
    });

    it(`forwards ${event} to the parent`, () => {
      expect(handler).toHaveBeenCalledWith(payload);
    });
  });
});
