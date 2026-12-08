import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlBadge } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useFakeDate } from 'helpers/fake_date';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { visitUrl } from '~/lib/utils/url_utility';
import ToolCallsCard from 'ee/ai/governance/components/dashboard/cards/tool_calls_card.vue';
import getAiGovernanceToolCallsQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_tool_calls.query.graphql';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn(),
}));

Vue.use(VueApollo);

const toolNode = (toolName, count, { title = toolName, actionType = null } = {}) => ({
  __typename: 'AiGovernanceToolCall',
  toolName,
  title,
  actionType,
  count,
});

const toolCallsResponse = (nodes, { isProject = false, approximate = false } = {}) => {
  const report = { __typename: 'AiGovernanceToolCallsReport', nodes, approximate };

  return {
    data: {
      group: isProject
        ? null
        : { __typename: 'Group', id: 'gid://gitlab/Group/1', aiGovernanceToolCalls: report },
      project: isProject
        ? { __typename: 'Project', id: 'gid://gitlab/Project/2', aiGovernanceToolCalls: report }
        : null,
    },
  };
};

describe('ToolCallsCard', () => {
  let wrapper;

  const createComponent = ({ props = {}, provide = {}, handler, directives = {} } = {}) => {
    const apolloProvider = createMockApollo([
      [
        getAiGovernanceToolCallsQuery,
        handler ?? jest.fn().mockResolvedValue(toolCallsResponse([])),
      ],
    ]);

    wrapper = mountExtended(ToolCallsCard, {
      apolloProvider,
      propsData: props,
      directives,
      provide: {
        projectId: null,
        groupFullPath: 'gitlab-duo',
        projectFullPath: null,
        glFeatures: { aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: true },
        ...provide,
      },
    });
  };

  const findRows = () => wrapper.findAllByTestId('tool-call-row');
  const findEmptyState = () => wrapper.findByTestId('empty-state');
  const findViewAllLink = () => wrapper.findByTestId('view-all-link');
  const findApproximateNote = () => wrapper.findByTestId('approximate-note');
  const findAlert = () => wrapper.findComponent(GlAlert);

  it('shows the GA title with the GA layout', () => {
    createComponent({ provide: { aiGovernanceGaLayout: true } });

    expect(wrapper.find('h3').text()).toBe('Most called tools');
  });

  it('renders a row per tool with name and call count', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)])),
    });
    await waitForPromises();

    expect(findRows()).toHaveLength(1);
    const row = findRows().at(0);
    expect(row.find('[data-testid="tool-name"]').text()).toBe('Bash');
    expect(row.find('[data-testid="tool-count"]').text()).toBe('4 calls');
  });

  it('shows the Tool management title and action type of a governed tool', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(
        toolCallsResponse([
          toolNode('gitlab_merge_request_search', 2, {
            title: 'GitLab Merge Request Search',
            actionType: 'READ',
          }),
        ]),
      ),
    });
    await waitForPromises();

    const row = findRows().at(0);
    expect(row.find('[data-testid="tool-name"]').text()).toBe('GitLab Merge Request Search');
    expect(row.findComponent(GlBadge).text()).toBe('READ');
    expect(row.findComponent(GlBadge).props('variant')).toBe('info');
  });

  it.each([
    ['WRITE', 'warning'],
    ['DESTROY', 'danger'],
  ])('uses the Tool management badge variant for %s', async (actionType, variant) => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(toolCallsResponse([toolNode('run_command', 1, { actionType })])),
    });
    await waitForPromises();

    expect(findRows().at(0).findComponent(GlBadge).props('variant')).toBe(variant);
  });

  it('shows the recorded name without a badge when no rule governs the tool', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(toolCallsResponse([toolNode('orbit_invoke_command', 11)])),
    });
    await waitForPromises();

    const row = findRows().at(0);
    expect(row.find('[data-testid="tool-name"]').text()).toBe('orbit_invoke_command');
    expect(row.findComponent(GlBadge).exists()).toBe(false);
  });

  it('renders tools in the order returned by the backend', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(toolCallsResponse([toolNode('Bash', 9), toolNode('create_issue', 3)])),
    });
    await waitForPromises();

    const names = findRows().wrappers.map((row) => row.find('[data-testid="tool-name"]').text());
    expect(names).toEqual(['Bash', 'create_issue']);
  });

  it('shows the approximate note when the backend flags approximate counts', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)], { approximate: true })),
    });
    await waitForPromises();

    expect(findApproximateNote().exists()).toBe(true);
  });

  it('hides the approximate note when counts are exact', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)], { approximate: false })),
    });
    await waitForPromises();

    expect(findApproximateNote().exists()).toBe(false);
  });

  describe('row links', () => {
    useFakeDate(2026, 9, 19, 10);

    it.each([
      ['LAST_7_DAYS', '2026-10-12'],
      ['LAST_30_DAYS', '2026-09-19'],
    ])(
      'links each row to the audit report for that tool over the %s window',
      async (timeframe, startTimeAfter) => {
        createComponent({
          props: { timeframe },
          handler: jest.fn().mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)])),
        });
        await waitForPromises();

        expect(findRows().at(0).attributes('href')).toBe(
          `?tab=agent-artifacts&toolName=Bash&startTimeAfter=${startTimeAfter}`,
        );
      },
    );

    it('carries the agent class it is given', async () => {
      createComponent({
        props: { agentClass: 'EXTERNAL' },
        handler: jest.fn().mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)])),
      });
      await waitForPromises();

      expect(findRows().at(0).attributes('href')).toBe(
        '?tab=agent-artifacts&toolName=Bash&agentClass=EXTERNAL&startTimeAfter=2026-10-12',
      );
    });

    it.each`
      description                  | glFeatures
      ${'the sessions API is off'} | ${{ aiGovernanceSessionsApi: false, aiGovernanceAuditEventsFilters: true }}
      ${'the filters flag is off'} | ${{ aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: false }}
    `(
      'links without the tool when $description, since the report cannot filter by it',
      async ({ glFeatures }) => {
        createComponent({
          provide: { glFeatures },
          handler: jest.fn().mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)])),
        });
        await waitForPromises();

        expect(findRows().at(0).attributes('href')).toBe(
          '?tab=agent-artifacts&startTimeAfter=2026-10-12',
        );
      },
    );

    it('filters on the recorded tool name, not the display title', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(
          toolCallsResponse([
            toolNode('gitlab_search_merge_requests', 4, {
              title: 'GitLab Merge Request Search',
              actionType: 'READ',
            }),
          ]),
        ),
      });
      await waitForPromises();

      expect(findRows().at(0).attributes('href')).toContain(
        'toolName=gitlab_search_merge_requests',
      );
    });
  });

  describe('with the side panel', () => {
    useFakeDate(2026, 9, 19, 10);

    const openGovernancePanel = jest.fn();
    // Returns whether the card stopped the link, then stops it anyway, since jsdom cannot navigate.
    const clickRow = (init = {}) => {
      let preventedByCard;
      const stopNavigation = (event) => {
        preventedByCard = event.defaultPrevented;
        event.preventDefault();
      };

      wrapper.element.addEventListener('click', stopNavigation);
      findRows()
        .at(0)
        .element.dispatchEvent(
          new MouseEvent('click', { bubbles: true, cancelable: true, ...init }),
        );
      wrapper.element.removeEventListener('click', stopNavigation);

      return preventedByCard;
    };

    const createWithTool = async (provide = { openGovernancePanel }) => {
      createComponent({
        props: { agentClass: 'EXTERNAL' },
        provide,
        handler: jest
          .fn()
          .mockResolvedValue(
            toolCallsResponse([
              toolNode('gitlab_search_merge_requests', 4, { title: 'GitLab Merge Request Search' }),
            ]),
          ),
      });
      await waitForPromises();
    };

    it('opens the sessions that called the tool in the panel, titled with the tool', async () => {
      await createWithTool();

      expect(clickRow()).toBe(true);
      expect(openGovernancePanel).toHaveBeenCalledWith('audit-events', {
        filters: {
          toolName: 'gitlab_search_merge_requests',
          agentClass: 'EXTERNAL',
          startTimeAfter: '2026-10-12',
        },
        title: 'GitLab Merge Request Search',
      });
    });

    it('follows the link when there is no panel to open, as with the flag off', async () => {
      await createWithTool({});

      expect(clickRow()).toBe(false);
    });

    it.each`
      description                  | glFeatures
      ${'the sessions API is off'} | ${{ aiGovernanceSessionsApi: false, aiGovernanceAuditEventsFilters: true }}
      ${'the filters flag is off'} | ${{ aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: false }}
    `(
      'follows the link when $description, since the panel could not filter by tool',
      async ({ glFeatures }) => {
        await createWithTool({ openGovernancePanel, glFeatures });

        expect(clickRow()).toBe(false);
        expect(openGovernancePanel).not.toHaveBeenCalled();
      },
    );

    it.each(['metaKey', 'ctrlKey', 'shiftKey'])('follows the link on %s-click', async (key) => {
      await createWithTool();

      expect(clickRow({ [key]: true })).toBe(false);
      expect(openGovernancePanel).not.toHaveBeenCalled();
    });
  });

  it('links to the tool management tab', async () => {
    createComponent();
    await waitForPromises();

    expect(findViewAllLink().attributes('aria-label')).toBe('View all tools in tool management');
    expect(findViewAllLink().text()).toBe('View all');
    expect(findViewAllLink().attributes('href')).toBe('?tab=tool-management');
  });

  it('queries tool calls scoped to the group', async () => {
    const handler = jest.fn().mockResolvedValue(toolCallsResponse([]));
    createComponent({ handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(
      expect.objectContaining({
        groupFullPath: 'gitlab-duo',
        isProject: false,
        timeframe: 'LAST_7_DAYS',
      }),
    );
  });

  it('queries tool calls scoped to the project in project mode', async () => {
    const handler = jest.fn().mockResolvedValue(toolCallsResponse([], { isProject: true }));
    createComponent({ provide: { projectId: '2', projectFullPath: 'gitlab-duo/test' }, handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(
      expect.objectContaining({
        projectFullPath: 'gitlab-duo/test',
        isProject: true,
      }),
    );
  });

  it('defaults to the ALL agent class', async () => {
    const handler = jest.fn().mockResolvedValue(toolCallsResponse([]));
    createComponent({ handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ agentClass: 'ALL' }));
  });

  it('segments the tool calls by the agent class it is given', async () => {
    const handler = jest.fn().mockResolvedValue(toolCallsResponse([]));
    createComponent({ props: { agentClass: 'INTERNAL_DAP' }, handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ agentClass: 'INTERNAL_DAP' }));
  });

  it('re-runs the query when the agent class changes', async () => {
    const handler = jest.fn().mockResolvedValue(toolCallsResponse([]));
    createComponent({ handler });
    await waitForPromises();

    await wrapper.setProps({ agentClass: 'EXTERNAL' });
    await waitForPromises();

    expect(handler).toHaveBeenLastCalledWith(expect.objectContaining({ agentClass: 'EXTERNAL' }));
  });

  it('queries the timeframe it is given', async () => {
    const handler = jest.fn().mockResolvedValue(toolCallsResponse([]));
    createComponent({ props: { timeframe: 'LAST_30_DAYS' }, handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ timeframe: 'LAST_30_DAYS' }));
  });

  it('re-runs the query when the timeframe changes', async () => {
    const handler = jest.fn().mockResolvedValue(toolCallsResponse([]));
    createComponent({ handler });
    await waitForPromises();

    await wrapper.setProps({ timeframe: 'LAST_30_DAYS' });
    await waitForPromises();

    expect(handler).toHaveBeenLastCalledWith(
      expect.objectContaining({ timeframe: 'LAST_30_DAYS' }),
    );
  });

  it('shows the empty state when there are no tool calls', async () => {
    createComponent();
    await waitForPromises();

    expect(findRows()).toHaveLength(0);
    expect(findEmptyState().exists()).toBe(true);
  });

  it('shows the empty state when the backend returns no report', async () => {
    const response = toolCallsResponse([]);
    response.data.group.aiGovernanceToolCalls = null;
    createComponent({ handler: jest.fn().mockResolvedValue(response) });
    await waitForPromises();

    expect(findRows()).toHaveLength(0);
    expect(findEmptyState().exists()).toBe(true);
    expect(findAlert().exists()).toBe(false);
  });

  it('shows an error alert when the query fails', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('failed')) });
    await waitForPromises();

    expect(findAlert().exists()).toBe(true);
  });

  it('clears the error alert when a later query succeeds', async () => {
    const handler = jest
      .fn()
      .mockRejectedValueOnce(new Error('failed'))
      .mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)]));
    createComponent({ handler });
    await waitForPromises();

    expect(findAlert().exists()).toBe(true);

    await wrapper.setProps({ timeframe: 'LAST_30_DAYS' });
    await waitForPromises();

    expect(findAlert().exists()).toBe(false);
    expect(findRows()).toHaveLength(1);
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const CARD_LINK_EVENT = 'click_card_link_on_ai_governance_dashboard';

    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(toolCallsResponse([toolNode('Bash', 4)])),
      });
      await waitForPromises();
    });

    it('marks the view-all link as a card link click on the top tools card', () => {
      expect(findViewAllLink().attributes()).toMatchObject({
        'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
        'data-event-label': 'top_tools',
        'data-event-property': 'view_all',
      });
    });

    it('tracks a click on the view-all link', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="view-all-link"]');

      expect(trackEventSpy).toHaveBeenCalledWith('click_card_link_on_ai_governance_dashboard', {
        label: 'top_tools',
        property: 'view_all',
      });
    });

    it('marks each row as a card link click on the top tools card', () => {
      expect(findRows().at(0).attributes()).toMatchObject({
        'data-event-tracking': CARD_LINK_EVENT,
        'data-event-label': 'top_tools',
        'data-event-property': 'row',
      });
    });

    it('tracks a row click', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="tool-call-row"]');

      expect(trackEventSpy).toHaveBeenCalledWith(CARD_LINK_EVENT, {
        label: 'top_tools',
        property: 'row',
      });
    });
  });

  describe('table in the GA layout', () => {
    useFakeDate(2026, 9, 19, 10);

    const findTable = () => wrapper.findByTestId('tool-calls-table');
    const findSquares = () => wrapper.findAllByTestId('tool-action-square');
    const findLinks = () => wrapper.findAllByTestId('tool-link');

    const tools = [
      toolNode('read_file', 62400, { title: 'Read File', actionType: 'READ' }),
      toolNode('create_mr', 14200, { title: 'Create Mr', actionType: 'WRITE' }),
      toolNode('delete_branch', 56000, { title: 'Delete Branch', actionType: 'DESTROY' }),
      toolNode('Bash', 41200),
    ];

    const createGaComponent = async ({ provide = {}, approximate = false } = {}) => {
      createComponent({
        props: { agentClass: 'EXTERNAL' },
        provide: { aiGovernanceGaLayout: true, ...provide },
        handler: jest.fn().mockResolvedValue(toolCallsResponse(tools, { approximate })),
        directives: { GlTooltip: createMockDirective('gl-tooltip') },
      });
      await waitForPromises();
    };

    it('renders a table with a header in place of the list rows', async () => {
      await createGaComponent();

      expect(
        findTable()
          .findAll('thead th')
          .wrappers.map((th) => th.text()),
      ).toEqual(['Tool', 'Calls']);
      expect(findTable().findAll('tbody tr')).toHaveLength(4);
      expect(findRows()).toHaveLength(0);
    });

    it('shows each tool with its name and call count, and no action badge', async () => {
      await createGaComponent();

      const cells = findTable().findAll('tbody tr').at(0).findAll('th, td');
      expect(cells.at(0).find('[data-testid="tool-link"]').text()).toBe('Read File');
      expect(cells.at(1).text()).toBe('62,400');
      expect(wrapper.findAllComponents(GlBadge)).toHaveLength(0);
    });

    it.each`
      index | squareClass            | label
      ${0}  | ${'gl-bg-blue-500'}    | ${'Read'}
      ${1}  | ${'gl-bg-orange-500'}  | ${'Write'}
      ${2}  | ${'gl-bg-red-500'}     | ${'Destructive'}
      ${3}  | ${'gl-bg-neutral-400'} | ${'Unclassified'}
    `(
      'shows a $squareClass square named "$label", for row $index',
      async ({ index, squareClass, label }) => {
        await createGaComponent();

        const square = findSquares().at(index);
        expect(square.classes()).toContain(squareClass);
        expect(getBinding(square.element, 'gl-tooltip')).toBeDefined();
        expect(square.attributes('title')).toBe(label);
        expect(wrapper.findAllByTestId('tool-action-label').at(index).text()).toBe(label);
      },
    );

    it('links the tool name to its sessions, tracked as a row click', async () => {
      await createGaComponent();

      expect(findLinks().at(0).attributes()).toMatchObject({
        href: '?tab=agent-artifacts&toolName=read_file&agentClass=EXTERNAL&startTimeAfter=2026-10-12',
        'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
        'data-event-label': 'top_tools',
        'data-event-property': 'row',
      });
    });

    it('opens the sessions that called the tool in the panel from its name', async () => {
      const openGovernancePanel = jest.fn();
      await createGaComponent({ provide: { openGovernancePanel } });

      await findLinks().at(0).trigger('click');

      expect(openGovernancePanel).toHaveBeenCalledWith('audit-events', {
        filters: { toolName: 'read_file', agentClass: 'EXTERNAL', startTimeAfter: '2026-10-12' },
        title: 'Read File',
      });
    });

    it('shows the approximate note under the table', async () => {
      await createGaComponent({ approximate: true });

      expect(findApproximateNote().element.tagName).toBe('P');
      expect(findApproximateNote().text()).toBe('Counts are approximate on this instance.');
    });

    it('keeps the list rows and the action badges without the GA layout', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(toolCallsResponse(tools)),
      });
      await waitForPromises();

      expect(findTable().exists()).toBe(false);
      expect(findRows()).toHaveLength(4);
      expect(findRows().at(0).findComponent(GlBadge).text()).toBe('READ');
      expect(findSquares()).toHaveLength(0);
    });

    describe('clicking a row', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();
      const toolHref =
        '?tab=agent-artifacts&toolName=read_file&agentClass=EXTERNAL&startTimeAfter=2026-10-12';
      const findFirstRow = () => findTable().findAll('tbody tr').at(0);
      const clickRow = (options) => findFirstRow().findAll('td').at(0).trigger('click', options);

      it('opens the sessions that called the tool from anywhere on the row, tracked', async () => {
        const openGovernancePanel = jest.fn();
        await createGaComponent({ provide: { openGovernancePanel } });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        await clickRow();

        expect(openGovernancePanel).toHaveBeenCalledWith(
          'audit-events',
          expect.objectContaining({ title: 'Read File' }),
        );
        expect(trackEventSpy).toHaveBeenCalledWith(
          'click_card_link_on_ai_governance_dashboard',
          { label: 'top_tools', property: 'row' },
          undefined,
        );
        expect(visitUrl).not.toHaveBeenCalled();
      });

      it('opens the sessions link in a new tab on a modified click', async () => {
        const openGovernancePanel = jest.fn();
        await createGaComponent({ provide: { openGovernancePanel } });

        await clickRow({ metaKey: true });

        expect(openGovernancePanel).not.toHaveBeenCalled();
        expect(visitUrl).toHaveBeenCalledWith(toolHref, true);
      });

      it('follows the sessions link without the side panel', async () => {
        await createGaComponent();

        await clickRow();

        expect(visitUrl).toHaveBeenCalledWith(toolHref, false);
      });

      it('makes the row the one keyboard stop, described as opening the details', async () => {
        await createGaComponent();

        const hint = wrapper.find(`#${findFirstRow().attributes('aria-describedby')}`);
        expect(findFirstRow().attributes('tabindex')).toBe('0');
        expect(findLinks().at(0).attributes('tabindex')).toBe('-1');
        expect(hint.text()).toBe('Opens the details');
      });
    });
  });
});
