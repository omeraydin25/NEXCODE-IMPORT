import Vue from 'vue';
import VueApollo from 'vue-apollo';
import {
  GlAvatar,
  GlKeysetPagination,
  GlTruncate,
  GlLoadingIcon,
  GlAlert,
  GlIcon,
} from '@gitlab/ui';
import { formatDate } from '~/lib/utils/datetime_utility';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import AgentArtifactsTable from 'ee/agent_artifacts/components/agent_artifacts_table.vue';
import ClientTypeIcon from 'ee/agent_artifacts/components/client_type_icon.vue';
import getAgentArtifactsQuery from 'ee/agent_artifacts/graphql/queries/get_agent_artifacts.query.graphql';
import getProjectAgentArtifactsQuery from 'ee/agent_artifacts/graphql/queries/get_project_agent_artifacts.query.graphql';
import getAiGovernanceSessionsQuery from 'ee/agent_artifacts/graphql/queries/get_agent_artifacts_ai_governance_sessions.query.graphql';
import getProjectAiGovernanceSessionsQuery from 'ee/agent_artifacts/graphql/queries/get_project_agent_artifacts_ai_governance_sessions.query.graphql';
import getAiGovernanceSessionsFilteredQuery from 'ee/agent_artifacts/graphql/queries/get_agent_artifacts_ai_governance_sessions_filtered.query.graphql';
import getProjectAiGovernanceSessionsFilteredQuery from 'ee/agent_artifacts/graphql/queries/get_project_agent_artifacts_ai_governance_sessions_filtered.query.graphql';
import getAiGovernanceSessionsToolRiskQuery from 'ee/agent_artifacts/graphql/queries/get_agent_artifacts_ai_governance_sessions_tool_risk.query.graphql';
import getProjectAiGovernanceSessionsToolRiskQuery from 'ee/agent_artifacts/graphql/queries/get_project_agent_artifacts_ai_governance_sessions_tool_risk.query.graphql';
import getAiGovernanceSessionsViolationsQuery from 'ee/agent_artifacts/graphql/queries/get_agent_artifacts_ai_governance_sessions_violations.query.graphql';
import getProjectAiGovernanceSessionsViolationsQuery from 'ee/agent_artifacts/graphql/queries/get_project_agent_artifacts_ai_governance_sessions_violations.query.graphql';
import getAiGovernanceSessionsViolationsToolRiskQuery from 'ee/agent_artifacts/graphql/queries/get_agent_artifacts_ai_governance_sessions_violations_tool_risk.query.graphql';
import { normalizeLegacySession } from 'ee/agent_artifacts/utils';
import waitForPromises from 'helpers/wait_for_promises';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { DEFAULT_CLIENT_TYPE } from 'ee/agent_artifacts/constants';
import {
  mockArtifactNodes,
  mockArtifactNodeNoWebPath,
  mockPageInfo,
  mockAgentArtifactsResponse,
  mockProjectAgentArtifactsResponse,
  mockEmptyAgentArtifactsResponse,
  mockUser,
  mockGitlabDuoSessionNode,
  mockClaudeCodeSessionNode,
  mockAiGovernanceSessionsResponse,
  mockProjectAiGovernanceSessionsResponse,
} from '../mock_data';

Vue.use(VueApollo);

const GROUP_FULL_PATH = 'gitlab-org';
const PROJECT_FULL_PATH = 'g/p';

describe('AgentArtifactsTable', () => {
  let wrapper;

  const createComponent = ({
    handler = jest.fn().mockResolvedValue(mockAgentArtifactsResponse),
    filter = {},
    provide = {},
    deepLinkedSessionId = null,
    drawerLayout = false,
    slots = {},
  } = {}) => {
    const apolloProvider = createMockApollo([[getAgentArtifactsQuery, handler]]);

    wrapper = mountExtended(AgentArtifactsTable, {
      apolloProvider,
      provide: {
        groupFullPath: GROUP_FULL_PATH,
        ...provide,
      },
      propsData: {
        filter,
        deepLinkedSessionId,
        drawerLayout,
      },
      slots,
      stubs: {
        GlTruncate,
      },
    });

    return handler;
  };

  const findPagination = () => wrapper.findComponent(GlKeysetPagination);
  const findColumnHeaders = () => wrapper.findAll('th').wrappers.map((th) => th.text());

  describe('columns', () => {
    it('shows every column on the Audit events tab', async () => {
      createComponent();
      await waitForPromises();

      expect(findColumnHeaders()).toEqual([
        'AI Item',
        'User',
        'Session ID',
        'Audit events',
        'Project',
        'Start time',
      ]);
    });

    describe('in the dashboard drawer layout', () => {
      beforeEach(async () => {
        createComponent({ drawerLayout: true });
        await waitForPromises();
      });

      it('leads with the session and names the AI item column Agent', () => {
        expect(findColumnHeaders()).toEqual(['Session ID', 'Agent', 'User', 'Project']);
      });

      it('leaves out the audit events count and the start time', () => {
        expect(wrapper.findAllByTestId('audit-events-count')).toHaveLength(0);
        expect(wrapper.findAllByTestId('start-time')).toHaveLength(0);
      });

      it('shows the project at every width, since the drawer is narrow', () => {
        const projectHeader = wrapper.findAll('th').at(3);

        expect(projectHeader.classes()).not.toContain('gl-hidden');
        expect(wrapper.findAllByTestId('project-link')).toHaveLength(mockArtifactNodes.length);
      });

      it('still renders the cells of the columns it shows', () => {
        expect(wrapper.findAllByTestId('session-link').at(0).text()).toBe('#1908');
        expect(wrapper.findAllByTestId('ai-item-client-type-name')).toHaveLength(
          mockArtifactNodes.length,
        );
        expect(wrapper.findAllByTestId('user-cell')).toHaveLength(mockArtifactNodes.length);
      });
    });

    it('drops the Project column in project mode in the drawer layout too', async () => {
      const handler = jest.fn().mockResolvedValue(mockProjectAgentArtifactsResponse);

      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider: createMockApollo([[getProjectAgentArtifactsQuery, handler]]),
        provide: { groupFullPath: null, projectFullPath: PROJECT_FULL_PATH },
        propsData: { filter: {}, drawerLayout: true },
      });
      await waitForPromises();

      expect(findColumnHeaders()).toEqual(['Session ID', 'Agent', 'User']);
    });
  });

  describe('deep-linked session', () => {
    // The drawer needs the loaded row, not just an id, so it can only open
    // after the query resolves.
    const firstId = () =>
      String(
        getIdFromGraphQLId(
          mockAgentArtifactsResponse.data.group.duoWorkflowSessionArtifacts.nodes[0].id,
        ),
      );

    it('emits row-click for the matching session once the rows load', async () => {
      createComponent({ deepLinkedSessionId: firstId() });
      await waitForPromises();

      const emitted = wrapper.emitted('row-click');
      expect(emitted).toHaveLength(1);
      expect(String(getIdFromGraphQLId(emitted[0][0].id))).toBe(firstId());
    });

    it('emits nothing when the id is not on this page', async () => {
      createComponent({ deepLinkedSessionId: '99999999' });
      await waitForPromises();

      expect(wrapper.emitted('row-click')).toBeUndefined();
    });

    // Consumed on the first resolution whether or not it matched, so a later
    // page containing that session does not pop the drawer open unexpectedly.
    it('does not reopen the drawer when the session appears on a later page', async () => {
      const handler = jest
        .fn()
        .mockResolvedValueOnce(mockEmptyAgentArtifactsResponse)
        .mockResolvedValueOnce(mockAgentArtifactsResponse);

      createComponent({ handler, deepLinkedSessionId: firstId() });
      await waitForPromises();

      expect(wrapper.emitted('row-click')).toBeUndefined();

      // A later fetch that DOES contain the session must not open the drawer.
      await wrapper.setProps({ filter: { projectPath: 'g/p' } });
      await waitForPromises();

      expect(wrapper.emitted('row-click')).toBeUndefined();
      expect(wrapper.emitted('deep-link-missed')).toHaveLength(1);
    });

    it('emits nothing when there is no deep link', async () => {
      createComponent();
      await waitForPromises();

      expect(wrapper.emitted('row-click')).toBeUndefined();
      expect(wrapper.emitted('deep-link-missed')).toBeUndefined();
    });
  });

  describe('the 180-day window note on the legacy field', () => {
    it('names the 180 days shown when the filter spans more than 180 days', async () => {
      createComponent({ filter: { startTimeAfter: '2025-01-01', startTimeBefore: '2026-01-15' } });
      await waitForPromises();

      expect(wrapper.findByTestId('clamped-window-alert').text()).toBe(
        'Showing the 180 days before Jan 15, 2026. Sessions are listed for up to 180 days at a time.',
      );
    });
  });

  describe('when loading', () => {
    beforeEach(() => {
      createComponent({ handler: jest.fn().mockReturnValue(new Promise(() => {})) });
    });

    it('shows the table with busy state', () => {
      expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
    });
  });

  describe('when data is loaded', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('displays ai items', () => {
      const truncate = wrapper.findByTestId('ai-item-name').findComponent(GlTruncate);
      expect(truncate.props('text')).toBe('False positive detection/v1');
    });

    // Plain text, not a link: the row already opens the drawer, and the old
    // link went to the session's own page, which 404s for anyone else.
    it('renders the session id as text', () => {
      const ids = wrapper.findAllByTestId('session-link');
      expect(ids).toHaveLength(2);
      expect(ids.at(0).attributes('href')).toBeUndefined();
      expect(ids.at(0).text()).toBe('#1908');
    });

    it('displays audit events count', () => {
      const auditCounts = wrapper.findAllByTestId('audit-events-count');
      expect(auditCounts).toHaveLength(2);
      expect(auditCounts.at(0).text()).toBe(`${mockArtifactNodes[0].auditEventsCount}`);
    });

    it('shows a zero audit events count rather than a dash', async () => {
      const { duoWorkflowSessionArtifacts } = mockAgentArtifactsResponse.data.group;
      createComponent({
        handler: jest.fn().mockResolvedValue({
          data: {
            group: {
              ...mockAgentArtifactsResponse.data.group,
              duoWorkflowSessionArtifacts: {
                ...duoWorkflowSessionArtifacts,
                nodes: [{ ...mockArtifactNodes[0], auditEventsCount: 0 }],
              },
            },
          },
        }),
      });
      await waitForPromises();

      expect(wrapper.findByTestId('audit-events-count').text()).toBe('0');
      expect(wrapper.findByTestId('audit-events-empty').exists()).toBe(false);
    });

    it('renders project links', () => {
      const { project } = mockArtifactNodes[0];
      const projectLinks = wrapper.findAllByTestId('project-link');
      expect(projectLinks).toHaveLength(2);
      expect(projectLinks.at(0).attributes('href')).toBe(project.webPath);
      const truncate = projectLinks.at(0).findComponent(GlTruncate);
      expect(truncate.props('text')).toBe(project.name);
    });

    it('displays formatted start time', () => {
      const startTimes = wrapper.findAllByTestId('start-time');
      expect(startTimes).toHaveLength(2);
      expect(startTimes.at(0).text()).toContain('2026-03-05');
      expect(startTimes.at(0).text()).toContain('22:14:17');
    });

    describe('user column', () => {
      it('renders the user name link when triggeredBy is present', () => {
        const userLinks = wrapper.findAllByTestId('user-link');
        expect(userLinks).toHaveLength(2);
        expect(userLinks.at(0).attributes('href')).toBe(mockUser.webPath);
        expect(userLinks.at(0).text()).toBe(mockUser.name);
      });

      it('renders the user avatar when triggeredBy is present', () => {
        const userAvatars = wrapper.findAllByTestId('user-avatar');
        expect(userAvatars).toHaveLength(2);
      });
    });

    describe('aiItem client type display', () => {
      it('renders the client type icon when the client type has an icon', () => {
        const icon = wrapper.findByTestId('ai-item-client-type-icon').findComponent(GlIcon);
        expect(icon.exists()).toBe(true);
        expect(icon.props('name')).toBe(DEFAULT_CLIENT_TYPE.icon);
      });

      it('renders the client type name', () => {
        expect(wrapper.findByTestId('ai-item-client-type-name').text()).toBe(
          DEFAULT_CLIENT_TYPE.name,
        );
      });

      describe('when a session was run by an external agent', () => {
        it('renders the Claude logo instead of an initial avatar', () => {
          const cell = wrapper.findAllByTestId('ai-item-client-type-icon').at(1);

          expect(cell.element.src).toBe('file-mock-claude.svg');
          expect(cell.findComponent(GlAvatar).exists()).toBe(false);
        });

        it('renders the agent type name', () => {
          expect(wrapper.findAllByTestId('ai-item-client-type-name').at(1).text()).toBe('Claude');
        });
      });
    });
  });

  describe('empty cell fallbacks', () => {
    beforeEach(async () => {
      const handler = jest.fn().mockResolvedValue({
        data: {
          group: {
            id: 'gid://gitlab/Group/1',
            duoWorkflowSessionArtifacts: {
              count: 1,
              nodes: [mockArtifactNodeNoWebPath],
              pageInfo: { ...mockPageInfo, hasNextPage: false, hasPreviousPage: false },
              __typename: 'DuoWorkflowSessionArtifactConnection',
            },
            __typename: 'Group',
          },
        },
      });
      createComponent({ handler });
      await waitForPromises();
    });

    it('still renders the session id when webPath is null', () => {
      expect(wrapper.findByTestId('session-link').exists()).toBe(true);
      expect(wrapper.findByTestId('session-empty').exists()).toBe(false);
    });

    it('renders a hyphen instead of a project link when project is null', () => {
      expect(wrapper.findByTestId('project-link').exists()).toBe(false);
      expect(wrapper.findByTestId('project-empty').text()).toBe('—');
    });

    it('renders a hyphen instead of a user link when triggeredBy is null', () => {
      expect(wrapper.findByTestId('user-link').exists()).toBe(false);
      expect(wrapper.findByTestId('user-empty').text()).toBe('—');
    });
  });

  describe('pagination', () => {
    describe('when pages available', () => {
      let handler;

      beforeEach(async () => {
        handler = createComponent();
        await waitForPromises();
      });

      it('renders pagination', () => {
        expect(findPagination().exists()).toBe(true);
      });

      it('fetches next page when pagination emits next', async () => {
        findPagination().vm.$emit('next', mockPageInfo.endCursor);
        await waitForPromises();

        expect(handler).toHaveBeenCalledTimes(2);
        expect(handler).toHaveBeenLastCalledWith(
          expect.objectContaining({ after: mockPageInfo.endCursor, before: null }),
        );
      });

      it('fetches previous page when pagination emits prev', async () => {
        findPagination().vm.$emit('prev', mockPageInfo.startCursor);
        await waitForPromises();

        expect(handler).toHaveBeenCalledTimes(2);
        expect(handler).toHaveBeenLastCalledWith(
          expect.objectContaining({ before: mockPageInfo.startCursor, after: null }),
        );
      });
    });

    describe('when no pages available', () => {
      it('does not render pagination', async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(mockEmptyAgentArtifactsResponse),
        });
        await waitForPromises();

        expect(findPagination().exists()).toBe(false);
      });
    });
  });

  describe('empty state', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(mockEmptyAgentArtifactsResponse),
      });
      await waitForPromises();
    });

    it('shows empty state message', () => {
      expect(wrapper.text()).toContain('No sessions found.');
    });

    describe('when AI audit event storage is disabled', () => {
      const SETTINGS_PATH = '/groups/gitlab-org/-/settings/gitlab_duo/configuration';

      it('shows the storage disabled nudge when storage is disabled and no filter is active', async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(mockEmptyAgentArtifactsResponse),
          provide: {
            aiAuditEventsStorageEnabled: false,
            aiAuditEventsSettingsPath: SETTINGS_PATH,
          },
        });
        await waitForPromises();

        expect(wrapper.findByTestId('storage-disabled-empty-state').exists()).toBe(true);
        expect(wrapper.text()).not.toContain('No sessions found.');
        expect(wrapper.findByTestId('enable-storage-link').attributes('href')).toBe(SETTINGS_PATH);
      });

      it('shows the generic empty state when a filter is active', async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(mockEmptyAgentArtifactsResponse),
          filter: { name: 'Test Agent' },
          provide: {
            aiAuditEventsStorageEnabled: false,
            aiAuditEventsSettingsPath: SETTINGS_PATH,
          },
        });
        await waitForPromises();

        expect(wrapper.findByTestId('storage-disabled-empty-state').exists()).toBe(false);
        expect(wrapper.text()).toContain('No sessions found.');
      });

      it('shows the storage disabled nudge in project mode with the project settings path', async () => {
        const PROJECT_SETTINGS_PATH = '/g/p/-/edit#js-gitlab-duo-settings';
        const emptyProjectResponse = {
          data: {
            project: {
              id: 'gid://gitlab/Project/1',
              duoWorkflowSessionArtifacts: {
                count: 0,
                nodes: [],
                pageInfo: {
                  startCursor: null,
                  endCursor: null,
                  hasNextPage: false,
                  hasPreviousPage: false,
                  __typename: 'PageInfo',
                },
                __typename: 'DuoWorkflowSessionArtifactConnection',
              },
              __typename: 'Project',
            },
          },
        };
        const handler = jest.fn().mockResolvedValue(emptyProjectResponse);
        const apolloProvider = createMockApollo([[getProjectAgentArtifactsQuery, handler]]);

        wrapper = mountExtended(AgentArtifactsTable, {
          apolloProvider,
          provide: {
            groupFullPath: null,
            projectFullPath: PROJECT_FULL_PATH,
            aiAuditEventsStorageEnabled: false,
            aiAuditEventsSettingsPath: PROJECT_SETTINGS_PATH,
          },
          propsData: {
            filter: {},
          },
          stubs: {
            GlTruncate,
          },
        });
        await waitForPromises();

        expect(wrapper.findByTestId('storage-disabled-empty-state').exists()).toBe(true);
        expect(wrapper.text()).not.toContain('No sessions found.');
        expect(wrapper.findByTestId('enable-storage-link').attributes('href')).toBe(
          PROJECT_SETTINGS_PATH,
        );
      });

      it('renders the nudge as plain text with no link when the settings path is empty', async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue(mockEmptyAgentArtifactsResponse),
          provide: {
            aiAuditEventsStorageEnabled: false,
            aiAuditEventsSettingsPath: '',
          },
        });
        await waitForPromises();

        expect(wrapper.findByTestId('storage-disabled-empty-state').exists()).toBe(true);
        expect(wrapper.findByTestId('enable-storage-link').exists()).toBe(false);
        expect(wrapper.text()).toContain('AI audit event storage is turned off');
        expect(wrapper.text()).toContain('Turn on storage');
      });
    });

    it('shows the generic empty state when storage is enabled', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(mockEmptyAgentArtifactsResponse),
        provide: {
          aiAuditEventsStorageEnabled: true,
          aiAuditEventsSettingsPath: '/groups/gitlab-org/-/settings/gitlab_duo/configuration',
        },
      });
      await waitForPromises();

      expect(wrapper.findByTestId('storage-disabled-empty-state').exists()).toBe(false);
      expect(wrapper.text()).toContain('No sessions found.');
    });
  });

  describe('error state', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockRejectedValue(new Error('GraphQL error')),
      });
      await waitForPromises();
    });

    it('shows error alert', () => {
      const alert = wrapper.findComponent(GlAlert);
      expect(alert.exists()).toBe(true);
      expect(alert.text()).toContain('Failed to load sessions.');
    });

    it('does not show the storage disabled nudge on error, even when storage is disabled', async () => {
      createComponent({
        handler: jest.fn().mockRejectedValue(new Error('GraphQL error')),
        provide: {
          aiAuditEventsStorageEnabled: false,
          aiAuditEventsSettingsPath: '/groups/gitlab-org/-/settings/gitlab_duo/configuration',
        },
      });
      await waitForPromises();

      expect(wrapper.findComponent(GlAlert).exists()).toBe(true);
      expect(wrapper.findByTestId('storage-disabled-empty-state').exists()).toBe(false);
    });
  });

  describe('row click handling', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('emits row-click event when a row is clicked', async () => {
      const rows = wrapper.findAllByTestId('agent-artifacts-table-row');
      await rows.at(0).trigger('click');

      expect(wrapper.emitted('row-click')).toHaveLength(1);
      expect(wrapper.emitted('row-click')[0][0]).toEqual(
        normalizeLegacySession(mockArtifactNodes[0]),
      );
    });
  });

  describe('row actions', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const slots = {
      'row-actions': `<template #row-actions="{ item }"><span data-testid="test-row-action">{{ item.sessionId }}</span></template>`,
    };
    const findRowActions = () => wrapper.findAllByTestId('test-row-action');
    const findRowActionsCells = () => wrapper.findAllByTestId('row-actions-cell');
    const scrollsSideways = () =>
      wrapper.findByRole('table').element.parentElement.classList.contains('table-responsive');
    const sessionIds = () =>
      mockArtifactNodes.map((node) => normalizeLegacySession(node).sessionId);

    it.each([false, true])(
      'adds an Actions column last when given row actions, with drawerLayout %s',
      async (drawerLayout) => {
        createComponent({ slots, drawerLayout });
        await waitForPromises();

        expect(findColumnHeaders().at(-1)).toBe('Actions');
        expect(findRowActions().wrappers.map((action) => action.text())).toEqual(sessionIds());
      },
    );

    it('has no Actions column without row actions', async () => {
      createComponent();
      await waitForPromises();

      expect(findColumnHeaders()).not.toContain('Actions');
      expect(wrapper.findByTestId('row-actions').exists()).toBe(false);
    });

    it('scrolls sideways and pins the Actions column, so it stays in reach in a narrow panel', async () => {
      createComponent({ slots });
      await waitForPromises();

      expect(scrollsSideways()).toBe(true);
      expect(wrapper.findAll('th').wrappers.at(-1).classes()).toEqual(
        expect.arrayContaining([
          '@sm/panel:gl-sticky',
          '@sm/panel:gl-right-0',
          '@sm/panel:!gl-bg-default',
          '[table.gl-table_thead_&:hover]:!gl-bg-default',
        ]),
      );
      expect(findRowActionsCells().at(0).classes()).toEqual(
        expect.arrayContaining([
          '@sm/panel:gl-sticky',
          '@sm/panel:gl-right-0',
          '@sm/panel:!gl-bg-inherit',
        ]),
      );
      expect(wrapper.findByTestId('agent-artifacts-table-row').classes()).toContain(
        'gl-bg-default',
      );
    });

    it('keeps the table and its rows as they were without row actions', async () => {
      createComponent();
      await waitForPromises();

      expect(scrollsSideways()).toBe(false);
      expect(wrapper.findByTestId('agent-artifacts-table-row').classes()).not.toContain(
        'gl-bg-default',
      );
    });

    it('renders no row actions while the list loads', () => {
      createComponent({ slots });

      expect(findRowActions()).toHaveLength(0);
    });

    it('renders no row actions for an empty list', async () => {
      createComponent({
        slots,
        handler: jest.fn().mockResolvedValue(mockEmptyAgentArtifactsResponse),
      });
      await waitForPromises();

      expect(findRowActions()).toHaveLength(0);
    });

    it('renders no row actions when the list fails to load', async () => {
      createComponent({ slots, handler: jest.fn().mockRejectedValue(new Error('GraphQL error')) });
      await waitForPromises();

      expect(findRowActions()).toHaveLength(0);
    });

    describe('when a row action is clicked', () => {
      beforeEach(async () => {
        createComponent({ slots });
        await waitForPromises();
      });

      it.each`
        target                    | find
        ${'the action'}           | ${() => findRowActions().at(0)}
        ${'the rest of its cell'} | ${() => findRowActionsCells().at(0)}
      `('does not open the session or track opening it, on $target', async ({ find }) => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        await find().trigger('click');

        expect(wrapper.emitted('row-click')).toBeUndefined();
        expect(trackEventSpy).not.toHaveBeenCalled();
      });

      it('still opens the session from the rest of the row', async () => {
        await wrapper.findAllByTestId('agent-artifacts-table-row').at(0).trigger('click');

        expect(wrapper.emitted('row-click')).toHaveLength(1);
      });
    });
  });

  describe('filtering', () => {
    it('passes filter to GraphQL query', async () => {
      const filter = { name: 'Test Agent' };
      const handler = createComponent({ filter });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(expect.objectContaining(filter));
    });

    it('passes not filter to GraphQL query', async () => {
      const filter = { not: { name: 'Excluded Agent' } };
      const handler = createComponent({ filter });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(expect.objectContaining(filter));
    });

    it('resets pagination when filter changes', async () => {
      const handler = createComponent({ filter: { name: 'Initial' } });
      await waitForPromises();

      findPagination().vm.$emit('next', mockPageInfo.endCursor);
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(
        expect.objectContaining({ after: mockPageInfo.endCursor }),
      );

      await wrapper.setProps({ filter: { name: 'Updated' } });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(expect.objectContaining({ after: null, before: null }));
    });
  });

  describe('when neither groupFullPath nor projectFullPath is provided', () => {
    it('skips the query', async () => {
      const handler = createComponent({ provide: { groupFullPath: null } });
      await waitForPromises();

      expect(handler).not.toHaveBeenCalled();
    });
  });

  describe('project mode', () => {
    let handler;

    const createProjectComponent = () => {
      handler = jest.fn().mockResolvedValue(mockProjectAgentArtifactsResponse);
      const apolloProvider = createMockApollo([[getProjectAgentArtifactsQuery, handler]]);

      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider,
        provide: {
          groupFullPath: null,
          projectFullPath: PROJECT_FULL_PATH,
        },
        propsData: {
          filter: {},
        },
        stubs: {
          GlTruncate,
        },
      });
    };

    beforeEach(async () => {
      createProjectComponent();
      await waitForPromises();
    });

    it('queries the project query with projectFullPath and no group/project path vars', () => {
      expect(handler).toHaveBeenCalledWith(
        expect.objectContaining({ projectFullPath: PROJECT_FULL_PATH }),
      );
      const variables = handler.mock.calls[0][0];
      expect(variables).not.toHaveProperty('groupFullPath');
      expect(variables).not.toHaveProperty('projectPath');
    });

    it('renders rows from data.project.duoWorkflowSessionArtifacts', () => {
      expect(wrapper.findAllByTestId('session-link')).toHaveLength(mockArtifactNodes.length);
    });

    it('hides the redundant Project column', () => {
      expect(wrapper.findAllByTestId('project-link')).toHaveLength(0);
      expect(wrapper.findAll('th').wrappers.map((th) => th.text())).not.toContain('Project');
    });
  });

  describe('group mode', () => {
    let handler;

    beforeEach(async () => {
      handler = createComponent();
      await waitForPromises();
    });

    it('queries the group query with groupFullPath', () => {
      expect(handler).toHaveBeenCalledWith(
        expect.objectContaining({ groupFullPath: GROUP_FULL_PATH }),
      );
    });

    it('renders rows from data.group.duoWorkflowSessionArtifacts', () => {
      expect(wrapper.findAllByTestId('session-link')).toHaveLength(mockArtifactNodes.length);
    });
  });
  describe('when the aiGovernanceSessionsApi feature flag is enabled', () => {
    let legacyHandler;
    let sessionsHandler;

    const createSessionsComponent = ({
      handler = jest.fn().mockResolvedValue(mockAiGovernanceSessionsResponse),
      deepLinkedSessionId = null,
      filter = {},
    } = {}) => {
      legacyHandler = jest.fn().mockResolvedValue(mockAgentArtifactsResponse);
      sessionsHandler = handler;

      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider: createMockApollo([
          [getAgentArtifactsQuery, legacyHandler],
          [getAiGovernanceSessionsQuery, sessionsHandler],
        ]),
        provide: {
          groupFullPath: GROUP_FULL_PATH,
          glFeatures: { aiGovernanceSessionsApi: true },
        },
        propsData: { filter, deepLinkedSessionId },
        stubs: { GlTruncate },
      });
    };

    const findClampedWindowAlert = () => wrapper.findByTestId('clamped-window-alert');

    describe('the 180-day window note', () => {
      it('is hidden without a date filter', async () => {
        createSessionsComponent();
        await waitForPromises();

        expect(findClampedWindowAlert().exists()).toBe(false);
      });

      it('is hidden when the filter spans 180 days or less', async () => {
        createSessionsComponent({
          filter: { startTimeAfter: '2026-01-01', startTimeBefore: '2026-06-30' },
        });
        await waitForPromises();

        expect(findClampedWindowAlert().exists()).toBe(false);
      });

      it('counts UTC calendar days, so a 181-day span shows the note in every timezone', async () => {
        createSessionsComponent({
          filter: { startTimeAfter: '2026-01-01', startTimeBefore: '2026-07-01' },
        });
        await waitForPromises();

        expect(findClampedWindowAlert().text()).toContain('before Jul 1, 2026.');
      });

      it('names the 180 days shown when the filter spans more than 180 days', async () => {
        createSessionsComponent({
          filter: { startTimeAfter: '2025-01-01', startTimeBefore: '2026-01-15' },
        });
        await waitForPromises();

        expect(findClampedWindowAlert().text()).toBe(
          'Showing the 180 days before Jan 15, 2026. Sessions are listed for up to 180 days at a time.',
        );
      });

      it('shows the note when only "Created before" is set', async () => {
        createSessionsComponent({ filter: { startTimeBefore: '2025-03-01' } });
        await waitForPromises();

        expect(findClampedWindowAlert().text()).toBe(
          'Showing the 180 days before Mar 1, 2025. Sessions are listed for up to 180 days at a time.',
        );
      });

      it('counts up to today when only "Created after" is set', async () => {
        createSessionsComponent({ filter: { startTimeAfter: '2020-01-01' } });
        await waitForPromises();

        expect(findClampedWindowAlert().text()).toContain(
          `before ${formatDate(new Date(), 'mmm d, yyyy', true)}.`,
        );
      });
    });

    describe('in group mode', () => {
      beforeEach(async () => {
        createSessionsComponent();
        await waitForPromises();
      });

      it('queries aiGovernanceSessions instead of duoWorkflowSessionArtifacts', () => {
        expect(sessionsHandler).toHaveBeenCalledWith(
          expect.objectContaining({ groupFullPath: GROUP_FULL_PATH }),
        );
        expect(legacyHandler).not.toHaveBeenCalled();
      });

      it('renders the source session id, not the global id', () => {
        const ids = wrapper.findAllByTestId('session-link');

        expect(ids.at(0).text()).toBe(`#${mockGitlabDuoSessionNode.sessionId}`);
        expect(ids.at(1).text()).toBe(`#${mockClaudeCodeSessionNode.sessionId}`);
      });

      it('names a session by its flow type', () => {
        expect(wrapper.findAllByTestId('ai-item-name').at(0).text()).toBe(
          'False positive detection/v1',
        );
      });

      it('names a session without a flow type by its source', () => {
        expect(wrapper.findAllByTestId('ai-item-name').at(1).text()).toBe('Claude (glab)');
      });

      it('displays the audit events count of each session', () => {
        const auditCounts = wrapper.findAllByTestId('audit-events-count');

        expect(auditCounts).toHaveLength(2);
        expect(auditCounts.at(0).text()).toBe(`${mockGitlabDuoSessionNode.auditEventsCount}`);
        expect(auditCounts.at(1).text()).toBe(`${mockClaudeCodeSessionNode.auditEventsCount}`);
        expect(wrapper.findByTestId('audit-events-empty').exists()).toBe(false);
      });

      it('displays the session start time', () => {
        const startTime = wrapper.findAllByTestId('start-time').at(0);

        expect(startTime.text()).toContain('2026-03-05');
        expect(startTime.text()).toContain('22:14:17');
      });

      it('emits the session row unchanged on click', async () => {
        await wrapper.findAllByTestId('agent-artifacts-table-row').at(1).trigger('click');

        expect(wrapper.emitted('row-click')[0][0]).toEqual(mockClaudeCodeSessionNode);
      });
    });

    it.each([
      { flowType: 'code_review/v1', not: { projectPath: 'g/p' } },
      { not: { flowType: 'chat' } },
    ])('passes the filter %o through unchanged', async (filter) => {
      legacyHandler = jest.fn();
      sessionsHandler = jest.fn().mockResolvedValue(mockAiGovernanceSessionsResponse);

      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider: createMockApollo([[getAiGovernanceSessionsQuery, sessionsHandler]]),
        provide: {
          groupFullPath: GROUP_FULL_PATH,
          glFeatures: { aiGovernanceSessionsApi: true },
        },
        propsData: { filter },
      });
      await waitForPromises();

      expect(sessionsHandler).toHaveBeenCalledWith(expect.objectContaining(filter));
    });

    it.each([
      ['cursor', 'Cursor (glab)'],
      ['codex', 'Codex (glab)'],
      ['claude-code', 'Claude (glab)'],
      [null, 'Claude (glab)'],
    ])('names a glab session with the %s agent type after its agent', async (agentType, label) => {
      const handler = jest.fn().mockResolvedValue({
        data: {
          group: {
            ...mockAiGovernanceSessionsResponse.data.group,
            aiGovernanceSessions: {
              ...mockAiGovernanceSessionsResponse.data.group.aiGovernanceSessions,
              nodes: [{ ...mockClaudeCodeSessionNode, agentType }],
            },
          },
        },
      });
      createSessionsComponent({ handler });
      await waitForPromises();

      expect(wrapper.findByTestId('ai-item-name').text()).toBe(label);
    });

    it('labels an MCP session with an unknown agent type as the GitLab MCP server', async () => {
      const handler = jest.fn().mockResolvedValue({
        data: {
          group: {
            ...mockAiGovernanceSessionsResponse.data.group,
            aiGovernanceSessions: {
              ...mockAiGovernanceSessionsResponse.data.group.aiGovernanceSessions,
              nodes: [
                {
                  ...mockClaudeCodeSessionNode,
                  source: 'MCP',
                  flowType: null,
                  agentType: 'unknown',
                },
              ],
            },
          },
        },
      });
      createSessionsComponent({ handler });
      await waitForPromises();

      expect(wrapper.findByTestId('ai-item-client-type-name').text()).toBe('GitLab MCP server');
      expect(wrapper.findByTestId('ai-item-name').text()).toBe('GitLab MCP server');
      expect(wrapper.findComponent(ClientTypeIcon).props('clientType')).toEqual({
        name: 'GitLab MCP server',
        icon: 'tanuki',
      });
    });

    it.each([
      ['cursor', 'file-mock-cursor.svg'],
      ['codex', 'file-mock-codex.svg'],
      ['claude-code', 'file-mock-claude.svg'],
      ['opencode', null],
    ])('passes the %s agent type logo to the client type icon', async (agentType, logo) => {
      const handler = jest.fn().mockResolvedValue({
        data: {
          group: {
            ...mockAiGovernanceSessionsResponse.data.group,
            aiGovernanceSessions: {
              ...mockAiGovernanceSessionsResponse.data.group.aiGovernanceSessions,
              nodes: [{ ...mockClaudeCodeSessionNode, agentType }],
            },
          },
        },
      });
      createSessionsComponent({ handler });
      await waitForPromises();

      expect(wrapper.findComponent(ClientTypeIcon).props('logo')).toBe(logo);
      expect(wrapper.findComponent(ClientTypeIcon).props('logoClass')).toBe(
        agentType === 'codex' ? 'gl-scale-150' : null,
      );
    });

    it('shows a dash when a session has no session id', async () => {
      const handler = jest.fn().mockResolvedValue({
        data: {
          group: {
            ...mockAiGovernanceSessionsResponse.data.group,
            aiGovernanceSessions: {
              ...mockAiGovernanceSessionsResponse.data.group.aiGovernanceSessions,
              nodes: [{ ...mockGitlabDuoSessionNode, sessionId: null }],
            },
          },
        },
      });
      createSessionsComponent({ handler });
      await waitForPromises();

      expect(wrapper.findByTestId('session-link').exists()).toBe(false);
      expect(wrapper.findByTestId('session-id-empty').text()).toBe('—');
    });

    it('shows a dash when a session has no audit events count', async () => {
      const handler = jest.fn().mockResolvedValue({
        data: {
          group: {
            ...mockAiGovernanceSessionsResponse.data.group,
            aiGovernanceSessions: {
              ...mockAiGovernanceSessionsResponse.data.group.aiGovernanceSessions,
              nodes: [{ ...mockGitlabDuoSessionNode, auditEventsCount: null }],
            },
          },
        },
      });
      createSessionsComponent({ handler });
      await waitForPromises();

      expect(wrapper.findByTestId('audit-events-count').exists()).toBe(false);
      expect(wrapper.findByTestId('audit-events-empty').text()).toBe('—');
    });

    it.each([
      ['a GitLab Duo session by its workflow id', mockGitlabDuoSessionNode],
      ['an external session by its own session id', mockClaudeCodeSessionNode],
    ])('opens the deep-linked session, matching %s', async (_, node) => {
      createSessionsComponent({ deepLinkedSessionId: node.sessionId });
      await waitForPromises();

      expect(wrapper.emitted('row-click')).toEqual([[node]]);
    });

    it('does not match a deep link against the global id', async () => {
      createSessionsComponent({ deepLinkedSessionId: '501' });
      await waitForPromises();

      expect(wrapper.emitted('row-click')).toBeUndefined();
      expect(wrapper.emitted('deep-link-missed')).toHaveLength(1);
    });

    it('queries aiGovernanceSessions in project mode', async () => {
      const handler = jest.fn().mockResolvedValue(mockProjectAiGovernanceSessionsResponse);

      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider: createMockApollo([[getProjectAiGovernanceSessionsQuery, handler]]),
        provide: {
          groupFullPath: null,
          projectFullPath: PROJECT_FULL_PATH,
          glFeatures: { aiGovernanceSessionsApi: true },
        },
        propsData: { filter: { flowType: 'chat' } },
        stubs: { GlTruncate },
      });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(
        expect.objectContaining({ projectFullPath: PROJECT_FULL_PATH, flowType: 'chat' }),
      );
      expect(wrapper.findAllByTestId('session-link')).toHaveLength(2);
    });

    describe('with the Audit events filters flag', () => {
      it.each`
        mode         | query                                          | response                                   | provide
        ${'group'}   | ${getAiGovernanceSessionsFilteredQuery}        | ${mockAiGovernanceSessionsResponse}        | ${{ groupFullPath: GROUP_FULL_PATH }}
        ${'project'} | ${getProjectAiGovernanceSessionsFilteredQuery} | ${mockProjectAiGovernanceSessionsResponse} | ${{ groupFullPath: null, projectFullPath: PROJECT_FULL_PATH }}
      `(
        'sends the agent type and tool through the filtered query in $mode mode',
        async ({ query, response, provide }) => {
          const filteredHandler = jest.fn().mockResolvedValue(response);
          const plainHandler = jest.fn().mockResolvedValue(response);

          wrapper = mountExtended(AgentArtifactsTable, {
            apolloProvider: createMockApollo([
              [query, filteredHandler],
              [getAiGovernanceSessionsQuery, plainHandler],
              [getProjectAiGovernanceSessionsQuery, plainHandler],
            ]),
            provide: {
              ...provide,
              glFeatures: { aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: true },
            },
            propsData: { filter: { agentType: 'claude-code', toolName: 'Bash' } },
            stubs: { GlTruncate },
          });
          await waitForPromises();

          expect(filteredHandler).toHaveBeenCalledWith(
            expect.objectContaining({ agentType: 'claude-code', toolName: 'Bash' }),
          );
          expect(plainHandler).not.toHaveBeenCalled();
        },
      );

      it.each`
        mode         | query                                          | filteredQuery                                  | response                                   | provide
        ${'group'}   | ${getAiGovernanceSessionsToolRiskQuery}        | ${getAiGovernanceSessionsFilteredQuery}        | ${mockAiGovernanceSessionsResponse}        | ${{ groupFullPath: GROUP_FULL_PATH }}
        ${'project'} | ${getProjectAiGovernanceSessionsToolRiskQuery} | ${getProjectAiGovernanceSessionsFilteredQuery} | ${mockProjectAiGovernanceSessionsResponse} | ${{ groupFullPath: null, projectFullPath: PROJECT_FULL_PATH }}
      `(
        'sends the tool action only through its own query in $mode mode, behind the tool risk flag',
        async ({ query, filteredQuery, response, provide }) => {
          const toolRiskHandler = jest.fn().mockResolvedValue(response);
          const filteredHandler = jest.fn().mockResolvedValue(response);

          wrapper = mountExtended(AgentArtifactsTable, {
            apolloProvider: createMockApollo([
              [query, toolRiskHandler],
              [filteredQuery, filteredHandler],
            ]),
            provide: {
              ...provide,
              glFeatures: {
                aiGovernanceSessionsApi: true,
                aiGovernanceAuditEventsFilters: true,
                aiGovernanceToolRiskFilter: true,
              },
            },
            propsData: { filter: { toolRisk: 'DESTROY' } },
            stubs: { GlTruncate },
          });
          await waitForPromises();

          expect(toolRiskHandler).toHaveBeenCalledWith(
            expect.objectContaining({ toolRisk: 'DESTROY' }),
          );
          expect(filteredHandler).not.toHaveBeenCalled();
        },
      );

      it('keeps the plain sessions query when the flag is off', async () => {
        const plainHandler = jest.fn().mockResolvedValue(mockAiGovernanceSessionsResponse);
        const filteredHandler = jest.fn().mockResolvedValue(mockAiGovernanceSessionsResponse);

        wrapper = mountExtended(AgentArtifactsTable, {
          apolloProvider: createMockApollo([
            [getAiGovernanceSessionsQuery, plainHandler],
            [getAiGovernanceSessionsFilteredQuery, filteredHandler],
          ]),
          provide: {
            groupFullPath: GROUP_FULL_PATH,
            glFeatures: { aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: false },
          },
          stubs: { GlTruncate },
        });
        await waitForPromises();

        expect(plainHandler).toHaveBeenCalled();
        expect(filteredHandler).not.toHaveBeenCalled();
      });
    });
  });

  describe('usage column', () => {
    const duoUsage = {
      status: 'AVAILABLE',
      unavailableReason: null,
      credits: 12.5,
      primaryModel: 'claude-sonnet-4',
      updatedAt: '2026-03-06T04:00:00Z',
      __typename: 'AiGovernanceSessionUsage',
    };
    const usageResponse = {
      data: {
        group: {
          ...mockAiGovernanceSessionsResponse.data.group,
          aiGovernanceSessions: {
            ...mockAiGovernanceSessionsResponse.data.group.aiGovernanceSessions,
            nodes: [
              { ...mockGitlabDuoSessionNode, usage: duoUsage },
              { ...mockClaudeCodeSessionNode, usage: null },
            ],
          },
        },
      },
    };

    const createUsageComponent = (glFeatures) => {
      const handler = jest.fn().mockResolvedValue(usageResponse);

      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider: createMockApollo([[getAiGovernanceSessionsQuery, handler]]),
        provide: { groupFullPath: GROUP_FULL_PATH, glFeatures },
        stubs: { GlTruncate },
      });

      return handler;
    };

    const findHeaders = () => wrapper.findAll('th').wrappers.map((th) => th.text());

    it('shows the Usage column after User in the dashboard drawer layout', async () => {
      const handler = jest.fn().mockResolvedValue(usageResponse);

      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider: createMockApollo([[getAiGovernanceSessionsQuery, handler]]),
        provide: {
          groupFullPath: GROUP_FULL_PATH,
          glFeatures: { aiGovernanceSessionsApi: true, aiGovernanceSessionUsage: true },
        },
        propsData: { filter: {}, drawerLayout: true },
        stubs: { GlTruncate },
      });
      await waitForPromises();

      expect(findHeaders()).toEqual(['Session ID', 'Agent', 'User', 'Usage', 'Project']);
    });

    describe('when the aiGovernanceSessionUsage feature flag is enabled', () => {
      let handler;

      beforeEach(async () => {
        handler = createUsageComponent({
          aiGovernanceSessionsApi: true,
          aiGovernanceSessionUsage: true,
        });
        await waitForPromises();
      });

      it('requests usage', () => {
        expect(handler).toHaveBeenCalledWith(expect.objectContaining({ includeUsage: true }));
      });

      it('shows the Usage column after Audit events', () => {
        const headers = findHeaders();

        expect(headers.indexOf('Usage')).toBe(headers.indexOf('Audit events') + 1);
      });

      it('shows the credits of a GitLab Duo session with their unit', () => {
        expect(wrapper.findByTestId('usage').text()).toBe('12.5 credits');
      });

      it('shows an em dash with a tooltip for a connected agent session', () => {
        const empty = wrapper.findByTestId('usage-empty');

        expect(empty.text()).toBe('—');
        expect(empty.attributes('title')).toBe('Only GitLab Duo sessions use GitLab Credits.');
      });
    });

    describe('with the Audit events filters flag on too', () => {
      it('requests and shows usage through the filtered query', async () => {
        const handler = jest.fn().mockResolvedValue(usageResponse);

        wrapper = mountExtended(AgentArtifactsTable, {
          apolloProvider: createMockApollo([[getAiGovernanceSessionsFilteredQuery, handler]]),
          provide: {
            groupFullPath: GROUP_FULL_PATH,
            glFeatures: {
              aiGovernanceSessionsApi: true,
              aiGovernanceSessionUsage: true,
              aiGovernanceAuditEventsFilters: true,
            },
          },
          stubs: { GlTruncate },
        });
        await waitForPromises();

        expect(handler).toHaveBeenCalledWith(expect.objectContaining({ includeUsage: true }));
        expect(wrapper.findByTestId('usage').text()).toBe('12.5 credits');
      });
    });

    describe('with the tool risk filter flag on too', () => {
      it('requests and shows usage through the tool risk query', async () => {
        const handler = jest.fn().mockResolvedValue(usageResponse);

        wrapper = mountExtended(AgentArtifactsTable, {
          apolloProvider: createMockApollo([[getAiGovernanceSessionsToolRiskQuery, handler]]),
          provide: {
            groupFullPath: GROUP_FULL_PATH,
            glFeatures: {
              aiGovernanceSessionsApi: true,
              aiGovernanceSessionUsage: true,
              aiGovernanceAuditEventsFilters: true,
              aiGovernanceToolRiskFilter: true,
            },
          },
          stubs: { GlTruncate },
        });
        await waitForPromises();

        expect(handler).toHaveBeenCalledWith(expect.objectContaining({ includeUsage: true }));
        expect(wrapper.findByTestId('usage').text()).toBe('12.5 credits');
      });
    });

    describe('when the aiGovernanceSessionUsage feature flag is disabled', () => {
      let handler;

      beforeEach(async () => {
        handler = createUsageComponent({ aiGovernanceSessionsApi: true });
        await waitForPromises();
      });

      it('does not request usage', () => {
        expect(handler).toHaveBeenCalledWith(expect.objectContaining({ includeUsage: false }));
      });

      it('does not show the Usage column', () => {
        expect(findHeaders()).not.toContain('Usage');
      });
    });

    it('does not send includeUsage to the legacy field', async () => {
      const handler = createComponent({
        provide: { glFeatures: { aiGovernanceSessionUsage: true } },
      });
      await waitForPromises();

      expect(handler.mock.calls[0][0]).not.toHaveProperty('includeUsage');
      expect(findHeaders()).not.toContain('Usage');
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const LINKED_ITEM_EVENT = 'click_linked_item_on_ai_audit_events_report';
    let trackEventSpy;

    beforeEach(async () => {
      createComponent();
      await waitForPromises();
      ({ trackEventSpy } = bindInternalEventDocument(wrapper.element));
    });

    it('tracks a session opened by a row click', async () => {
      await wrapper.findAllByTestId('agent-artifacts-table-row').at(0).trigger('click');

      expect(wrapper.emitted('row-click')).toHaveLength(1);
      expect(trackEventSpy).toHaveBeenCalledWith(
        'open_session_on_ai_audit_events_report',
        {},
        undefined,
      );
    });

    it('does not track a session opened by a deep link', async () => {
      createComponent({
        deepLinkedSessionId: String(getIdFromGraphQLId(mockArtifactNodes[0].id)),
      });
      await waitForPromises();

      expect(wrapper.emitted('row-click')).toHaveLength(1);
      expect(trackEventSpy).not.toHaveBeenCalled();
    });

    it.each([
      ['next', mockPageInfo.endCursor],
      ['prev', mockPageInfo.startCursor],
    ])('tracks a %s page change', async (direction, cursor) => {
      findPagination().vm.$emit(direction, cursor);
      await waitForPromises();

      expect(trackEventSpy).toHaveBeenCalledTimes(1);
      expect(trackEventSpy).toHaveBeenCalledWith(
        'paginate_ai_audit_events_report',
        { label: direction },
        undefined,
      );
    });

    it('marks the user links as linked item clicks', () => {
      expect(wrapper.findAllByTestId('user-link').at(0).attributes()).toMatchObject({
        'data-event-tracking': LINKED_ITEM_EVENT,
        'data-event-label': 'user',
        'data-event-property': 'table',
      });
      expect(
        wrapper.findAllByTestId('user-avatar').at(0).element.closest('a').dataset.eventLabel,
      ).toBe('user');
    });

    it('marks the project links as linked item clicks', () => {
      expect(wrapper.findAllByTestId('project-link').at(0).attributes()).toMatchObject({
        'data-event-tracking': LINKED_ITEM_EVENT,
        'data-event-label': 'project',
        'data-event-property': 'table',
      });
    });

    it.each([
      ['user', 'user-link'],
      ['project', 'project-link'],
    ])('tracks a click on a %s link', (label, testId) => {
      const { triggerEvent } = bindInternalEventDocument(wrapper.element);

      triggerEvent(`[data-testid="${testId}"]`);

      expect(trackEventSpy).toHaveBeenCalledWith(LINKED_ITEM_EVENT, { label, property: 'table' });
    });
  });

  describe('violations', () => {
    const withViolations = (response, container) => ({
      data: {
        [container]: {
          ...response.data[container],
          aiGovernanceSessions: {
            ...response.data[container].aiGovernanceSessions,
            nodes: [
              { ...mockGitlabDuoSessionNode, violationsCount: 2 },
              { ...mockClaudeCodeSessionNode, violationsCount: 0 },
            ],
          },
        },
      },
    });
    const groupResponse = withViolations(mockAiGovernanceSessionsResponse, 'group');
    const projectResponse = withViolations(mockProjectAiGovernanceSessionsResponse, 'project');

    const createViolationsComponent = ({
      handlers,
      glFeatures = {},
      provide = { groupFullPath: GROUP_FULL_PATH },
      filter = {},
      drawerLayout = false,
    } = {}) => {
      wrapper = mountExtended(AgentArtifactsTable, {
        apolloProvider: createMockApollo(handlers),
        provide: {
          ...provide,
          glFeatures: {
            aiGovernanceSessionsApi: true,
            aiGovernanceViolations: true,
            ...glFeatures,
          },
        },
        propsData: { filter, drawerLayout },
        stubs: { GlTruncate },
      });
    };

    it.each`
      mode         | query                                            | response           | provide
      ${'group'}   | ${getAiGovernanceSessionsViolationsQuery}        | ${groupResponse}   | ${{ groupFullPath: GROUP_FULL_PATH }}
      ${'project'} | ${getProjectAiGovernanceSessionsViolationsQuery} | ${projectResponse} | ${{ groupFullPath: null, projectFullPath: PROJECT_FULL_PATH }}
    `(
      'sends the violation filter through its own query in $mode mode',
      async ({ query, response, provide }) => {
        const handler = jest.fn().mockResolvedValue(response);

        createViolationsComponent({
          handlers: [[query, handler]],
          provide,
          filter: { hasViolation: true },
        });
        await waitForPromises();

        expect(handler).toHaveBeenCalledWith(expect.objectContaining({ hasViolation: true }));
      },
    );

    it('keeps the tool action when the tool risk flag is on too', async () => {
      const handler = jest.fn().mockResolvedValue(groupResponse);
      const toolRiskHandler = jest.fn().mockResolvedValue(mockAiGovernanceSessionsResponse);

      createViolationsComponent({
        handlers: [
          [getAiGovernanceSessionsViolationsToolRiskQuery, handler],
          [getAiGovernanceSessionsToolRiskQuery, toolRiskHandler],
        ],
        glFeatures: { aiGovernanceAuditEventsFilters: true, aiGovernanceToolRiskFilter: true },
        filter: { toolRisk: 'DESTROY', hasViolation: false },
      });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith(
        expect.objectContaining({ toolRisk: 'DESTROY', hasViolation: false }),
      );
      expect(toolRiskHandler).not.toHaveBeenCalled();
    });

    describe('Needs review column', () => {
      const violationsHandler = () => jest.fn().mockResolvedValue(groupResponse);

      it('follows the user in the drawer layout and flags sessions with a violation', async () => {
        createViolationsComponent({
          handlers: [[getAiGovernanceSessionsViolationsQuery, violationsHandler()]],
          drawerLayout: true,
        });
        await waitForPromises();

        expect(findColumnHeaders()).toEqual([
          'Session ID',
          'Agent',
          'User',
          'Needs review',
          'Project',
        ]);
        expect(wrapper.findAllByTestId('violations-badge')).toHaveLength(1);
        expect(wrapper.findByTestId('violations-badge').text()).toBe('2 violations');
      });

      it('follows the audit events count on the Audit events tab', async () => {
        createViolationsComponent({
          handlers: [[getAiGovernanceSessionsViolationsQuery, violationsHandler()]],
        });
        await waitForPromises();

        expect(findColumnHeaders()).toEqual([
          'AI Item',
          'User',
          'Session ID',
          'Audit events',
          'Needs review',
          'Project',
          'Start time',
        ]);
      });

      it('is not shown when the flag is off', async () => {
        const plainHandler = jest.fn().mockResolvedValue(mockAiGovernanceSessionsResponse);

        createViolationsComponent({
          handlers: [[getAiGovernanceSessionsQuery, plainHandler]],
          glFeatures: { aiGovernanceViolations: false },
        });
        await waitForPromises();

        expect(plainHandler).toHaveBeenCalled();
        expect(findColumnHeaders()).not.toContain('Needs review');
        expect(wrapper.findAllByTestId('violations-badge')).toHaveLength(0);
      });
    });
  });
});
