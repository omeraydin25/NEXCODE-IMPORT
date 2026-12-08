import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlFilteredSearchSuggestion } from '@gitlab/ui';
import { mount } from '@vue/test-utils';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import ToolNameToken from 'ee/agent_artifacts/components/tokens/tool_name_token.vue';
import getAiGovernanceToolCallsQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_tool_calls.query.graphql';
import BaseToken from '~/vue_shared/components/filtered_search_bar/tokens/base_token.vue';
import { createAlert } from '~/alert';

Vue.use(VueApollo);

jest.mock('~/alert');

const toolNode = (toolName, title = toolName) => ({
  __typename: 'AiGovernanceToolCall',
  toolName,
  title,
  actionType: null,
  count: 1,
});

const toolCallsResponse = (nodes, { isProject = false } = {}) => {
  const report = { __typename: 'AiGovernanceToolCallsReport', nodes, approximate: false };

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

const tools = [
  toolNode('Bash'),
  toolNode('gitlab_search_merge_requests', 'GitLab Merge Request Search'),
  toolNode('read_file'),
];

describe('ToolNameToken', () => {
  let wrapper;
  let queryHandler;

  const createComponent = ({ handler, propsData = {}, provide = {} } = {}) => {
    queryHandler = handler ?? jest.fn().mockResolvedValue(toolCallsResponse(tools));

    wrapper = mount(ToolNameToken, {
      propsData: {
        config: { type: 'toolName', icon: 'api', title: 'Tool' },
        value: {},
        active: true,
        cursorPosition: 'start',
        ...propsData,
      },
      provide: {
        portalName: 'fake target',
        alignSuggestions: jest.fn(),
        suggestionsListClass: () => 'custom-class',
        termsAsTokens: () => false,
        groupFullPath: 'gitlab-duo',
        projectFullPath: null,
        ...provide,
      },
      apolloProvider: createMockApollo([[getAiGovernanceToolCallsQuery, queryHandler]]),
      stubs: { Portal: true },
    });
  };

  const findBaseToken = () => wrapper.findComponent(BaseToken);
  const findSuggestions = () => wrapper.findAllComponents(GlFilteredSearchSuggestion);
  const fetch = async (search) => {
    findBaseToken().vm.$emit('fetch-suggestions', search);
    await waitForPromises();
  };

  it('suggests the group tool names over the last 30 days', async () => {
    createComponent();
    await fetch();

    expect(queryHandler).toHaveBeenCalledWith({
      groupFullPath: 'gitlab-duo',
      projectFullPath: '',
      isProject: false,
      timeframe: 'LAST_30_DAYS',
    });
    expect(findSuggestions().wrappers.map((s) => s.text())).toEqual([
      'Bash',
      'GitLab Merge Request Search',
      'read_file',
    ]);
    expect(findSuggestions().at(1).props('value')).toBe('gitlab_search_merge_requests');
  });

  it('suggests the project tool names in project mode', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(toolCallsResponse(tools, { isProject: true })),
      provide: { groupFullPath: null, projectFullPath: 'gitlab-duo/agents' },
    });
    await fetch();

    expect(queryHandler).toHaveBeenCalledWith(
      expect.objectContaining({ projectFullPath: 'gitlab-duo/agents', isProject: true }),
    );
    expect(findSuggestions()).toHaveLength(3);
  });

  it('filters the list by recorded name or title without querying again', async () => {
    createComponent();
    await fetch();
    await fetch('merge');

    expect(findSuggestions().wrappers.map((s) => s.text())).toEqual([
      'GitLab Merge Request Search',
    ]);

    await fetch('READ_');

    expect(findSuggestions().wrappers.map((s) => s.text())).toEqual(['read_file']);
    expect(queryHandler).toHaveBeenCalledTimes(1);
  });

  it('shows the title of a seeded tool name', async () => {
    createComponent({
      propsData: { active: false, value: { data: 'gitlab_search_merge_requests' } },
    });
    await waitForPromises();

    expect(wrapper.text()).toContain('GitLab Merge Request Search');
  });

  it('shows the seeded value as is when it is not in the list', async () => {
    createComponent({ propsData: { active: false, value: { data: 'orbit_invoke_command' } } });
    await waitForPromises();

    expect(wrapper.text()).toContain('orbit_invoke_command');
  });

  it('shows an alert when the tools fail to load', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('GraphQL error')) });
    await fetch();

    expect(createAlert).toHaveBeenCalledWith({ message: 'Failed to load tools.' });
    expect(findSuggestions()).toHaveLength(0);
  });
});
