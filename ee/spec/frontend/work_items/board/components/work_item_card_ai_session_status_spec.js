import { GlButton, GlIcon, GlPopover } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import WorkItemCardAiSessionStatus from 'ee/work_items/board/components/work_item_card_ai_session_status.vue';
import AgentStatusIcon from 'ee/ai/shared/widgets/agent_status_icon.vue';
import { eventHub, SHOW_SESSION, SCROLL_TO_SESSIONS } from 'ee/ai/events/panel';
import { BV_HIDE_POPOVER } from '~/lib/utils/constants';
import { BOARD_CARD_NO_DRAG_CLASS } from '~/work_items/board/constants';

describe('WorkItemCardAiSessionStatus', () => {
  let wrapper;

  const createComponent = (session = {}) => {
    wrapper = shallowMountExtended(WorkItemCardAiSessionStatus, {
      propsData: {
        session: {
          id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
          status: 'RUNNING',
          humanStatus: 'Running',
          canViewSession: true,
          ...session,
        },
      },
      stubs: { GlButton },
    });
  };

  const findBadgeButton = () => wrapper.findByTestId('session-badge-button');
  const findBadgeIcon = () => findBadgeButton().findComponent(GlIcon);
  const findPopover = () => wrapper.findComponent(GlPopover);
  const findSessionLink = () => wrapper.findComponentByTestId('popover-session-link');
  const findViewAllLink = () => wrapper.findComponentByTestId('popover-view-all-link');

  it('does not start a drag when the badge is clicked', () => {
    createComponent();

    expect(wrapper.findByTestId('work-item-ai-session-status').classes()).toContain(
      BOARD_CARD_NO_DRAG_CLASS,
    );
  });

  it('attaches the popover to the badge', () => {
    createComponent();

    expect(findPopover().props('target')).toBe(findBadgeButton().attributes('id'));
  });

  it.each`
    status                           | variant
    ${'INPUT_REQUIRED'}              | ${'warning'}
    ${'PLAN_APPROVAL_REQUIRED'}      | ${'warning'}
    ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${'warning'}
    ${'RUNNING'}                     | ${'info'}
    ${'FINISHED'}                    | ${'subtle'}
    ${'FAILED'}                      | ${'subtle'}
    ${'PAUSED'}                      | ${'subtle'}
  `('shows a $variant icon for a $status session', ({ status, variant }) => {
    createComponent({ status });

    expect(findBadgeIcon().props()).toMatchObject({ name: 'session-ai', variant });
  });

  it.each`
    status              | isPill
    ${'INPUT_REQUIRED'} | ${true}
    ${'RUNNING'}        | ${false}
    ${'FINISHED'}       | ${false}
  `('shows a pill: $isPill for a $status session', ({ status, isPill }) => {
    createComponent({ status });

    expect(findBadgeButton().classes().includes('!gl-rounded-pill')).toBe(isPill);
  });

  it('labels the badge with the status', () => {
    createComponent();

    expect(findBadgeButton().attributes('aria-label')).toBe(
      'Duo agent session: Running. Activate to view.',
    );
  });

  describe.each(['INPUT_REQUIRED', 'PLAN_APPROVAL_REQUIRED', 'TOOL_CALL_APPROVAL_REQUIRED'])(
    'when the session status is %s',
    (status) => {
      beforeEach(() => {
        createComponent({ status, humanStatus: 'Input required' });
      });

      it('says attention is required in the badge label', () => {
        expect(findBadgeButton().attributes('aria-label')).toBe(
          'Duo agent session: Input required. Activate to view. Attention required.',
        );
      });
    },
  );

  describe('popover', () => {
    let onHidePopover;

    beforeEach(() => {
      createComponent();
      onHidePopover = jest.fn();
      wrapper.vm.$root.$on(BV_HIDE_POPOVER, onHidePopover);
    });

    it('shows the session status and ID', () => {
      expect(wrapper.findComponent(AgentStatusIcon).props('status')).toBe('RUNNING');
      expect(findSessionLink().text()).toBe('#42');
      expect(wrapper.findByTestId('popover-session-status').text()).toBe('Running');
    });

    it('moves focus to the first button in the popover when it is shown', () => {
      const tip = document.createElement('div');
      tip.innerHTML = '<button disabled>Disabled</button><button>First</button>';
      document.body.appendChild(tip);

      findPopover().vm.$emit('shown', { relatedTarget: tip });

      expect(document.activeElement).toBe(tip.querySelectorAll('button')[1]);

      tip.remove();
    });

    it('opens the session in the AI panel when the ID is clicked', () => {
      const showSession = jest.fn();
      eventHub.$on(SHOW_SESSION, showSession);

      findSessionLink().vm.$emit('click');

      expect(showSession).toHaveBeenCalledWith({ id: 42 });
      expect(onHidePopover).toHaveBeenCalledWith(findBadgeButton().attributes('id'));

      eventHub.$off(SHOW_SESSION, showSession);
    });

    it('scrolls to sessions and emits `view-all-sessions` when "View all sessions" is clicked', () => {
      const scrollToSessions = jest.fn();
      eventHub.$on(SCROLL_TO_SESSIONS, scrollToSessions);

      findViewAllLink().vm.$emit('click', new Event('click'));

      expect(scrollToSessions).toHaveBeenCalled();
      expect(wrapper.emitted('view-all-sessions')).toHaveLength(1);
      expect(onHidePopover).toHaveBeenCalledWith(findBadgeButton().attributes('id'));

      eventHub.$off(SCROLL_TO_SESSIONS, scrollToSessions);
    });
  });

  describe('when the user cannot view the session', () => {
    beforeEach(() => {
      createComponent({ canViewSession: false });
    });

    it('shows the session ID as plain text', () => {
      expect(findSessionLink().exists()).toBe(false);
      expect(wrapper.findByTestId('popover-session-id').text()).toBe('#42');
    });

    it('still shows "View all sessions"', () => {
      expect(findViewAllLink().exists()).toBe(true);
    });
  });
});
