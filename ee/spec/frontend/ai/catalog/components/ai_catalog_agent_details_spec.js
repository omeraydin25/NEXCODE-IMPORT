import { GlToken } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AiCatalogAgentDetails from 'ee/ai/catalog/components/ai_catalog_agent_details.vue';
import AiCatalogItemField from 'ee/ai/catalog/components/ai_catalog_item_field.vue';
import FormFlowDefinition from 'ee/ai/catalog/components/form_flow_definition.vue';
import FormSection from 'ee/ai/catalog/components/form_section.vue';
import TriggerField from 'ee/ai/catalog/components/trigger_field.vue';
import ScrollScrim from '~/vue_shared/components/scroll_scrim/scroll_scrim.vue';
import { VERSION_LATEST } from 'ee/ai/catalog/constants';
import {
  mockAgent,
  mockAgentVersion,
  mockThirdPartyFlow,
  mockThirdPartyFlowVersion,
  mockThirdPartyFlowConfigurationForProject,
  mockAiCatalogBuiltInToolsNodes,
  mockServiceAccount,
  mockItemConfigurationForGroup,
  mockMcpServers,
} from '../mock_data';

Vue.use(VueApollo);

describe('AiCatalogAgentDetails', () => {
  let wrapper;

  // Sorted non-alphabetically to test sorting functionality
  const mockToolNodes = {
    nodes: [
      mockAiCatalogBuiltInToolsNodes[2], // Run Git Command
      mockAiCatalogBuiltInToolsNodes[1], // Gitlab Blob Search
      mockAiCatalogBuiltInToolsNodes[0], // CI Linter
    ],
  };

  const defaultProps = {
    item: {
      ...mockAgent,
      latestVersion: {
        ...mockAgentVersion,
        tools: mockToolNodes,
      },
    },
    versionKey: VERSION_LATEST,
  };

  const createComponent = ({ props, provide, apolloProvider } = {}) => {
    wrapper = shallowMountExtended(AiCatalogAgentDetails, {
      apolloProvider,
      propsData: {
        ...defaultProps,
        ...props,
      },
      provide,
    });
  };

  const findAllSections = () => wrapper.findAllComponents(FormSection);
  const findSection = (index) => findAllSections().at(index);
  const findAllFieldsForSection = (index) =>
    findSection(index).findAllComponents(AiCatalogItemField);
  const findFieldTitles = (fields) => fields.wrappers.map((field) => field.props('title'));
  const findSystemPromptScrollBox = () => wrapper.findComponent(ScrollScrim);
  const findTriggerField = () => wrapper.findComponent(TriggerField);
  const findServiceAccountField = () => wrapper.findComponentByTestId('service-account-field');

  describe('template', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the Configuration section', () => {
      expect(findAllSections()).toHaveLength(1);
      expect(findSection(0).attributes('data-testid')).toBe('configuration-section');
    });
  });

  describe('renders "Configuration" details', () => {
    let configurationDetails;

    beforeEach(() => {
      createComponent();
      configurationDetails = findAllFieldsForSection(0);
    });

    it('does not render a "Type" field', () => {
      const titles = findFieldTitles(configurationDetails);
      expect(titles).toContain('System prompt');
      expect(titles).not.toContain('Type');
    });

    it('does not render "Service account" field', () => {
      expect(findServiceAccountField().exists()).toBe(false);
    });

    it('renders "System prompt" as the first field', () => {
      expect(configurationDetails.at(0).props()).toMatchObject({
        title: 'System prompt',
      });

      expect(configurationDetails.at(0).find('pre').text()).toBe(mockAgentVersion.systemPrompt);
    });

    it('renders the system prompt in a keyboard-focusable scroll region', () => {
      expect(findSystemPromptScrollBox().attributes()).toMatchObject({
        tabindex: '0',
        role: 'region',
        'aria-label': 'System prompt, scrollable',
      });
      expect(findSystemPromptScrollBox().find('pre').text()).toBe(mockAgentVersion.systemPrompt);
    });

    it('renders "Tools" with sorted values', () => {
      const toolsField = configurationDetails.at(1);
      expect(toolsField.props('title')).toBe('Tools');

      const tokens = toolsField.findAllComponents(GlToken);
      expect(tokens).toHaveLength(3);
      expect(tokens.at(0).text()).toBe('CI Linter');
      expect(tokens.at(1).text()).toBe('Gitlab Blob Search');
      expect(tokens.at(2).text()).toBe('Run Git Command');

      const tokensTooltips = wrapper.findAllByTestId('tool-description-tooltip');
      expect(tokensTooltips).toHaveLength(3);
      expect(tokensTooltips.at(0).attributes('title')).toBe('CI Linter Tool description');
      expect(tokensTooltips.at(1).attributes('title')).toBe('Gitlab Blob Search Tool description');
      expect(tokensTooltips.at(2).attributes('title')).toBe('Run Git Command Tool description');
    });

    describe('when MCP tools are present', () => {
      const mcpToolNames = ['semantic_code_search', 'get_mcp_server_version'];

      beforeEach(() => {
        createComponent({
          props: {
            item: {
              ...mockAgent,
              latestVersion: {
                ...mockAgentVersion,
                tools: mockToolNodes,
                mcpTools: mcpToolNames,
              },
            },
          },
        });
      });

      it('renders MCP tools with human-readable titles', () => {
        const tokens = wrapper.findAllComponents(GlToken);
        const tokenTexts = tokens.wrappers.map((t) => t.text().replace(/\s+/g, ' ').trim());
        expect(tokenTexts).toContain('Get Mcp Server Version GitLab MCP');
        expect(tokenTexts).toContain('Semantic Code Search GitLab MCP');
      });

      it('does not render a Beta badge for MCP tools', () => {
        const toolsField = findAllFieldsForSection(0).at(1);
        expect(toolsField.text()).not.toContain('Beta');
        expect(toolsField.text()).not.toContain('Experimental');
      });
    });
  });

  describe('when the item is a third-party flow', () => {
    let configurationDetails;

    beforeEach(() => {
      createComponent({
        props: {
          item: {
            ...mockThirdPartyFlow,
            latestVersion: {
              ...mockThirdPartyFlowVersion,
            },
            configurationForProject: {
              ...mockThirdPartyFlowConfigurationForProject,
            },
          },
        },
      });

      configurationDetails = findAllFieldsForSection(0);
    });

    it('renders 2 sections', () => {
      expect(findAllSections()).toHaveLength(2);
      expect(findSection(0).attributes('data-testid')).toBe('configuration-section');
      expect(findSection(1).find('[data-testid="service-account-field"]').exists()).toBe(true);
    });

    it('renders the trigger field', () => {
      expect(findTriggerField().exists()).toBe(true);
    });

    it('does not render a "Type" field', () => {
      const titles = findFieldTitles(configurationDetails);
      expect(titles).toContain('YAML configuration');
      expect(titles).not.toContain('Type');
    });

    it('renders "Service account" field', () => {
      expect(findServiceAccountField().props()).toMatchObject({
        serviceAccount: mockServiceAccount,
        itemType: 'THIRD_PARTY_FLOW',
      });
    });

    it('renders "YAML configuration" field', () => {
      const configurationField = configurationDetails.at(0);
      expect(configurationField.props('title')).toBe('YAML configuration');
      expect(configurationField.findComponent(FormFlowDefinition).props('value')).toBe(
        mockThirdPartyFlowVersion.definition,
      );
    });
  });

  describe('when the item is a foundational agent', () => {
    describe('and has configurationForGroup', () => {
      let configurationDetails;

      beforeEach(() => {
        createComponent({
          props: {
            item: {
              ...mockAgent,
              foundational: true,
              verificationLevel: 'GITLAB_MAINTAINED',
              configurationForGroup: mockItemConfigurationForGroup,
            },
          },
        });

        configurationDetails = findAllFieldsForSection(0);
      });

      it('does not render a "Type" field', () => {
        const titles = findFieldTitles(configurationDetails);
        expect(titles).toContain('System prompt');
        expect(titles).not.toContain('Type');
      });

      it('renders "Tools" field', () => {
        const toolsField = configurationDetails.at(1);
        expect(toolsField.props('title')).toBe('Tools');
        expect(toolsField.text()).toContain('None');
      });

      it('renders "System prompt"', () => {
        expect(configurationDetails.at(0).props()).toMatchObject({
          title: 'System prompt',
        });
      });
    });
  });

  describe('MCP Servers', () => {
    const mockAgentWithMcpServers = {
      ...mockAgent,
      latestVersion: {
        ...mockAgent.latestVersion,
        mcpServers: {
          nodes: [mockMcpServers[1], mockMcpServers[0]], // Unsorted to test sorting
        },
      },
    };

    describe('when user has permission', () => {
      beforeEach(() => {
        createComponent({
          props: {
            item: mockAgentWithMcpServers,
          },
          provide: {
            glAbilities: {
              readAiCatalogMcpServer: true,
            },
          },
        });
      });

      it('renders MCP servers field', () => {
        const configurationDetails = findAllFieldsForSection(0);
        const mcpServersField = configurationDetails.at(2);
        expect(mcpServersField.props('title')).toBe('MCP servers');
      });

      it('displays MCP servers sorted alphabetically', () => {
        const tokens = wrapper.findAllComponents(GlToken);
        const mcpServerTokens = tokens.filter((token) => {
          const text = token.text();
          return text === 'Test MCP Server 1' || text === 'Test MCP Server 2';
        });

        expect(mcpServerTokens).toHaveLength(2);
        expect(mcpServerTokens.at(0).text()).toBe('Test MCP Server 1');
        expect(mcpServerTokens.at(1).text()).toBe('Test MCP Server 2');
      });

      it('displays MCP server descriptions as tooltips', () => {
        const mcpServerTooltips = wrapper.findAllByTestId('mcp-server-description-tooltip');
        expect(mcpServerTooltips).toHaveLength(2);
        expect(mcpServerTooltips.at(0).attributes('title')).toBe('Test MCP Server 1 description');
        expect(mcpServerTooltips.at(1).attributes('title')).toBe('Test MCP Server 2 description');
      });
    });

    describe('when user does not have permission', () => {
      beforeEach(() => {
        createComponent({
          props: {
            item: mockAgentWithMcpServers,
          },
          provide: {
            glAbilities: {
              readAiCatalogMcpServer: false,
            },
          },
        });
      });

      it('does not render MCP servers field', () => {
        const configurationDetails = findAllFieldsForSection(0);
        const mcpServersField = configurationDetails.wrappers.find(
          (field) => field.props('title') === 'MCP servers',
        );
        expect(mcpServersField).toBeUndefined();
      });
    });

    describe('when no MCP servers are configured', () => {
      beforeEach(() => {
        createComponent({
          props: {
            item: mockAgent,
          },
          provide: {
            glAbilities: {
              readAiCatalogMcpServer: true,
            },
          },
        });
      });

      it('displays "None"', () => {
        const configurationDetails = findAllFieldsForSection(0);
        const mcpServersField = configurationDetails.at(2);
        expect(mcpServersField.text()).toContain('None');
      });
    });
  });
});
