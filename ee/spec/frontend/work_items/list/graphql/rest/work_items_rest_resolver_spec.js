import MockAdapter from 'axios-mock-adapter';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { workItemsRestResolver } from 'ee/work_items/list/graphql/rest/work_items_rest_resolver';
import getWorkItemsAiSessionsQuery from 'ee/work_items/list/graphql/get_work_items_ai_sessions.query.graphql';

jest.mock('~/sentry/sentry_browser_wrapper');

const FULL_PATH = 'gitlab-org/gitlab-shell';
const ENCODED_PATH = encodeURIComponent(FULL_PATH);
const ENDPOINT = `/api/v4/namespaces/${ENCODED_PATH}/-/work_items`;

const makeNamespace = (fullPath = FULL_PATH, { isGroup = false } = {}) => ({
  fullPath,
  isGroup,
});

const makeRestItem = (overrides = {}) => ({
  global_id: 'gid://gitlab/WorkItem/1',
  iid: 42,
  title: 'My work item',
  state: 'opened',
  created_at: '2024-01-01T00:00:00Z',
  updated_at: '2024-01-02T00:00:00Z',
  closed_at: null,
  reference: 'gitlab-org/gitlab-shell#42',
  web_path: '/gitlab-org/gitlab-shell/-/work_items/42',
  web_url: 'http://localhost/gitlab-org/gitlab-shell/-/work_items/42',
  user_discussions_count: 0,
  author: {
    id: 1,
    name: 'Administrator',
    username: 'root',
    avatar_url: 'http://localhost/avatar.png',
    web_path: '/root',
  },
  namespace: {
    id: 10,
    full_path: FULL_PATH,
  },
  work_item_type: {
    id: 5,
    name: 'Issue',
    icon_name: 'issue-type-issue',
  },
  features: null,
  ...overrides,
});

describe('EE workItemsRestResolver', () => {
  let mockAxios;

  beforeEach(() => {
    mockAxios = new MockAdapter(axios);
    window.gon = { api_version: 'v4' };
  });

  afterEach(() => {
    mockAxios.restore();
    delete window.gon;
  });

  describe('include_archived param', () => {
    it('is set for project namespaces', async () => {
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [], {});

      await workItemsRestResolver(makeNamespace(), {});

      expect(mockAxios.history.get[0].params.get('include_archived')).toBe('true');
    });

    it('is not set for group namespaces', async () => {
      mockAxios.onGet('/api/v4/namespaces/my-group/-/work_items').reply(HTTP_STATUS_OK, [], {});

      await workItemsRestResolver(makeNamespace('my-group', { isGroup: true }), {});

      expect(mockAxios.history.get[0].params.has('include_archived')).toBe(false);
    });
  });

  describe('features.healthStatus mapping', () => {
    it.each([
      ['on_track', 'onTrack'],
      ['needs_attention', 'needsAttention'],
      ['at_risk', 'atRisk'],
    ])('converts %s to %s in camelCase format', async (snakeCase, camelCase) => {
      const item = makeRestItem({
        features: {
          health_status: {
            health_status: snakeCase,
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const healthStatusWidget = nodes[0].features.healthStatus;

      expect(healthStatusWidget).toMatchObject({
        __typename: 'WorkItemWidgetHealthStatus',
        healthStatus: camelCase,
      });
    });

    it('uses original value as fallback for unknown health status values', async () => {
      const item = makeRestItem({
        features: {
          health_status: {
            health_status: 'unknown_status',
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const healthStatusWidget = nodes[0].features.healthStatus;

      expect(healthStatusWidget).toMatchObject({
        __typename: 'WorkItemWidgetHealthStatus',
        healthStatus: 'unknown_status',
      });
    });
  });

  describe('features.status mapping', () => {
    it('maps status from features.status.status to features.status', async () => {
      const item = makeRestItem({
        features: {
          status: {
            status: {
              id: 1,
              name: 'In Progress',
              category: 'started',
              color: '#428bca',
              description: 'Work is in progress',
              icon_name: 'status-running',
              position: 1,
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const statusWidget = nodes[0].features.status;

      expect(statusWidget).toMatchObject({
        __typename: 'WorkItemWidgetStatus',
        status: {
          id: 1,
          name: 'In Progress',
          category: 'started',
          color: '#428bca',
          description: 'Work is in progress',
          iconName: 'status-running',
          position: 1,
          __typename: 'WorkItemStatus',
        },
      });
    });
  });

  describe('features.weight mapping', () => {
    it('maps weight from features.weight.weight to features.weight', async () => {
      const item = makeRestItem({
        features: {
          weight: {
            weight: 5,
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const weightWidget = nodes[0].features.weight;

      expect(weightWidget).toMatchObject({
        __typename: 'WorkItemWidgetWeight',
        weight: 5,
      });
    });

    it('handles weight value of 0', async () => {
      const item = makeRestItem({
        features: {
          weight: {
            weight: 0,
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const weightWidget = nodes[0].features.weight;

      expect(weightWidget).toMatchObject({
        __typename: 'WorkItemWidgetWeight',
        weight: 0,
      });
    });
  });

  describe('features.iteration mapping', () => {
    it('maps iteration from features.iteration.iteration to features.iteration', async () => {
      const item = makeRestItem({
        features: {
          iteration: {
            iteration: {
              id: 100,
              title: 'Sprint 1',
              start_date: '2024-01-01',
              due_date: '2024-01-14',
              web_url: 'https://gitlab.example.com/groups/my-group/-/iterations/1',
              iteration_cadence: {
                id: 10,
                title: 'Weekly Sprints',
              },
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const iterationWidget = nodes[0].features.iteration;

      expect(iterationWidget).toMatchObject({
        __typename: 'WorkItemWidgetIteration',
        iteration: {
          id: 'gid://gitlab/Iteration/100',
          title: 'Sprint 1',
          startDate: '2024-01-01',
          dueDate: '2024-01-14',
          webPath: '/groups/my-group/-/iterations/1',
          iterationCadence: {
            id: 'gid://gitlab/Iterations::Cadence/10',
            title: 'Weekly Sprints',
            __typename: 'IterationCadence',
          },
          __typename: 'Iteration',
        },
      });
    });

    it('handles missing optional iteration fields', async () => {
      const item = makeRestItem({
        features: {
          iteration: {
            iteration: {
              id: 100,
              title: 'Sprint 1',
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const iterationWidget = nodes[0].features.iteration;

      expect(iterationWidget.iteration).toMatchObject({
        __typename: 'Iteration',
        id: 'gid://gitlab/Iteration/100',
        title: 'Sprint 1',
        startDate: null,
        dueDate: null,
        webPath: null,
        iterationCadence: null,
      });
    });
  });

  describe('features.hierarchy mapping', () => {
    // CE maps HIERARCHY unconditionally, so it stays present with no `hierarchy` key.
    it.each([null, {}, { hierarchy: { parent: null, has_parent: false } }])(
      'returns a null parent when features is %p',
      async (featuresValue) => {
        const item = makeRestItem({ features: featuresValue });
        mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

        const { nodes } = await workItemsRestResolver(makeNamespace(), {});

        expect(nodes[0].features.hierarchy).toMatchObject({
          __typename: 'WorkItemWidgetHierarchy',
          parent: null,
        });
      },
    );

    it('maps parent from features.hierarchy.parent to features.hierarchy', async () => {
      const item = makeRestItem({
        features: {
          hierarchy: {
            parent: {
              global_id: 'gid://gitlab/WorkItem/10',
              iid: 5,
              title: 'Parent work item',
              title_html: '<p>Parent work item</p>',
              confidential: true,
              web_url: 'https://gitlab.example.com/work_items/10',
              work_item_type: {
                id: 1,
                name: 'Epic',
                icon_name: 'issue-type-epic',
              },
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const hierarchyWidget = nodes[0].features.hierarchy;

      expect(hierarchyWidget).toMatchObject({
        __typename: 'WorkItemWidgetHierarchy',
        parent: {
          __typename: 'WorkItem',
          id: 'gid://gitlab/WorkItem/10',
          iid: '5',
          title: 'Parent work item',
          titleHtml: '<p>Parent work item</p>',
          confidential: true,
          webUrl: 'https://gitlab.example.com/work_items/10',
          namespace: {
            __typename: 'Namespace',
            id: 'gid://gitlab/Namespace/10',
            fullPath: FULL_PATH,
          },
          workItemType: {
            __typename: 'WorkItemType',
            id: 'gid://gitlab/WorkItems::Type/1',
            name: 'Epic',
            iconName: 'issue-type-epic',
          },
        },
      });
    });

    it('maps a parent to its own namespace when it differs from the list namespace', async () => {
      const item = makeRestItem({
        features: {
          hierarchy: {
            parent: {
              global_id: 'gid://gitlab/WorkItem/10',
              iid: 5,
              title: 'Parent work item',
              namespace: {
                id: 77,
                kind: 'group',
                full_path: 'other-group',
              },
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const hierarchyWidget = nodes[0].features.hierarchy;

      expect(hierarchyWidget.parent.namespace).toEqual({
        __typename: 'Namespace',
        id: 'gid://gitlab/Namespaces::GroupNamespace/77',
        fullPath: 'other-group',
      });
    });

    it('handles missing optional parent fields', async () => {
      const item = makeRestItem({
        features: {
          hierarchy: {
            parent: {
              global_id: 'gid://gitlab/WorkItem/10',
              iid: 5,
              title: 'Parent work item',
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const hierarchyWidget = nodes[0].features.hierarchy;

      expect(hierarchyWidget.parent).toMatchObject({
        __typename: 'WorkItem',
        id: 'gid://gitlab/WorkItem/10',
        iid: '5',
        title: 'Parent work item',
        confidential: false,
        webUrl: null,
        workItemType: null,
      });
    });
  });

  describe('features.linkedItems mapping', () => {
    it('maps linked_items from features.linked_items to features.linkedItems with default counts', async () => {
      const item = makeRestItem({
        features: {
          linked_items: {
            blocking_count: 0,
            blocked_by_count: 0,
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const linkedItemsWidget = nodes[0].features.linkedItems;

      expect(linkedItemsWidget).toMatchObject({
        __typename: 'WorkItemWidgetLinkedItems',
        blockingCount: 0,
        blockedByCount: 0,
      });
    });

    it('maps linked_items with custom counts', async () => {
      const item = makeRestItem({
        features: {
          linked_items: {
            blocking_count: 3,
            blocked_by_count: 5,
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const linkedItemsWidget = nodes[0].features.linkedItems;

      expect(linkedItemsWidget).toMatchObject({
        __typename: 'WorkItemWidgetLinkedItems',
        blockingCount: 3,
        blockedByCount: 5,
      });
    });

    it('handles zero blocking_count and non-zero blocked_by_count', async () => {
      const item = makeRestItem({
        features: {
          linked_items: {
            blocking_count: 0,
            blocked_by_count: 2,
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});
      const linkedItemsWidget = nodes[0].features.linkedItems;

      expect(linkedItemsWidget).toMatchObject({
        __typename: 'WorkItemWidgetLinkedItems',
        blockingCount: 0,
        blockedByCount: 2,
      });
    });
  });

  describe('EE features mapping', () => {
    it('returns populated features on each work item', async () => {
      const item = makeRestItem();
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features).toMatchObject({
        __typename: 'WorkItemFeatures',
        labels: { __typename: 'WorkItemWidgetLabels' },
      });
    });

    it('maps status to features.status', async () => {
      const item = makeRestItem({
        features: {
          status: {
            status: {
              id: 1,
              name: 'In Progress',
              category: 'started',
              color: '#428bca',
              description: 'Work is in progress',
              icon_name: 'status-running',
              position: 1,
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features.status).toMatchObject({
        __typename: 'WorkItemWidgetStatus',
        status: {
          __typename: 'WorkItemStatus',
          id: 1,
          name: 'In Progress',
          category: 'started',
          color: '#428bca',
          description: 'Work is in progress',
          iconName: 'status-running',
          position: 1,
        },
      });
    });

    it.each([
      ['on_track', 'onTrack'],
      ['needs_attention', 'needsAttention'],
      ['at_risk', 'atRisk'],
    ])('maps health_status %s to features.healthStatus as %s', async (snakeCase, camelCase) => {
      const item = makeRestItem({
        features: {
          health_status: { health_status: snakeCase },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features.healthStatus).toMatchObject({
        __typename: 'WorkItemWidgetHealthStatus',
        healthStatus: camelCase,
      });
    });

    it('maps weight to features.weight', async () => {
      const item = makeRestItem({
        features: {
          weight: { weight: 5 },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features.weight).toMatchObject({
        __typename: 'WorkItemWidgetWeight',
        weight: 5,
      });
    });

    it('maps iteration to features.iteration', async () => {
      const item = makeRestItem({
        features: {
          iteration: {
            iteration: {
              id: 100,
              title: 'Sprint 1',
              start_date: '2024-01-01',
              due_date: '2024-01-14',
              web_url: 'https://gitlab.example.com/groups/my-group/-/iterations/1',
              iteration_cadence: {
                id: 10,
                title: 'Weekly Sprints',
              },
            },
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features.iteration).toMatchObject({
        __typename: 'WorkItemWidgetIteration',
        iteration: {
          __typename: 'Iteration',
          id: 'gid://gitlab/Iteration/100',
          title: 'Sprint 1',
          startDate: '2024-01-01',
          dueDate: '2024-01-14',
          webPath: '/groups/my-group/-/iterations/1',
          iterationCadence: {
            __typename: 'IterationCadence',
            id: 'gid://gitlab/Iterations::Cadence/10',
            title: 'Weekly Sprints',
          },
        },
      });
    });

    it('maps linked_items to features.linkedItems', async () => {
      const item = makeRestItem({
        features: {
          linked_items: {
            blocking_count: 3,
            blocked_by_count: 5,
          },
        },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features.linkedItems).toMatchObject({
        __typename: 'WorkItemWidgetLinkedItems',
        blockingCount: 3,
        blockedByCount: 5,
      });
    });

    it('includes CE features (labels, assignees, milestone, startAndDueDate, hierarchy)', async () => {
      const item = makeRestItem();
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features).toMatchObject({
        labels: { __typename: 'WorkItemWidgetLabels' },
        assignees: { __typename: 'WorkItemWidgetAssignees' },
        milestone: { __typename: 'WorkItemWidgetMilestone' },
        startAndDueDate: { __typename: 'WorkItemWidgetStartAndDueDate' },
        hierarchy: { __typename: 'WorkItemWidgetHierarchy' },
      });
    });

    // An empty feature here survives the detail query, since the `features` policy merges.
    it.each([null, {}])(
      'returns null EE features when the type does not support them (features is %p)',
      async (featuresValue) => {
        const item = makeRestItem({ features: featuresValue });
        mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

        const { nodes } = await workItemsRestResolver(makeNamespace(), {});

        expect(nodes[0].features).toMatchObject({
          status: null,
          healthStatus: null,
          weight: null,
          iteration: null,
          linkedItems: null,
        });
      },
    );

    it('maps only the EE features the REST response includes', async () => {
      const item = makeRestItem({
        features: { health_status: { health_status: null }, weight: { weight: null } },
      });
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [item], {});

      const { nodes } = await workItemsRestResolver(makeNamespace(), {});

      expect(nodes[0].features).toMatchObject({
        healthStatus: { __typename: 'WorkItemWidgetHealthStatus', healthStatus: null },
        weight: { __typename: 'WorkItemWidgetWeight', weight: null },
        status: null,
        iteration: null,
        linkedItems: null,
      });
    });
  });

  describe('features.aiSession', () => {
    const session = {
      agentPresence: {
        sessionId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1',
        userPermissions: { readDuoWorkflow: true },
      },
      agentPresenceStatus: 'RUNNING',
      agentPresenceHumanStatus: 'running',
    };
    const withSession = (workItemId, widget) => ({
      data: {
        namespace: {
          workItems: {
            nodes: [
              {
                id: workItemId,
                features: { aiSession: widget },
              },
            ],
          },
        },
      },
    });
    let client;

    beforeEach(() => {
      client = {
        query: jest.fn().mockResolvedValue(withSession('gid://gitlab/WorkItem/1', session)),
      };
      mockAxios.onGet(ENDPOINT).reply(HTTP_STATUS_OK, [makeRestItem()], {});
    });

    it('does not fetch sessions unless asked to', async () => {
      const result = await workItemsRestResolver(makeNamespace(), {}, { client });

      expect(client.query).not.toHaveBeenCalled();
      expect(result.nodes[0].features.aiSession).toBeNull();
    });

    it('fetches sessions for the page in one batched call and adds them to the item', async () => {
      const result = await workItemsRestResolver(
        makeNamespace(),
        {},
        { client, includeAiSessions: true },
      );

      expect(client.query).toHaveBeenCalledTimes(1);
      expect(client.query).toHaveBeenCalledWith({
        query: getWorkItemsAiSessionsQuery,
        variables: { fullPath: FULL_PATH, ids: ['gid://gitlab/WorkItem/1'] },
        fetchPolicy: 'no-cache',
      });
      expect(result.nodes[0].features.aiSession).toEqual({
        __typename: 'WorkItemWidgetAiSession',
        ...session,
      });
    });

    it('leaves items without a session untouched', async () => {
      client.query.mockResolvedValue(
        withSession('gid://gitlab/WorkItem/1', { agentPresence: null }),
      );

      const result = await workItemsRestResolver(
        makeNamespace(),
        {},
        { client, includeAiSessions: true },
      );

      expect(result.nodes[0].features.aiSession).toBeNull();
    });

    it('still returns the items when the session fetch fails', async () => {
      const error = new Error('boom');
      client.query.mockRejectedValue(error);

      const result = await workItemsRestResolver(
        makeNamespace(),
        {},
        { client, includeAiSessions: true },
      );

      expect(result.nodes).toHaveLength(1);
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });
  });
});
