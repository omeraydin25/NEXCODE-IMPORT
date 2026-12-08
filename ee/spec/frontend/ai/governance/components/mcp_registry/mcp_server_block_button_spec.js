import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlButton } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import McpServerBlockButton from 'ee/ai/governance/components/mcp_registry/mcp_server_block_button.vue';
import setMcpServerBlockMutation from 'ee/ai/governance/graphql/mutations/set_mcp_server_block.mutation.graphql';

Vue.use(VueApollo);

const SERVER_ID = 'gid://gitlab/Ai::Catalog::McpServer/1';

const mutationResponse = (errors = []) => ({
  data: {
    aiCatalogMcpServerSetBlock: {
      __typename: 'AiCatalogMcpServerSetBlockPayload',
      errors,
      mcpServer: { __typename: 'AiCatalogMcpServer', id: SERVER_ID, blockStatus: 'BLOCKED' },
    },
  },
});

describe('McpServerBlockButton', () => {
  let wrapper;
  let mutationHandler;

  const createComponent = ({
    blockStatus = 'ACTIVE',
    props = {},
    provide = { groupFullPath: 'gitlab-org', projectFullPath: '' },
    handler = jest.fn().mockResolvedValue(mutationResponse()),
  } = {}) => {
    mutationHandler = handler;
    wrapper = mountExtended(McpServerBlockButton, {
      apolloProvider: createMockApollo([[setMcpServerBlockMutation, mutationHandler]]),
      propsData: { server: { id: SERVER_ID, blockStatus }, ...props },
      provide,
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
    });
  };

  const findToggle = () => wrapper.findByTestId('mcp-server-toggle-block');
  const findInherited = () => wrapper.findByTestId('mcp-server-inherited');

  it('offers Block for an active server', () => {
    createComponent();

    expect(findToggle().text()).toBe('Block');
    expect(wrapper.findComponent(GlButton).props('variant')).toBe('danger');
  });

  it('uses the block text it is given', () => {
    createComponent({ props: { blockText: 'Block server' } });

    expect(findToggle().text()).toBe('Block server');
  });

  it('offers Allow for a blocked server', () => {
    createComponent({ blockStatus: 'BLOCKED' });

    expect(findToggle().text()).toBe('Allow');
  });

  it('disables Allow with a tooltip when a parent group blocked the server', () => {
    createComponent({ blockStatus: 'BLOCKED_BY_ANCESTOR' });

    expect(findToggle().exists()).toBe(false);
    expect(wrapper.findComponent(GlButton).props('disabled')).toBe(true);
    expect(getBinding(findInherited().element, 'gl-tooltip').value).toBe(
      'Blocked by a parent group and cannot be changed here.',
    );
  });

  it('blocks the server in the group', async () => {
    createComponent();
    findToggle().trigger('click');
    await waitForPromises();

    expect(mutationHandler).toHaveBeenCalledWith({
      id: SERVER_ID,
      groupFullPath: 'gitlab-org',
      projectFullPath: null,
      blocked: true,
    });
    expect(wrapper.emitted('toggle')).toHaveLength(1);
    expect(wrapper.emitted('error')).toBeUndefined();
  });

  it('allows a blocked server in the project on a project page', async () => {
    createComponent({
      blockStatus: 'BLOCKED',
      provide: { groupFullPath: 'gitlab-org', projectFullPath: 'gitlab-org/gitlab' },
    });
    findToggle().trigger('click');
    await waitForPromises();

    expect(mutationHandler).toHaveBeenCalledWith({
      id: SERVER_ID,
      groupFullPath: null,
      projectFullPath: 'gitlab-org/gitlab',
      blocked: false,
    });
  });

  it('shows loading while the change saves', async () => {
    createComponent();
    findToggle().trigger('click');
    await Vue.nextTick();

    expect(wrapper.findComponent(GlButton).props('loading')).toBe(true);

    await waitForPromises();

    expect(wrapper.findComponent(GlButton).props('loading')).toBe(false);
  });

  it.each`
    case                | handler
    ${'returns errors'} | ${jest.fn().mockResolvedValue(mutationResponse(['boom']))}
    ${'rejects'}        | ${jest.fn().mockRejectedValue(new Error('network'))}
  `('emits error when the mutation $case', async ({ handler }) => {
    createComponent({ handler });
    findToggle().trigger('click');
    await waitForPromises();

    expect(wrapper.emitted('error')).toHaveLength(1);
  });
});
