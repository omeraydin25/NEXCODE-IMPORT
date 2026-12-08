import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlBadge, GlIcon, GlPopover } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import McpServerActivityCard from 'ee/ai/governance/components/dashboard/cards/mcp_server_activity_card.vue';
import getMcpServersQuery from 'ee/ai/governance/graphql/queries/get_mcp_servers.query.graphql';

Vue.use(VueApollo);

const serverNode = (
  id,
  name,
  { blockStatus = 'ACTIVE', description = `${name} description` } = {},
) => ({
  __typename: 'AiCatalogMcpServer',
  id: `gid://gitlab/Ai::Catalog::McpServer/${id}`,
  name,
  description,
  url: `https://mcp.example.com/${id}`,
  blockStatus,
});

const mcpServersResponse = (nodes) => ({
  data: {
    aiCatalogMcpServers: {
      __typename: 'AiCatalogMcpServerConnection',
      nodes,
      pageInfo: {
        __typename: 'PageInfo',
        hasNextPage: false,
        hasPreviousPage: false,
        startCursor: null,
        endCursor: null,
      },
    },
  },
});

describe('McpServerActivityCard', () => {
  let wrapper;

  const createComponent = ({ provide = {}, handler } = {}) => {
    const apolloProvider = createMockApollo([
      [getMcpServersQuery, handler ?? jest.fn().mockResolvedValue(mcpServersResponse([]))],
    ]);

    wrapper = mountExtended(McpServerActivityCard, {
      apolloProvider,
      provide: {
        groupFullPath: 'gitlab-org',
        projectFullPath: '',
        ...provide,
      },
    });
  };

  const findRows = () => wrapper.findAllByTestId('mcp-server-row');
  const findStatusBadges = () => wrapper.findAllComponentsByTestId('mcp-server-status-badge');
  const findEmptyState = () => wrapper.findByTestId('empty-state');
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findViewAllLink = () => wrapper.findByTestId('view-all-link');
  const findDescriptions = () => wrapper.findAllByTestId('mcp-server-description');
  const findPopovers = () => wrapper.findAllComponents(GlPopover);

  it('renders a row per MCP server with an Active status', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(
          mcpServersResponse([serverNode(1, 'Filesystem'), serverNode(2, 'GitHub')]),
        ),
    });
    await waitForPromises();

    expect(findRows()).toHaveLength(2);
    expect(findRows().at(0).text()).toContain('Filesystem');
    expect(findStatusBadges().at(0).text()).toBe('Active');
    expect(findStatusBadges().at(0).props('variant')).toBe('success');
  });

  it('renders a popover with the full description for each described server', async () => {
    const longDescription =
      'A very long MCP server description that does not fit on a single truncated row';
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(
          mcpServersResponse([
            serverNode(1, 'Filesystem', { description: longDescription }),
            serverNode(2, 'GitHub'),
          ]),
        ),
    });
    await waitForPromises();

    expect(findPopovers()).toHaveLength(2);
    expect(findPopovers().at(0).text()).toBe(longDescription);
    expect(findPopovers().at(0).props('target')).toBe(findDescriptions().at(0).attributes('id'));
    expect(findDescriptions().at(0).attributes('tabindex')).toBe('0');
    expect(findPopovers().at(1).props('target')).not.toBe(findPopovers().at(0).props('target'));
  });

  it.each([null, ''])('renders no popover when the description is %p', async (description) => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(mcpServersResponse([serverNode(1, 'Filesystem', { description })])),
    });
    await waitForPromises();

    expect(findRows()).toHaveLength(1);
    expect(findDescriptions()).toHaveLength(0);
    expect(findPopovers()).toHaveLength(0);
  });

  it('shows a Blocked status for blocked servers', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(
          mcpServersResponse([
            serverNode(1, 'Filesystem'),
            serverNode(2, 'Blocked one', { blockStatus: 'BLOCKED' }),
          ]),
        ),
    });
    await waitForPromises();

    const badge = findRows().at(1).findComponent(GlBadge);
    expect(badge.text()).toBe('Blocked');
    expect(badge.props('variant')).toBe('danger');
  });

  it('scopes the query to the group', async () => {
    const handler = jest.fn().mockResolvedValue(mcpServersResponse([]));
    createComponent({ handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(
      expect.objectContaining({
        groupFullPath: 'gitlab-org',
        projectFullPath: null,
        first: 5,
      }),
    );
  });

  it('scopes the query to the project in project mode', async () => {
    const handler = jest.fn().mockResolvedValue(mcpServersResponse([]));
    createComponent({ provide: { projectFullPath: 'gitlab-org/test' }, handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(
      expect.objectContaining({
        projectFullPath: 'gitlab-org/test',
        groupFullPath: null,
        first: 5,
      }),
    );
  });

  it('links to the MCP registry tab', async () => {
    createComponent();
    await waitForPromises();

    expect(findViewAllLink().attributes('aria-label')).toBe(
      'View all MCP servers in the MCP registry',
    );
    expect(findViewAllLink().text()).toBe('View all');
    expect(findViewAllLink().attributes('href')).toBe('?tab=mcp-registry');
  });

  it('shows the empty state when no servers exist', async () => {
    createComponent();
    await waitForPromises();

    expect(findRows()).toHaveLength(0);
    expect(findEmptyState().exists()).toBe(true);
  });

  it('shows an error alert when the query fails', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('failed')) });
    await waitForPromises();

    expect(findAlert().exists()).toBe(true);
  });

  it('clears the error state when a later fetch succeeds', async () => {
    const handler = jest
      .fn()
      .mockRejectedValueOnce(new Error('failed'))
      .mockResolvedValue(mcpServersResponse([serverNode(1, 'Alpha')]));
    createComponent({ handler });
    await waitForPromises();

    expect(findAlert().exists()).toBe(true);

    wrapper.vm.$apollo.queries.mcpServers.refetch();
    await waitForPromises();

    expect(findAlert().exists()).toBe(false);
    expect(findRows()).toHaveLength(1);
  });

  it('states that it is not scoped to the selected date range', async () => {
    createComponent();
    await waitForPromises();

    expect(wrapper.findByTestId('card-footnote').text()).toBe(
      'Shows the current registry, not filtered by date range.',
    );
  });

  describe('with the side panel', () => {
    const openGovernancePanel = jest.fn();
    const findOpenButtons = () => wrapper.findAllByTestId('mcp-server-open');

    it('opens a server in the panel', async () => {
      createComponent({
        provide: { openGovernancePanel, permittedTabs: ['dashboard', 'mcp-registry'] },
        handler: jest.fn().mockResolvedValue(mcpServersResponse([serverNode(7, 'Linear')])),
      });
      await waitForPromises();
      findOpenButtons().at(0).trigger('click');

      expect(openGovernancePanel).toHaveBeenCalledWith('mcp-server', {
        serverId: 'gid://gitlab/Ai::Catalog::McpServer/7',
        title: 'Linear',
      });
    });

    it('keeps the name as plain text without access to the MCP registry, since Block would fail', async () => {
      createComponent({
        provide: { openGovernancePanel, permittedTabs: ['dashboard'] },
        handler: jest.fn().mockResolvedValue(mcpServersResponse([serverNode(7, 'Linear')])),
      });
      await waitForPromises();

      expect(findOpenButtons()).toHaveLength(0);
    });

    it('keeps the name as plain text when the panel is off', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(mcpServersResponse([serverNode(7, 'Linear')])),
      });
      await waitForPromises();

      expect(findOpenButtons()).toHaveLength(0);
      expect(findRows().at(0).text()).toContain('Linear');
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const CARD_LINK_EVENT = 'click_card_link_on_ai_governance_dashboard';

    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(mcpServersResponse([serverNode(1, 'Filesystem')])),
      });
      await waitForPromises();
    });

    it('marks the view-all link as a card link click on the MCP servers card', () => {
      expect(findViewAllLink().attributes()).toMatchObject({
        'data-event-tracking': CARD_LINK_EVENT,
        'data-event-label': 'mcp_servers',
        'data-event-property': 'view_all',
      });
    });

    it('leaves the rows untracked when they cannot open the panel', () => {
      expect(findRows().at(0).attributes()).not.toHaveProperty('data-event-tracking');
      expect(findRows().at(0).find('[data-event-tracking]').exists()).toBe(false);
    });

    it('tracks opening a server in the panel as a row click on the MCP servers card', async () => {
      createComponent({
        provide: { openGovernancePanel: jest.fn(), permittedTabs: ['dashboard', 'mcp-registry'] },
        handler: jest.fn().mockResolvedValue(mcpServersResponse([serverNode(1, 'Filesystem')])),
      });
      await waitForPromises();
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="mcp-server-open"]');

      expect(trackEventSpy).toHaveBeenCalledWith(CARD_LINK_EVENT, {
        label: 'mcp_servers',
        property: 'row',
      });
    });

    it('tracks a click on the view-all link', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="view-all-link"]');

      expect(trackEventSpy).toHaveBeenCalledWith(CARD_LINK_EVENT, {
        label: 'mcp_servers',
        property: 'view_all',
      });
    });
  });

  describe('table in the GA layout', () => {
    const openGovernancePanel = jest.fn();

    const findTable = () => wrapper.findByTestId('mcp-server-table');
    const findBlockedBadges = () => wrapper.findAllComponentsByTestId('mcp-server-blocked-badge');

    const createGaComponent = async (provide = {}) => {
      createComponent({
        provide: { aiGovernanceGaLayout: true, ...provide },
        handler: jest
          .fn()
          .mockResolvedValue(
            mcpServersResponse([
              serverNode(1, 'Sentry MCP'),
              serverNode(2, 'Toolhub MCP', { blockStatus: 'BLOCKED' }),
            ]),
          ),
      });
      await waitForPromises();
    };

    it('renders a table with a header in place of the list rows', async () => {
      await createGaComponent();

      expect(
        findTable()
          .findAll('thead th')
          .wrappers.map((th) => th.text()),
      ).toEqual(['Name']);
      expect(findTable().findAll('tbody tr')).toHaveLength(2);
      expect(findRows()).toHaveLength(0);
    });

    it('shows an MCP icon block and the name, with no description or Active badge', async () => {
      await createGaComponent();

      const firstRow = findTable().findAll('tbody tr').at(0);
      expect(firstRow.text()).toBe('Sentry MCP');
      expect(
        wrapper.findAllByTestId('mcp-server-icon').at(0).findComponent(GlIcon).props('name'),
      ).toBe('mcp');
      expect(findDescriptions()).toHaveLength(0);
      expect(findPopovers()).toHaveLength(0);
      expect(findStatusBadges()).toHaveLength(0);
    });

    it('marks a blocked server with a Blocked badge', async () => {
      await createGaComponent();

      expect(findBlockedBadges()).toHaveLength(1);
      expect(findBlockedBadges().at(0).text()).toBe('Blocked');
      expect(findBlockedBadges().at(0).props()).toMatchObject({
        variant: 'danger',
        icon: 'cancel',
      });
      expect(findTable().findAll('tbody tr').at(1).text()).toContain('Toolhub MCP');
    });

    it('opens a server in the panel from its name', async () => {
      await createGaComponent({
        openGovernancePanel,
        permittedTabs: ['dashboard', 'mcp-registry'],
      });

      await wrapper.findByTestId('mcp-server-open').trigger('click');

      expect(openGovernancePanel).toHaveBeenCalledWith('mcp-server', {
        serverId: 'gid://gitlab/Ai::Catalog::McpServer/1',
        title: 'Sentry MCP',
      });
    });

    it('keeps the name as plain text when the panel cannot open', async () => {
      await createGaComponent();

      expect(findTable().text()).toContain('Sentry MCP');
      expect(wrapper.findByTestId('mcp-server-open').exists()).toBe(false);
    });

    it('keeps the list rows, the badges and the descriptions without the GA layout', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(mcpServersResponse([serverNode(1, 'Sentry MCP')])),
      });
      await waitForPromises();

      expect(findTable().exists()).toBe(false);
      expect(findRows()).toHaveLength(1);
      expect(findStatusBadges().at(0).text()).toBe('Active');
      expect(findDescriptions()).toHaveLength(1);
    });

    describe('clicking a row', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();
      const findFirstRow = () => findTable().findAll('tbody tr').at(0);
      const createWithPanel = (openPanel = jest.fn()) =>
        createGaComponent({
          openGovernancePanel: openPanel,
          permittedTabs: ['dashboard', 'mcp-registry'],
        });

      it('opens the server in the panel from anywhere on the row, tracked', async () => {
        const openPanel = jest.fn();
        await createWithPanel(openPanel);
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        await findFirstRow().find('th').trigger('click');

        expect(openPanel).toHaveBeenCalledWith('mcp-server', {
          serverId: 'gid://gitlab/Ai::Catalog::McpServer/1',
          title: 'Sentry MCP',
        });
        expect(trackEventSpy).toHaveBeenCalledWith(
          'click_card_link_on_ai_governance_dashboard',
          { label: 'mcp_servers', property: 'row' },
          undefined,
        );
      });

      it('makes the row the one described keyboard stop when a server can open', async () => {
        await createWithPanel();

        const hint = wrapper.find(`#${findFirstRow().attributes('aria-describedby')}`);
        expect(findFirstRow().attributes('tabindex')).toBe('0');
        expect(wrapper.findByTestId('mcp-server-open').attributes('tabindex')).toBe('-1');
        expect(hint.text()).toBe('Opens the details');
      });

      it('leaves the rows out of the tab order when the panel cannot open', async () => {
        await createGaComponent();

        expect(findFirstRow().attributes('tabindex')).toBeUndefined();
        expect(findFirstRow().attributes('aria-describedby')).toBeUndefined();
      });
    });
  });
});
