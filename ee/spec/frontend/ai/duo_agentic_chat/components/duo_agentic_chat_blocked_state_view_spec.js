import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { refreshCurrentPage } from '~/lib/utils/url_utility';
import DuoAgenticChatBlockedStateView from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_blocked_state_view.vue';
import DuoAgenticChatView from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_view.vue';
import AgenticModeToggle from 'ee/ai/duo_agentic_chat/components/agentic_mode_toggle.vue';
import PromptInputActions from 'ee/ai/duo_agentic_chat/components/prompt_input_actions.vue';

/**
 * Adding a new empty state to be tested?
 * Please add it to the `emptyStateComponents` array below, and make sure to leverage the\
 * `expectSingleEmptyState` helper to ensure only the relevant empty state is being rendered under
 * the correct conditions.
 */
import DuoDisabledEmptyState from 'ee/ai/duo_agentic_chat/components/duo_disabled_empty_state.vue';
import TrialExpiredEmptyState from 'ee/ai/duo_agentic_chat/components/trial_expired_empty_state.vue';
import DuoDisabledNonAdminEmptyState from 'ee/ai/duo_agentic_chat/components/duo_disabled_non_admin_empty_state.vue';
import SubscriptionExpiredEmptyState from 'ee/ai/duo_agentic_chat/components/subscription_expired_empty_state.vue';
import StartTrialEmptyState from 'ee/ai/duo_agentic_chat/components/start_trial_empty_state.vue';
import AccessDeniedEmptyState from 'ee/ai/duo_agentic_chat/components/access_denied_empty_state.vue';
import IdentityVerificationEmptyState from 'ee/ai/duo_agentic_chat/components/identity_verification_empty_state.vue';
import NoNamespaceEmptyState from 'ee/ai/duo_agentic_chat/components/no_namespace_empty_state.vue';
import TrialPendingEmptyState from 'ee/ai/duo_agentic_chat/components/trial_pending_empty_state.vue';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  refreshCurrentPage: jest.fn(),
}));

const DEFAULT_PROPS = {
  isDuoDisabled: false,
  isDuoDisabledNonAdmin: false,
  containerType: 'group',
  canStartTrial: false,
  isTrialExpired: false,
  buyAddonPath: '/buy/addon/path',
  canBuyAddon: false,
  isClassicAvailable: false,
  forceAgenticModeForCoreDuoUsers: true,
  duoSettingsPath: '/settings',
  trustedUrls: [],
  newTrialPath: '/new/trial/path',
  trialDuration: '30',
  buyCreditsPath: '/buy-credits',
  accessDenied: false,
  identityVerificationRequired: false,
  identityVerificationPath: '/identity/verification',
  defaultNamespaceRequired: false,
  trialPending: false,
  requestDuoGroupId: null,
  requestDuoRequested: false,
};

const emptyStateComponents = [
  DuoDisabledEmptyState,
  DuoDisabledNonAdminEmptyState,
  TrialExpiredEmptyState,
  SubscriptionExpiredEmptyState,
  StartTrialEmptyState,
  AccessDeniedEmptyState,
  IdentityVerificationEmptyState,
  NoNamespaceEmptyState,
  TrialPendingEmptyState,
];

describe('DuoAgenticChatBlockedStateView', () => {
  let wrapper;

  const findAgenticModeToggle = () => wrapper.findComponent(AgenticModeToggle);
  const findPromptInputActions = () => wrapper.findComponent(PromptInputActions);
  const findDuoAgenticChatView = () => wrapper.findComponent(DuoAgenticChatView);
  const findDuoDisabledEmptyState = () => wrapper.findComponent(DuoDisabledEmptyState);

  const expectSingleEmptyState = (expectedComponent, before = () => {}) => {
    it('renders the correct empty state', () => {
      before();
      emptyStateComponents
        .filter((component) => component !== expectedComponent)
        .forEach((component) => {
          expect(wrapper.findComponent(component).exists()).toBe(false);
        });
      expect(wrapper.findComponent(expectedComponent).exists()).toBe(true);
    });
  };

  const createComponent = (props = {}, provide = {}) => {
    wrapper = shallowMountExtended(DuoAgenticChatBlockedStateView, {
      propsData: { ...DEFAULT_PROPS, ...props },
      provide: {
        badgeType: 'beta',
        chatConfiguration: { defaultProps: {} },
        ...provide,
      },
    });
  };

  it('passes correct props to DuoAgenticChatView', () => {
    createComponent();

    expect(findDuoAgenticChatView().props()).toMatchObject({
      title: 'GitLab Duo Agentic Chat',
      chatState: {
        isEnabled: false,
        reason: 'GitLab Duo is disabled',
      },
      messages: [],
    });
  });

  describe("the chat's own header", () => {
    it('renders without the redesign', () => {
      createComponent();

      expect(findDuoAgenticChatView().props('showHeader')).toBe(true);
    });

    it('gives way to the panel header under the redesign', () => {
      createComponent({}, { glFeatures: { duoChatRedesign: true } });

      expect(findDuoAgenticChatView().props('showHeader')).toBe(false);
    });
  });

  it.each`
    isClassicAvailable | forceAgenticModeForCoreDuoUsers | rendered
    ${true}            | ${true}                         | ${false}
    ${true}            | ${false}                        | ${true}
    ${false}           | ${true}                         | ${false}
    ${false}           | ${false}                        | ${false}
  `(
    'when isClassicAvailable is $isClassicAvailable and $forceAgenticModeForCoreDuoUsers, agentic toggle rendering is $rendered',
    ({ isClassicAvailable, forceAgenticModeForCoreDuoUsers, rendered }) => {
      createComponent({ isClassicAvailable, forceAgenticModeForCoreDuoUsers });

      expect(findAgenticModeToggle().exists()).toBe(rendered);
    },
  );

  it('renders the input actions in the textarea toolbar, disabled', () => {
    createComponent();

    expect(findPromptInputActions().props('disabled')).toBe(true);
  });

  it('emits the `return-to-classic` event when Agentic mode is toggled off', () => {
    createComponent({ isClassicAvailable: true, forceAgenticModeForCoreDuoUsers: false });

    expect(wrapper.emitted('return-to-classic')).toBeUndefined();

    findAgenticModeToggle().vm.$emit('change');

    expect(wrapper.emitted('return-to-classic')).toHaveLength(1);
  });

  describe('when Duo is disabled in the namespace', () => {
    expectSingleEmptyState(DuoDisabledEmptyState, () => {
      createComponent({ isDuoDisabled: true });
    });

    it('passes the correct props to DuoDisabledEmptyState', () => {
      createComponent({ isDuoDisabled: true });
      const state = findDuoDisabledEmptyState();

      expect(state.props('duoSettingsPath')).toBe('/settings');
      expect(state.props('containerType')).toBe('group');
    });

    it('passes the container type down', () => {
      createComponent({ isDuoDisabled: true, containerType: 'project' });

      expect(findDuoDisabledEmptyState().props('containerType')).toBe('project');
    });

    it('does not render SubscriptionExpiredEmptyState', () => {
      createComponent({ isDuoDisabled: true });
      expect(wrapper.findComponent(SubscriptionExpiredEmptyState).exists()).toBe(false);
    });
  });

  describe('when the trial has expired', () => {
    beforeEach(() => {
      createComponent({
        isTrialExpired: true,
      });
    });

    expectSingleEmptyState(TrialExpiredEmptyState);

    it('passes the correct props to TrialExpiredEmptyState', () => {
      const state = wrapper.findComponent(TrialExpiredEmptyState);

      expect(state.props()).toEqual({
        buyAddonPath: DEFAULT_PROPS.buyAddonPath,
        canBuyAddon: DEFAULT_PROPS.canBuyAddon,
      });
    });
  });

  describe('when isSubscriptionExpired', () => {
    beforeEach(() =>
      createComponent({
        isSubscriptionExpired: true,
        buyAddonPath: 'https://customers.gitlab.com/subscriptions',
        canBuyAddon: true,
      }),
    );

    expectSingleEmptyState(SubscriptionExpiredEmptyState);

    it('passes the correct props to SubscriptionExpiredEmptyState', () => {
      const state = wrapper.findComponent(SubscriptionExpiredEmptyState);
      expect(state.props('buyAddonPath')).toBe('https://customers.gitlab.com/subscriptions');
      expect(state.props('canBuyAddon')).toBe(true);
    });

    it('sets chat-state reason to the subscription-ended message', () => {
      expect(wrapper.findComponent(DuoAgenticChatView).props('chatState')).toEqual({
        isEnabled: false,
        reason: 'Your subscription has ended',
      });
    });
  });

  describe('when isDuoDisabledNonAdmin', () => {
    beforeEach(() => createComponent({ isDuoDisabledNonAdmin: true }));

    expectSingleEmptyState(DuoDisabledNonAdminEmptyState);

    it('renders DuoDisabledNonAdminEmptyState with correct props', () => {
      const state = wrapper.findComponent(DuoDisabledNonAdminEmptyState);
      expect(state.exists()).toBe(true);
      expect(state.props('containerType')).toBe('group');
    });

    describe('when containerType is project', () => {
      beforeEach(() => createComponent({ isDuoDisabledNonAdmin: true, containerType: 'project' }));

      it('renders DuoDisabledNonAdminEmptyState with containerType project', () => {
        const state = wrapper.findComponent(DuoDisabledNonAdminEmptyState);
        expect(state.exists()).toBe(true);
        expect(state.props('containerType')).toBe('project');
      });
    });
  });

  describe('when both isSubscriptionExpired and isDuoDisabled are true', () => {
    it('prefers the SubscriptionExpiredEmptyState', () => {
      createComponent({ isDuoDisabled: true, isSubscriptionExpired: true });

      expect(wrapper.findComponent(SubscriptionExpiredEmptyState).exists()).toBe(true);
      expect(wrapper.findComponent(DuoDisabledEmptyState).exists()).toBe(false);
    });
  });

  describe('when a trial can be started', () => {
    beforeEach(() => {
      createComponent({
        canStartTrial: true,
      });
    });

    expectSingleEmptyState(StartTrialEmptyState);

    it('passes the correct props to StartTrialEmptyState', () => {
      const state = wrapper.findComponent(StartTrialEmptyState);

      expect(state.props()).toEqual({
        newTrialPath: DEFAULT_PROPS.newTrialPath,
        trialDuration: DEFAULT_PROPS.trialDuration,
        buyCreditsPath: DEFAULT_PROPS.buyCreditsPath,
      });
    });
  });

  describe('when access is denied', () => {
    expectSingleEmptyState(AccessDeniedEmptyState, () => {
      createComponent({
        accessDenied: true,
      });
    });

    it('passes the request-duo props through to AccessDeniedEmptyState', () => {
      createComponent({
        accessDenied: true,
        requestDuoGroupId: 42,
        requestDuoRequested: true,
      });

      const state = wrapper.findComponent(AccessDeniedEmptyState);
      expect(state.props('requestGroupId')).toBe(42);
      expect(state.props('requested')).toBe(true);
    });
  });

  describe('when identity verification is required', () => {
    expectSingleEmptyState(IdentityVerificationEmptyState, () => {
      createComponent({
        identityVerificationRequired: true,
      });
    });

    it('passes the identity verification path to IdentityVerificationEmptyState', () => {
      createComponent({
        identityVerificationRequired: true,
        identityVerificationPath: '/-/identity_verification',
      });

      expect(
        wrapper.findComponent(IdentityVerificationEmptyState).props('identityVerificationPath'),
      ).toBe('/-/identity_verification');
    });
  });

  describe('when the trial is pending', () => {
    expectSingleEmptyState(TrialPendingEmptyState, () => {
      createComponent({
        trialPending: true,
        defaultNamespaceRequired: true,
      });
    });
  });

  describe('when a default namespace is required', () => {
    expectSingleEmptyState(NoNamespaceEmptyState, () => {
      createComponent({ defaultNamespaceRequired: true });
    });

    it('does not render NoNamespaceEmptyState when defaultNamespaceRequired is false', () => {
      createComponent({ defaultNamespaceRequired: false });

      expect(wrapper.findComponent(NoNamespaceEmptyState).exists()).toBe(false);
    });

    it('refreshes the page when NoNamespaceEmptyState emits namespace-selected', () => {
      createComponent({ defaultNamespaceRequired: true });

      expect(refreshCurrentPage).not.toHaveBeenCalled();

      wrapper.findComponent(NoNamespaceEmptyState).vm.$emit('namespace-selected');

      expect(refreshCurrentPage).toHaveBeenCalledTimes(1);
    });

    it('passes the save-error message to DuoAgenticChatView as the error prop', async () => {
      createComponent({ defaultNamespaceRequired: true });

      wrapper
        .findComponent(NoNamespaceEmptyState)
        .vm.$emit('save-error', 'Unable to save your namespace selection. Try again.');
      await nextTick();

      expect(findDuoAgenticChatView().props('error')).toBe(
        'Unable to save your namespace selection. Try again.',
      );
    });
  });

  describe('when both accessDenied and defaultNamespaceRequired are true', () => {
    it('prefers the AccessDeniedEmptyState', () => {
      createComponent({ accessDenied: true, defaultNamespaceRequired: true });

      expect(wrapper.findComponent(AccessDeniedEmptyState).exists()).toBe(true);
      expect(wrapper.findComponent(NoNamespaceEmptyState).exists()).toBe(false);
    });
  });
});
