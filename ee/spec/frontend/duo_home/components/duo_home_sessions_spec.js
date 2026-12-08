import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import FocusCarousel from '~/vue_shared/components/focus_carousel/focus_carousel.vue';
import DuoHomeSessions from 'ee/duo_home/components/duo_home_sessions.vue';
import duoHomeSessionsNeedingYouQuery from 'ee/duo_home/graphql/queries/duo_home_sessions_needing_you.query.graphql';
import { eventHub } from 'ee/ai/events/panel';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';

Vue.use(VueApollo);

jest.mock('ee/ai/utils/chat_panel_config', () => ({
  getChatPanelConfig: jest.fn(),
}));

const buildNode = (n, overrides = {}) => ({
  __typename: 'DuoWorkflow',
  id: `gid://gitlab/Ai::DuoWorkflows::Workflow/${n}`,
  title: `Fix the flaky spec ${n}`,
  goal: `Goal ${n}`,
  summary: `Summary ${n}`,
  status: 'RUNNING',
  humanStatus: 'running',
  workflowDefinition: 'software_development',
  agentName: 'Nightly auto-retry',
  updatedAt: '2026-08-18T09:00:00.000Z',
  archived: false,
  webPath: `/duo-ui/-/automate/agent-sessions/${n}`,
  project: {
    __typename: 'Project',
    id: 'gid://gitlab/Project/7',
    name: 'Duo UI',
  },
  ...overrides,
});

const buildResponse = (nodes) => ({
  data: {
    duoWorkflowWorkflows: { __typename: 'DuoWorkflowConnection', nodes },
  },
});

describe('DuoHomeSessions', () => {
  let wrapper;

  const createComponent = ({ handler } = {}) => {
    wrapper = shallowMountExtended(DuoHomeSessions, {
      apolloProvider: createMockApollo([
        [duoHomeSessionsNeedingYouQuery, handler ?? jest.fn().mockResolvedValue(buildResponse([]))],
      ]),
    });
  };

  const findCarousel = () => wrapper.findComponent(FocusCarousel);
  const carouselItems = () => findCarousel().props('items');

  beforeEach(() => {
    getChatPanelConfig.mockReturnValue({ shouldShowBlockedState: false });
  });

  describe('when the query returns sessions', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse([buildNode(1), buildNode(2)])),
      });
      await waitForPromises();
    });

    it('renders the carousel with the Duo copy and action', () => {
      expect(findCarousel().exists()).toBe(true);
      expect(carouselItems()).toHaveLength(2);
      expect(findCarousel().props()).toMatchObject({
        regionLabel: 'GitLab Duo sessions that need you',
        emptyStateText: 'All caught up. Nothing needs you right now.',
        actionLabel: 'Open session',
        actionIcon: 'tanuki',
      });
    });

    it('does not report the feed as unavailable and reports it available', () => {
      expect(wrapper.emitted('sessions-unavailable')).toBeUndefined();
      expect(wrapper.emitted('sessions-available')).toHaveLength(1);
    });

    it('reports how many sessions it shows', () => {
      expect(wrapper.emitted('sessions-count')).toEqual([[2]]);
    });

    it('maps a session onto the carousel item shape', () => {
      expect(carouselItems()[0]).toEqual({
        id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1',
        title: 'Fix the flaky spec 1',
        timestamp: '2026-08-18T09:00:00.000Z',
        meta: ['Duo UI', 'Nightly auto-retry'],
        summary: 'Summary 1',
        status: {
          text: 'Running',
          variant: 'info',
          icon: 'status-running',
        },
        href: '/duo-ui/-/automate/agent-sessions/1',
        actionable: false,
      });
    });

    it("asks for the inbox's Needs a decision rule: no interactive CLI or IDE, nothing past retention", async () => {
      const handler = jest.fn().mockResolvedValue(buildResponse([buildNode(1)]));
      createComponent({ handler });
      await waitForPromises();

      const [variables] = handler.mock.calls[0];
      const retentionDays = (Date.now() - new Date(variables.updatedAfter)) / (24 * 60 * 60 * 1000);

      expect(variables.excludeSourceTypes).toEqual([
        'DUO_CLI_INTERACTIVE',
        'DUO_CLI_ACP',
        'IDE_EXTENSION',
      ]);
      expect(Math.round(retentionDays)).toBe(30);
    });

    it('drops archived sessions and schema-null rows', async () => {
      createComponent({
        handler: jest
          .fn()
          .mockResolvedValue(buildResponse([buildNode(1, { archived: true }), null, buildNode(3)])),
      });
      await waitForPromises();

      expect(carouselItems().map((item) => item.id)).toEqual([
        'gid://gitlab/Ai::DuoWorkflows::Workflow/3',
      ]);
    });
  });

  describe('field fallbacks', () => {
    const firstItem = async (overrides) => {
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse([buildNode(1, overrides)])),
      });
      await waitForPromises();

      return carouselItems()[0];
    };

    it('falls back to the humanized workflow definition for a missing title', async () => {
      expect(await firstItem({ title: null })).toMatchObject({
        title: 'Software development',
      });
    });

    it('falls back to the generic session title when title and definition are missing', async () => {
      expect(await firstItem({ title: null, workflowDefinition: null })).toMatchObject({
        title: 'Agent session',
      });
    });

    it('falls back to the goal for a missing summary', async () => {
      expect(await firstItem({ summary: null })).toMatchObject({ summary: 'Goal 1' });
    });

    it('leaves the summary null when there is no summary and no goal', async () => {
      expect(await firstItem({ summary: null, goal: null })).toMatchObject({ summary: null });
    });

    it('falls back to the humanized workflow definition for a missing agent name', async () => {
      expect(await firstItem({ agentName: null })).toMatchObject({
        meta: ['Duo UI', 'Software development'],
      });
    });

    it('drops the type entry when there is no agent name and no definition', async () => {
      expect(await firstItem({ agentName: null, workflowDefinition: null })).toMatchObject({
        meta: ['Duo UI'],
      });
    });

    it('drops the project entry for a session with no project', async () => {
      expect(await firstItem({ project: null })).toMatchObject({
        meta: ['Nightly auto-retry'],
      });
    });

    it('marks a session with no web path actionable, opening through the panel', async () => {
      expect(await firstItem({ webPath: null })).toMatchObject({ href: null, actionable: true });
    });

    it('maps an unknown status onto the neutral badge', async () => {
      expect(await firstItem({ status: 'SOMETHING_NEW', humanStatus: null })).toMatchObject({
        status: {
          text: 'Unknown',
          variant: 'neutral',
          icon: 'status-neutral',
        },
      });
    });
  });

  describe('when the query returns no sessions', () => {
    beforeEach(async () => {
      createComponent({ handler: jest.fn().mockResolvedValue(buildResponse([])) });
      await waitForPromises();
    });

    it('renders the carousel in its empty state', () => {
      expect(findCarousel().exists()).toBe(true);
      expect(carouselItems()).toHaveLength(0);
    });

    it('does not report the feed as unavailable', () => {
      expect(wrapper.emitted('sessions-unavailable')).toBeUndefined();
    });

    it('reports no sessions, so the page can drop the feed', () => {
      expect(wrapper.emitted('sessions-count')).toEqual([[0]]);
    });
  });

  describe('when the query fails', () => {
    const error = new Error('nope');

    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException').mockImplementation();
      createComponent({ handler: jest.fn().mockRejectedValue(error) });
      await waitForPromises();
    });

    it('reports the feed as unavailable', () => {
      expect(wrapper.emitted('sessions-unavailable')).toHaveLength(1);
    });

    it('renders nothing', () => {
      expect(findCarousel().exists()).toBe(false);
    });

    it('reports the failure to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error));
    });
  });

  describe('when the response carries row-level errors alongside data', () => {
    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException').mockImplementation();
      createComponent({
        handler: jest.fn().mockResolvedValue({
          ...buildResponse([buildNode(1)]),
          errors: [{ message: 'row-level authorization failure' }],
        }),
      });
      await waitForPromises();
      // error() decides one tick after a partial result lands.
      await waitForPromises();
    });

    it('keeps the partial data and stays available', () => {
      expect(carouselItems()).toHaveLength(1);
      expect(wrapper.emitted('sessions-available')).toHaveLength(1);
      expect(wrapper.emitted('sessions-unavailable')).toBeUndefined();
    });
  });

  describe('freshness', () => {
    it('refetches when a session is opened in the AI panel', async () => {
      const handler = jest.fn().mockResolvedValue(buildResponse([buildNode(1)]));
      createComponent({ handler });
      await waitForPromises();

      eventHub.$emit('SHOW_SESSION', { id: 1 });
      await waitForPromises();

      expect(handler).toHaveBeenCalledTimes(2);
    });

    it('refetches when the tab becomes visible again after the staleness window', async () => {
      const handler = jest.fn().mockResolvedValue(buildResponse([buildNode(1)]));
      createComponent({ handler });
      await waitForPromises();

      jest.spyOn(Date, 'now').mockReturnValue(Date.now() + 60000);
      document.dispatchEvent(new Event('visibilitychange'));
      await waitForPromises();

      expect(handler).toHaveBeenCalledTimes(2);
    });

    it('does not refetch on visibility within the staleness window', async () => {
      const handler = jest.fn().mockResolvedValue(buildResponse([buildNode(1)]));
      createComponent({ handler });
      await waitForPromises();

      document.dispatchEvent(new Event('visibilitychange'));
      await waitForPromises();

      expect(handler).toHaveBeenCalledTimes(1);
    });

    it('does not refetch on the echo of its own open emit', async () => {
      const handler = jest
        .fn()
        .mockResolvedValue(buildResponse([buildNode(42, { webPath: null })]));
      createComponent({ handler });
      await waitForPromises();

      findCarousel().vm.$emit('open', carouselItems()[0]);
      await waitForPromises();

      expect(handler).toHaveBeenCalledTimes(1);
    });

    it('stops listening once destroyed', async () => {
      const handler = jest.fn().mockResolvedValue(buildResponse([buildNode(1)]));
      createComponent({ handler });
      await waitForPromises();
      wrapper.destroy();

      eventHub.$emit('SHOW_SESSION', { id: 1 });
      document.dispatchEvent(new Event('visibilitychange'));
      await waitForPromises();

      expect(handler).toHaveBeenCalledTimes(1);
    });
  });

  describe('when the carousel asks to open a session', () => {
    beforeEach(() => {
      jest.spyOn(eventHub, '$emit');
    });

    it('shows the session in the AI panel using its numeric id', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse([buildNode(42, { webPath: null })])),
      });
      await waitForPromises();

      findCarousel().vm.$emit('open', carouselItems()[0]);

      expect(eventHub.$emit).toHaveBeenCalledWith('SHOW_SESSION', { id: 42 });
    });

    it('does nothing when the item has no usable id', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse([buildNode(1)])),
      });
      await waitForPromises();

      findCarousel().vm.$emit('open', { id: null });

      expect(eventHub.$emit).not.toHaveBeenCalled();
    });

    it('marks URL-less sessions non-actionable when the panel cannot open', async () => {
      getChatPanelConfig.mockReturnValue({ shouldShowBlockedState: true });
      createComponent({
        handler: jest.fn().mockResolvedValue(buildResponse([buildNode(42, { webPath: null })])),
      });
      await waitForPromises();

      expect(carouselItems()[0]).toMatchObject({ href: null, actionable: false });
    });
  });
});
