import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlDashboardPanel } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useFakeDate } from 'helpers/fake_date';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import SessionDistributionCard from 'ee/ai/governance/components/dashboard/cards/session_distribution_card.vue';
import DonutChart from 'ee/ai/governance/components/dashboard/charts/donut_chart.vue';
import getSessionDistributionQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_session_distribution.query.graphql';

Vue.use(VueApollo);

const slice = (name, developers, sessions = developers * 10) => ({
  __typename: 'AiGovernanceSessionDistributionSlice',
  name,
  sessions,
  developers,
});

const distribution = (slices, { totalDevelopers = 3, totalSessions = 1505 } = {}) => ({
  __typename: 'AiGovernanceSessionDistribution',
  totalSessions,
  totalDevelopers,
  slices,
});

// Slices sum to 4 developers against a total of 3: one developer used two agents.
const sessionDistribution = distribution([
  slice('gitlab_duo', 2, 1200),
  slice('claude-code', 1, 300),
  slice('unknown', 1, 5),
]);

const response = (data, namespace = 'group') => ({
  data: {
    [namespace]: {
      __typename: namespace === 'group' ? 'Group' : 'Project',
      id: `gid://gitlab/${namespace === 'group' ? 'Group' : 'Project'}/1`,
      aiGovernanceMetrics: {
        __typename: 'AiGovernanceMetrics',
        sessionDistribution: data,
      },
    },
  },
});

describe('SessionDistributionCard', () => {
  let wrapper;

  const createComponent = ({
    handler = jest.fn().mockResolvedValue(response(sessionDistribution)),
    provide = {},
    props = {},
  } = {}) => {
    wrapper = shallowMountExtended(SessionDistributionCard, {
      apolloProvider: createMockApollo([[getSessionDistributionQuery, handler]]),
      provide: { groupFullPath: 'acme', projectFullPath: '', ...provide },
      propsData: props,
      stubs: {
        GlCard: { template: '<div><slot name="header"></slot><slot></slot></div>' },
        GlDashboardPanel: stubComponent(GlDashboardPanel, { template: RENDER_ALL_SLOTS_TEMPLATE }),
      },
    });
  };

  const findDonut = () => wrapper.findComponent(DonutChart);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findViewAllLink = () => wrapper.findByTestId('view-all-link');
  const findPanel = () => wrapper.findComponent(GlDashboardPanel);

  it('renders the title in a card', () => {
    createComponent();

    expect(wrapper.find('h2').text()).toBe('Agents by provider');
    expect(findPanel().exists()).toBe(false);
  });

  describe('with the GA layout', () => {
    useFakeDate(2026, 9, 19, 10);

    beforeEach(() => {
      createComponent({ provide: { aiGovernanceGaLayout: true } });
    });

    it('renders a dashboard panel with the GA title instead of a card', () => {
      expect(findPanel().attributes('data-testid')).toBe('session-distribution-panel');
      expect(findPanel().props()).toMatchObject({
        title: 'Agents by type',
        subtitle: 'Last 7 days',
        titleTag: 'h3',
      });
      expect(wrapper.find('h2').exists()).toBe(false);
    });

    it('shows a bigger donut with the legend below', () => {
      expect(wrapper.findByTestId('slot-body').findComponent(DonutChart).props()).toMatchObject({
        size: 200,
        legendPosition: 'bottom',
      });
    });

    const findFooterLink = () =>
      wrapper.findByTestId('slot-footer').find('[data-testid="view-all-link"]');

    it('links the footer to the audit log for the same period', () => {
      expect(findFooterLink().text()).toBe('View in audit log');
      expect(findFooterLink().attributes()).toMatchObject({
        href: '?tab=agent-artifacts&startTimeAfter=2026-10-12',
        'data-event-label': 'session_distribution',
      });
    });

    it('keeps the agent class in the footer link', () => {
      createComponent({
        provide: { aiGovernanceGaLayout: true },
        props: { agentClass: 'EXTERNAL' },
      });

      expect(findFooterLink().attributes('href')).toBe(
        '?tab=agent-artifacts&agentClass=EXTERNAL&startTimeAfter=2026-10-12',
      );
    });
  });

  it('shows the loading state while the query is in flight', () => {
    createComponent();

    expect(findDonut().props('loading')).toBe(true);
  });

  describe('view all agents link', () => {
    it('links to the group agents page at group scope', () => {
      createComponent();

      expect(findViewAllLink().attributes('aria-label')).toBe('View all agents');
      expect(findViewAllLink().text()).toBe('View all');
      expect(findViewAllLink().attributes('href')).toBe('/groups/acme/-/automate/agents');
    });

    it('links to the project agents page at project scope', () => {
      createComponent({ provide: { projectFullPath: 'acme/app' } });

      expect(findViewAllLink().attributes('href')).toBe('/acme/app/-/automate/agents');
    });
  });

  describe('query variables', () => {
    it('follows the dashboard filters at group scope', async () => {
      const handler = jest.fn().mockResolvedValue(response(sessionDistribution));
      createComponent({ handler, props: { agentClass: 'EXTERNAL', timeframe: 'LAST_30_DAYS' } });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith({
        groupFullPath: 'acme',
        projectFullPath: '',
        isProject: false,
        agentClass: 'EXTERNAL',
        timeframe: 'LAST_30_DAYS',
      });
    });

    it('queries the project at project scope', async () => {
      const handler = jest.fn().mockResolvedValue(response(sessionDistribution, 'project'));
      createComponent({ handler, provide: { projectFullPath: 'acme/app' } });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith({
        groupFullPath: 'acme',
        projectFullPath: 'acme/app',
        isProject: true,
        agentClass: 'ALL',
        timeframe: 'LAST_7_DAYS',
      });
      expect(findDonut().props('slices')).toHaveLength(3);
    });
  });

  describe('with data', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('plots developers per slice and keeps the type as the slice name', () => {
      expect(findDonut().props('slices')).toEqual([
        { name: 'gitlab_duo', label: 'GitLab Duo', value: 2 },
        { name: 'claude-code', label: 'Claude', value: 1 },
        { name: 'unknown', label: 'GitLab MCP server', value: 1 },
      ]);
    });

    it('shows the total developer count in the centre, not the sum of slices', () => {
      expect(findDonut().props()).toMatchObject({
        centerValue: '3',
        centerCaption: 'developers',
        description: 'Developers by AI agent',
        legendPosition: 'right',
        size: 160,
        maxSlices: 10,
        loading: false,
      });
    });

    it('passes the developer total as the percentage base, since slices overlap', () => {
      expect(findDonut().props('percentageTotal')).toBe(3);
    });

    it('does not render an error', () => {
      expect(findAlert().exists()).toBe(false);
    });
  });

  it('formats a large developer total', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(
          response(distribution([slice('chat', 1200)], { totalDevelopers: 1200 })),
        ),
    });
    await waitForPromises();

    expect(findDonut().props('centerValue')).toBe('1,200');
  });

  it.each([
    ['gitlab_duo', 'GitLab Duo'],
    ['claude-code', 'Claude'],
    ['claude-ai', 'Claude.ai'],
    ['cursor', 'Cursor'],
    ['opencode', 'OpenCode'],
    ['chat', 'Chat'],
    ['secrets_fp_detection', 'Secrets fp detection'],
    ['software_development', 'Software development'],
  ])('labels the %s slice as %s', async (name, label) => {
    createComponent({
      handler: jest.fn().mockResolvedValue(response(distribution([slice(name, 5)]))),
    });
    await waitForPromises();

    expect(findDonut().props('slices')).toEqual([{ name, label, value: 5 }]);
  });

  it.each`
    agentClass        | label
    ${'ALL'}          | ${'GitLab MCP server'}
    ${'EXTERNAL'}     | ${'GitLab MCP server'}
    ${'INTERNAL_DAP'} | ${'Other flows'}
  `(
    'labels the unknown slice as $label with $agentClass and keeps its name',
    async ({ agentClass, label }) => {
      createComponent({
        handler: jest.fn().mockResolvedValue(response(distribution([slice('unknown', 5)]))),
        props: { agentClass },
      });
      await waitForPromises();

      expect(findDonut().props('slices')).toEqual([{ name: 'unknown', label, value: 5 }]);
    },
  );

  it('keeps a known agent on the same colour when the other slices change', async () => {
    const colorsFor = async (slices) => {
      createComponent({ handler: jest.fn().mockResolvedValue(response(distribution(slices))) });
      await waitForPromises();
      return findDonut().props('sliceColors');
    };

    const all = await colorsFor([
      slice('claude-code', 4),
      slice('gitlab_duo', 3),
      slice('opencode', 2),
    ]);
    const connected = await colorsFor([slice('claude-code', 4), slice('opencode', 2)]);

    expect(connected.opencode).toBe(all.opencode);
    expect(connected['claude-code']).toBe(all['claude-code']);
    expect(new Set(Object.values(all)).size).toBe(Object.keys(all).length);
  });

  it('uses the singular caption for a single developer', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(response(distribution([slice('chat', 1)], { totalDevelopers: 1 }))),
    });
    await waitForPromises();

    expect(findDonut().props('centerCaption')).toBe('developer');
  });

  // null is what the backend returns while its flag is off.
  it.each([
    ['no slices', distribution([], { totalDevelopers: 0, totalSessions: 0 })],
    ['null', null],
  ])('renders the empty state for %s', async (_, data) => {
    createComponent({ handler: jest.fn().mockResolvedValue(response(data)) });
    await waitForPromises();

    expect(findDonut().props()).toMatchObject({
      slices: [],
      centerValue: '0',
      loading: false,
      emptyText: 'No sessions in this period.',
    });
  });

  it('renders an error instead of the chart when the query fails', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('GraphQL error')) });
    await waitForPromises();

    expect(findAlert().text()).toBe('Failed to load session distribution.');
    expect(findDonut().exists()).toBe(false);
  });

  describe('slice clicks', () => {
    useFakeDate(2026, 9, 19, 10);

    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    let openGovernancePanel;

    const clickSlice = (name, label = 'Slice') =>
      findDonut().vm.$emit('slice-click', { name, label, value: 1 });

    describe('without the side panel, as with the flag off', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('does not make the slices clickable', () => {
        expect(findDonut().props('clickableSlices')).toEqual([]);
      });
    });

    describe('with the side panel', () => {
      const agentFilterOn = {
        aiGovernanceSessionsApi: true,
        aiGovernanceAuditEventsFilters: true,
      };
      const createWithPanel = async (props = {}, glFeatures = agentFilterOn, provide = {}) => {
        openGovernancePanel = jest.fn();
        createComponent({ provide: { openGovernancePanel, glFeatures, ...provide }, props });
        await waitForPromises();
      };
      const clickableSlices = () => findDonut().props('clickableSlices');

      it('makes every slice clickable', async () => {
        await createWithPanel();

        expect(clickableSlices()).toEqual(['gitlab_duo', 'claude-code', 'unknown']);
      });

      describe('when Audit events cannot filter by agent', () => {
        it.each`
          description                  | glFeatures
          ${'the sessions API is off'} | ${{ aiGovernanceSessionsApi: false, aiGovernanceAuditEventsFilters: true }}
          ${'the filters flag is off'} | ${{ aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: false }}
        `(
          'keeps only the GitLab Duo slice clickable with all agents when $description',
          async ({ glFeatures }) => {
            await createWithPanel({ agentClass: 'ALL' }, glFeatures);

            expect(clickableSlices()).toEqual(['gitlab_duo']);
          },
        );

        it('makes no connected agent slice clickable', async () => {
          await createWithPanel({ agentClass: 'EXTERNAL' }, {});

          expect(clickableSlices()).toEqual([]);
        });

        it('keeps the flow type slices clickable on the sessions API, which filters by flow type', async () => {
          await createWithPanel({ agentClass: 'INTERNAL_DAP' }, { aiGovernanceSessionsApi: true });

          expect(clickableSlices()).toEqual(['gitlab_duo', 'claude-code', 'unknown']);
        });

        it('makes no flow type slice clickable with the sessions API off', async () => {
          await createWithPanel({ agentClass: 'INTERNAL_DAP' }, {});

          expect(clickableSlices()).toEqual([]);
        });
      });

      it.each`
        agentClass        | name             | filters
        ${'ALL'}          | ${'gitlab_duo'}  | ${{ agentClass: 'INTERNAL_DAP' }}
        ${'ALL'}          | ${'claude-code'} | ${{ agentClass: 'EXTERNAL', agentType: 'claude-code' }}
        ${'ALL'}          | ${'unknown'}     | ${{ agentClass: 'EXTERNAL', agentType: 'unknown' }}
        ${'EXTERNAL'}     | ${'cursor'}      | ${{ agentClass: 'EXTERNAL', agentType: 'cursor' }}
        ${'EXTERNAL'}     | ${'unknown'}     | ${{ agentClass: 'EXTERNAL', agentType: 'unknown' }}
        ${'INTERNAL_DAP'} | ${'chat'}        | ${{ agentClass: 'INTERNAL_DAP', flowType: 'chat' }}
        ${'INTERNAL_DAP'} | ${'unknown'}     | ${{ agentClass: 'INTERNAL_DAP', flowType: 'unknown' }}
      `(
        'opens Audit events filtered by $filters for the $name slice with $agentClass',
        async ({ agentClass, name, filters }) => {
          await createWithPanel({ agentClass });

          clickSlice(name, 'Slice label');

          expect(openGovernancePanel).toHaveBeenCalledWith('audit-events', {
            filters: { ...filters, startTimeAfter: '2026-10-12' },
            title: 'Slice label',
          });
        },
      );

      it('limits the sessions to the selected date range', async () => {
        await createWithPanel({ timeframe: 'LAST_30_DAYS' });

        clickSlice('claude-code');

        expect(openGovernancePanel).toHaveBeenCalledWith('audit-events', {
          filters: {
            agentClass: 'EXTERNAL',
            agentType: 'claude-code',
            startTimeAfter: '2026-09-19',
          },
          title: 'Slice',
        });
      });

      it('tracks the click as a slice click on the session distribution card', async () => {
        await createWithPanel();
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        clickSlice('claude-code');

        expect(trackEventSpy).toHaveBeenCalledWith(
          'click_card_link_on_ai_governance_dashboard',
          { label: 'session_distribution', property: 'slice' },
          undefined,
        );
      });

      describe('with the GA layout', () => {
        const createGaWithPanel = (props, glFeatures) =>
          createWithPanel(props, glFeatures, { aiGovernanceGaLayout: true });
        const findGaDonut = () => wrapper.findByTestId('slot-body').findComponent(DonutChart);

        it.each`
          description                              | glFeatures                           | expected
          ${'Audit events can filter by agent'}    | ${agentFilterOn}                     | ${['gitlab_duo', 'claude-code', 'unknown']}
          ${'Audit events cannot filter by agent'} | ${{ aiGovernanceSessionsApi: true }} | ${['gitlab_duo']}
        `(
          'passes the same slice names as the card layout when $description',
          async ({ glFeatures, expected }) => {
            await createWithPanel({}, glFeatures);
            expect(clickableSlices()).toEqual(expected);

            await createGaWithPanel({}, glFeatures);
            expect(findGaDonut().props('clickableSlices')).toEqual(expected);
          },
        );

        it('opens Audit events for the clicked slice', async () => {
          await createGaWithPanel();

          findGaDonut().vm.$emit('slice-click', { name: 'claude-code', label: 'Claude', value: 1 });

          expect(openGovernancePanel).toHaveBeenCalledWith('audit-events', {
            filters: {
              agentClass: 'EXTERNAL',
              agentType: 'claude-code',
              startTimeAfter: '2026-10-12',
            },
            title: 'Claude',
          });
        });
      });
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    beforeEach(() => {
      createComponent();
    });

    it('marks the view-all link as a card link click on the session distribution card', () => {
      expect(findViewAllLink().attributes()).toMatchObject({
        'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
        'data-event-label': 'session_distribution',
        'data-event-property': 'view_all',
      });
    });

    it('tracks a click on the view-all link', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="view-all-link"]');

      expect(trackEventSpy).toHaveBeenCalledWith('click_card_link_on_ai_governance_dashboard', {
        label: 'session_distribution',
        property: 'view_all',
      });
    });
  });
});
