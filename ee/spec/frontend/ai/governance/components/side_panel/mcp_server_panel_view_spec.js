import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlBadge } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import McpServerPanelView from 'ee/ai/governance/components/side_panel/mcp_server_panel_view.vue';
import McpServerBlockButton from 'ee/ai/governance/components/mcp_registry/mcp_server_block_button.vue';
import getMcpServerQuery from 'ee/ai/governance/graphql/queries/get_mcp_server.query.graphql';
import setMcpServerBlockMutation from 'ee/ai/governance/graphql/mutations/set_mcp_server_block.mutation.graphql';

Vue.use(VueApollo);

const SERVER_ID = 'gid://gitlab/Ai::Catalog::McpServer/7';

const serverResponse = (server = {}) => ({
  data: {
    aiCatalogMcpServer: {
      __typename: 'AiCatalogMcpServer',
      id: SERVER_ID,
      name: 'Linear',
      description: 'Linear issues for agents',
      url: 'https://mcp.linear.app/mcp',
      transport: 'HTTP',
      authType: 'OAUTH',
      blockStatus: 'ACTIVE',
      ...server,
    },
  },
});

describe('McpServerPanelView', () => {
  let wrapper;
  let queryHandler;

  const createComponent = ({
    handler = jest.fn().mockResolvedValue(serverResponse()),
    provide = { groupFullPath: 'gitlab-duo', projectFullPath: '' },
  } = {}) => {
    queryHandler = handler;
    wrapper = mountExtended(McpServerPanelView, {
      apolloProvider: createMockApollo([[getMcpServerQuery, queryHandler]]),
      propsData: { serverId: SERVER_ID },
      provide,
      stubs: { McpServerBlockButton: true },
    });
  };

  const findStatus = () => wrapper.findComponent(GlBadge);
  const findBlockButton = () => wrapper.findComponent(McpServerBlockButton);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findUrl = () => wrapper.findByTestId('mcp-server-url');

  it('loads the server with its status in the group', async () => {
    createComponent();
    await waitForPromises();

    expect(queryHandler).toHaveBeenCalledWith({
      id: SERVER_ID,
      groupFullPath: 'gitlab-duo',
      projectFullPath: null,
    });
  });

  describe('once loaded', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('shows the status and the Block button for that server', () => {
      expect(findStatus().text()).toBe('Active');
      expect(findStatus().props('variant')).toBe('success');
      expect(findBlockButton().props('server')).toMatchObject({
        id: SERVER_ID,
        blockStatus: 'ACTIVE',
      });
    });

    it('shows the description and links the connection', () => {
      expect(wrapper.text()).toContain('Linear issues for agents');
      expect(findUrl().attributes('href')).toBe('https://mcp.linear.app/mcp');
    });

    it('shows how the server is reached, with the AI Catalog labels', () => {
      expect(wrapper.text()).toContain('Transport protocol');
      expect(wrapper.text()).toContain('HTTP');
      expect(wrapper.text()).toContain('Authentication method');
      expect(wrapper.text()).toContain('OAuth');
    });

    it('names the action in full on the Block button', () => {
      expect(findBlockButton().props('blockText')).toBe('Block server');
    });

    it('shows an error when the block fails, and clears it on the next try', async () => {
      findBlockButton().vm.$emit('error');
      await Vue.nextTick();

      expect(wrapper.findByTestId('mcp-mutation-error').exists()).toBe(true);

      findBlockButton().vm.$emit('toggle');
      await Vue.nextTick();

      expect(wrapper.findByTestId('mcp-mutation-error').exists()).toBe(false);
    });
  });

  it('shows the server as Blocked once Block saves', async () => {
    const blockHandler = jest.fn().mockResolvedValue({
      data: {
        aiCatalogMcpServerSetBlock: {
          __typename: 'AiCatalogMcpServerSetBlockPayload',
          errors: [],
          mcpServer: { __typename: 'AiCatalogMcpServer', id: SERVER_ID, blockStatus: 'BLOCKED' },
        },
      },
    });
    wrapper = mountExtended(McpServerPanelView, {
      apolloProvider: createMockApollo([
        [getMcpServerQuery, jest.fn().mockResolvedValue(serverResponse())],
        [setMcpServerBlockMutation, blockHandler],
      ]),
      propsData: { serverId: SERVER_ID },
      provide: { groupFullPath: 'gitlab-duo', projectFullPath: '' },
    });
    await waitForPromises();

    wrapper.findByTestId('mcp-server-toggle-block').trigger('click');
    await waitForPromises();

    expect(blockHandler).toHaveBeenCalledWith(expect.objectContaining({ blocked: true }));
    expect(findStatus().text()).toBe('Blocked');
  });

  it('shows a blocked server as Blocked', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(serverResponse({ blockStatus: 'BLOCKED' })),
    });
    await waitForPromises();

    expect(findStatus().text()).toBe('Blocked');
    expect(findStatus().props('variant')).toBe('danger');
  });

  it('does not link a connection that is not http(s)', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(serverResponse({ url: 'ftp://files.example.com/mcp' })),
    });
    await waitForPromises();

    expect(findUrl().exists()).toBe(false);
  });

  it('shows an error when the server fails to load', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('failed')) });
    await waitForPromises();

    expect(findAlert().text()).toBe('Failed to load the MCP server.');
    expect(findBlockButton().exists()).toBe(false);
  });
});
