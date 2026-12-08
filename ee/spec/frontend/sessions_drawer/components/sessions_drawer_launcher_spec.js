import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlButton } from '@gitlab/ui';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { pinia } from '~/pinia/instance';
import SessionsDrawerLauncher from 'ee/sessions_drawer/components/sessions_drawer_launcher.vue';
import sessionsDrawerAttentionCountQuery from 'ee/sessions_drawer/graphql/queries/sessions_drawer_attention_count.query.graphql';
import { useSessionsDrawer } from 'ee/sessions_drawer/stores/drawer';
import launchSessionsDrawer from 'ee/sessions_drawer';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';
import { eventHub, REFETCH_SESSIONS } from 'ee/ai/events/panel';

Vue.use(VueApollo);

jest.mock('ee/sessions_drawer', () => ({
  __esModule: true,
  default: jest.fn(),
}));

jest.mock('ee/ai/utils/chat_panel_config');

const buildPanelConfig = ({
  shouldShowBlockedState = false,
  isDuoDisabled = false,
  isDuoAgentPlatformEnabled = true,
} = {}) => ({
  shouldShowBlockedState,
  defaultProps: { isDuoDisabled, isDuoAgentPlatformEnabled },
});

const buildResponse = (count, { hasNextPage = false } = {}) => ({
  data: {
    duoWorkflowWorkflows: {
      __typename: 'DuoWorkflowConnection',
      nodes: Array.from({ length: count }, (_, i) => ({
        __typename: 'DuoWorkflow',
        id: `gid://gitlab/Ai::DuoWorkflows::Workflow/${i + 1}`,
      })),
      pageInfo: { __typename: 'PageInfo', hasNextPage },
    },
  },
});

describe('SessionsDrawerLauncher', () => {
  let wrapper;
  const countHandler = jest.fn();

  const createWrapper = ({
    glFeatures = { sdlcSessionsDrawer: true },
    mountFn = shallowMountExtended,
    ...options
  } = {}) => {
    wrapper = mountFn(SessionsDrawerLauncher, {
      apolloProvider: createMockApollo([[sessionsDrawerAttentionCountQuery, countHandler]]),
      provide: { glFeatures },
      ...options,
    });
    return waitForPromises();
  };

  const findButton = () => wrapper.findComponent(GlButton);
  const findCount = () => wrapper.findByTestId('topbar-sessions-count');

  beforeEach(() => {
    useSessionsDrawer(pinia).$reset();
    countHandler.mockResolvedValue(buildResponse(0));
    getChatPanelConfig.mockReturnValue(buildPanelConfig());
  });

  describe('where the Duo panel would not show its session inbox', () => {
    it.each`
      case                                   | config
      ${'no Duo panel on the page'}          | ${null}
      ${'the panel shows a blocked state'}   | ${buildPanelConfig({ shouldShowBlockedState: true })}
      ${'Duo is disabled'}                   | ${buildPanelConfig({ isDuoDisabled: true })}
      ${'Duo Agent Platform is unavailable'} | ${buildPanelConfig({ isDuoAgentPlatformEnabled: false })}
    `('renders nothing and does not query with $case', async ({ config }) => {
      getChatPanelConfig.mockReturnValue(config);
      await createWrapper();

      expect(findButton().exists()).toBe(false);
      expect(countHandler).not.toHaveBeenCalled();
    });
  });

  describe('when the feature flag is disabled', () => {
    beforeEach(() => createWrapper({ glFeatures: { sdlcSessionsDrawer: false } }));

    it('renders nothing and does not query', () => {
      expect(findButton().exists()).toBe(false);
      expect(countHandler).not.toHaveBeenCalled();
    });

    it('does not query when a session on the page is decided', async () => {
      eventHub.$emit(REFETCH_SESSIONS);
      await waitForPromises();

      expect(countHandler).not.toHaveBeenCalled();
    });
  });

  describe('with nothing needing a decision', () => {
    beforeEach(() => createWrapper());

    it('renders an icon-only Sessions button', () => {
      expect(findButton().props()).toMatchObject({
        icon: 'session-ai',
        category: 'tertiary',
        size: 'medium',
      });
      expect(findButton().attributes('aria-label')).toBe('Sessions');
      expect(findButton().classes()).toContain('btn-icon');
      expect(findCount().isVisible()).toBe(false);
    });

    it("queries a page of sessions with the inbox's Needs a decision rule", () => {
      const [variables] = countHandler.mock.calls[0];
      const retentionDays = (Date.now() - new Date(variables.updatedAfter)) / (24 * 60 * 60 * 1000);

      expect(variables.first).toBe(20);
      expect(variables.excludeSourceTypes).toEqual([
        'DUO_CLI_INTERACTIVE',
        'DUO_CLI_ACP',
        'IDE_EXTENSION',
      ]);
      expect(Math.round(retentionDays)).toBe(30);
    });

    it('launches the drawer on click', async () => {
      findButton().vm.$emit('click');
      await waitForPromises();

      expect(launchSessionsDrawer).toHaveBeenCalledTimes(1);
    });
  });

  describe('with sessions needing a decision', () => {
    beforeEach(() => {
      countHandler.mockResolvedValue(buildResponse(3));
      return createWrapper();
    });

    it('shows the count next to the icon and puts it in the accessible name', () => {
      expect(findCount().isVisible()).toBe(true);
      expect(findCount().text()).toBe('3');
      expect(findCount().attributes('aria-hidden')).toBe('true');
      expect(findButton().classes()).toContain('!gl-px-3');
      expect(findButton().classes()).not.toContain('btn-icon');
      expect(findButton().attributes('aria-label')).toBe('Sessions: 3 sessions need a decision');
    });

    it('refetches the count when the drawer closes', async () => {
      const store = useSessionsDrawer(pinia);
      store.openDrawer();
      await waitForPromises();

      expect(countHandler).toHaveBeenCalledTimes(1);

      store.closeDrawer();
      await waitForPromises();

      expect(countHandler).toHaveBeenCalledTimes(2);
    });

    it('refetches the count when a session on the page is decided', async () => {
      expect(countHandler).toHaveBeenCalledTimes(1);

      eventHub.$emit(REFETCH_SESSIONS);
      await waitForPromises();

      expect(countHandler).toHaveBeenCalledTimes(2);
    });

    // An unhandled rejection would fail this test.
    it('keeps the last count when a refetch fails', async () => {
      countHandler.mockRejectedValueOnce(new Error('Network error'));

      eventHub.$emit(REFETCH_SESSIONS);
      await waitForPromises();

      expect(countHandler).toHaveBeenCalledTimes(2);
      expect(findCount().text()).toBe('3');
    });
  });

  describe('when the count hides', () => {
    let button;

    beforeEach(async () => {
      countHandler.mockResolvedValue(buildResponse(1));
      await createWrapper({ mountFn: mountExtended, attachTo: document.body });
      button = findButton().element;
      countHandler.mockResolvedValue(buildResponse(0));
    });

    it('keeps the same button, and its focus, when the drawer closes', async () => {
      button.focus();
      const store = useSessionsDrawer(pinia);
      store.openDrawer();
      await waitForPromises();
      store.closeDrawer();
      await waitForPromises();

      expect(findCount().isVisible()).toBe(false);
      expect(findButton().element).toBe(button);
      expect(document.activeElement).toBe(button);
    });

    // The drawer keeps this button as its return-focus target while open.
    it('keeps the same button when a decision in the open drawer clears the count', async () => {
      useSessionsDrawer(pinia).openDrawer();
      eventHub.$emit(REFETCH_SESSIONS);
      await waitForPromises();

      expect(findCount().isVisible()).toBe(false);
      expect(findButton().element).toBe(button);
      expect(button.isConnected).toBe(true);
    });
  });

  describe('when one session needs a decision', () => {
    beforeEach(() => {
      countHandler.mockResolvedValue(buildResponse(1));
      return createWrapper();
    });

    it('uses the singular in the accessible name', () => {
      expect(findButton().attributes('aria-label')).toBe('Sessions: 1 session needs a decision');
    });
  });

  describe('when a full page of sessions needs a decision', () => {
    beforeEach(() => {
      countHandler.mockResolvedValue(buildResponse(20, { hasNextPage: true }));
      return createWrapper();
    });

    it('reads the count as 20+', () => {
      expect(findCount().text()).toBe('20+');
      expect(findButton().attributes('aria-label')).toBe('Sessions: 20+ sessions need a decision');
    });
  });

  describe('when the count fails to load', () => {
    beforeEach(() => {
      countHandler.mockRejectedValue(new Error('boom'));
      return createWrapper();
    });

    it('keeps the button usable without a count', () => {
      expect(findButton().exists()).toBe(true);
      expect(findCount().isVisible()).toBe(false);
    });
  });
});
