import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert } from '@gitlab/ui';
import gql from 'graphql-tag';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { config } from '~/graphql_shared/issuable_client';
import getDuoAgentSessionsOnWorkItemQuery from 'ee/ai/shared/widgets/graphql/get_duo_agent_sessions_on_work_item.query.graphql';
import getDuoAgentSessionsOnMergeRequestQuery from 'ee/ai/shared/widgets/graphql/get_duo_agent_sessions_on_merge_request.query.graphql';
import workItemClosingMergeRequestsQuery from 'ee/work_items/components/software_factory/graphql/work_item_closing_merge_requests.query.graphql';
import SoftwareFactoryContent from 'ee/work_items/components/software_factory/software_factory_content.vue';
import SoftwareFactoryWorkPlan from 'ee/work_items/components/software_factory/software_factory_work_plan.vue';
import { buildSession, buildWorkItemSessionsQueryResponse } from 'ee_jest/ai/mocks';
import {
  WORK_ITEM_ID,
  buildMergeRequest,
  buildWorkItem,
  closingMergeRequests,
  closingMergeRequestsResponse,
  mergeRequestSessionsResponse,
  mergedMergeRequest,
  openMergeRequest,
} from './mock_data';

Vue.use(VueApollo);

jest.mock('~/sentry/sentry_browser_wrapper');

const workplanSession = buildSession({
  id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1',
  workflowDefinition: 'workplan/v1',
});
const developerSession = buildSession({
  id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/2',
  workflowDefinition: 'developer/v1',
});
const fixPipelineSession = buildSession({
  id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/3',
  workflowDefinition: 'fix_pipeline/v1',
});
const codeReviewSession = buildSession({
  id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/4',
  workflowDefinition: 'code_review/v1',
});

describe('SoftwareFactoryContent', () => {
  let wrapper;
  let workItemSessionsHandler;
  let developmentHandler;
  let mergeRequestSessionsHandler;

  const createApolloProvider = () =>
    createMockApollo(
      [
        [getDuoAgentSessionsOnWorkItemQuery, workItemSessionsHandler],
        [workItemClosingMergeRequestsQuery, developmentHandler],
        [getDuoAgentSessionsOnMergeRequestQuery, mergeRequestSessionsHandler],
      ],
      {},
      config.cacheConfig,
    );

  const createComponent = ({
    workItem = buildWorkItem(),
    apolloProvider = createApolloProvider(),
  } = {}) => {
    wrapper = shallowMountExtended(SoftwareFactoryContent, {
      apolloProvider,
      propsData: { workItem },
    });
  };

  const findWorkPlan = () => wrapper.findComponent(SoftwareFactoryWorkPlan);
  const findError = () => wrapper.findComponent(GlAlert);
  const sessionIdsByStage = () =>
    Object.fromEntries(
      Object.entries(findWorkPlan().props('sessionsByStage')).map(([stage, sessions]) => [
        stage,
        sessions.map(({ id }) => id),
      ]),
    );

  beforeEach(() => {
    workItemSessionsHandler = jest.fn().mockResolvedValue(
      buildWorkItemSessionsQueryResponse({
        workItemId: WORK_ITEM_ID,
        nodes: [workplanSession, developerSession],
      }),
    );
    developmentHandler = jest.fn().mockResolvedValue(closingMergeRequestsResponse());
    mergeRequestSessionsHandler = jest
      .fn()
      .mockImplementation((variables) =>
        Promise.resolve(
          mergeRequestSessionsResponse(
            variables,
            variables.iid === openMergeRequest.iid
              ? [developerSession, fixPipelineSession, codeReviewSession]
              : [],
          ),
        ),
      );
  });

  it('passes the stages for the work item status', () => {
    createComponent();

    expect(
      findWorkPlan()
        .props('stages')
        .map(({ key, status }) => [key, status]),
    ).toEqual([
      ['triage', 'done'],
      ['plan', 'done'],
      ['build', 'active'],
      ['verify', 'pending'],
      ['review', 'pending'],
      ['ship', 'pending'],
    ]);
  });

  describe('when the work item has no status', () => {
    beforeEach(() => {
      createComponent({ workItem: buildWorkItem({ status: null }) });
    });

    it('shows every stage as not started', () => {
      expect(
        findWorkPlan()
          .props('stages')
          .map(({ status }) => status),
      ).toEqual(['pending', 'pending', 'pending', 'pending', 'pending', 'pending']);
    });
  });

  it.each([true, false])('passes whether the work item has child items: %s', (hasChildren) => {
    createComponent({ workItem: buildWorkItem({ hasChildren }) });

    expect(findWorkPlan().props('hasChildItems')).toBe(hasChildren);
  });

  describe('when the work item has child items', () => {
    beforeEach(async () => {
      createComponent({ workItem: buildWorkItem({ hasChildren: true }) });
      await waitForPromises();
    });

    it('loads the sessions of the work item but not its merge requests', () => {
      expect(workItemSessionsHandler).toHaveBeenCalled();
      expect(developmentHandler).not.toHaveBeenCalled();
      expect(mergeRequestSessionsHandler).not.toHaveBeenCalled();
    });
  });

  describe('when the work item is closed', () => {
    beforeEach(() => {
      createComponent({ workItem: buildWorkItem({ state: 'CLOSED', status: { name: 'Done' } }) });
    });

    it('marks every stage as done', () => {
      expect(
        findWorkPlan()
          .props('stages')
          .map(({ key, status }) => [key, status]),
      ).toEqual([
        ['triage', 'done'],
        ['plan', 'done'],
        ['build', 'done'],
        ['verify', 'done'],
        ['review', 'done'],
        ['ship', 'done'],
      ]);
    });

    it('checks off closing the work item', () => {
      const shipStage = findWorkPlan()
        .props('stages')
        .find(({ key }) => key === 'ship');

      expect(shipStage.steps.find(({ key }) => key === 'close_work_item').done).toBe(true);
    });
  });

  describe.each`
    description             | props                                                                | stageKey    | stepKey             | done
    ${'it has a workplan'}  | ${{ hasWorkplan: true }}                                             | ${'plan'}   | ${'write_plan'}     | ${true}
    ${'it has no workplan'} | ${{ hasWorkplan: false }}                                            | ${'plan'}   | ${'write_plan'}     | ${false}
    ${'it has labels'}      | ${{ labels: [{ id: 'gid://gitlab/ProjectLabel/1', title: 'bug' }] }} | ${'triage'} | ${'confirm_labels'} | ${true}
    ${'it has no labels'}   | ${{ labels: [] }}                                                    | ${'triage'} | ${'confirm_labels'} | ${false}
  `('when the work item $description', ({ props, stageKey, stepKey, done }) => {
    beforeEach(() => {
      createComponent({ workItem: buildWorkItem(props) });
    });

    it(`marks the ${stepKey} step as done: ${done}`, () => {
      const stage = findWorkPlan()
        .props('stages')
        .find(({ key }) => key === stageKey);

      expect(Boolean(stage.steps.find(({ key }) => key === stepKey).done)).toBe(done);
    });
  });

  it('moves the current stage with the work item status', async () => {
    createComponent({ workItem: buildWorkItem({ status: { name: 'Start' } }) });

    await wrapper.setProps({ workItem: buildWorkItem({ status: { name: 'In review' } }) });

    const statuses = findWorkPlan()
      .props('stages')
      .map(({ key, status }) => [key, status]);
    expect(statuses).toEqual([
      ['triage', 'done'],
      ['plan', 'done'],
      ['build', 'done'],
      ['verify', 'done'],
      ['review', 'active'],
      ['ship', 'pending'],
    ]);
  });

  describe('when everything loads', () => {
    const findCreateMergeRequestStep = () =>
      findWorkPlan()
        .props('stages')
        .find(({ key }) => key === 'build')
        .steps.find(({ key }) => key === 'create_mr');

    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    describe('when every merge request has reviewers and approval, is ready, and has a green pipeline', () => {
      it('checks off assigning reviewers and getting approval', () => {
        const reviewStage = findWorkPlan()
          .props('stages')
          .find(({ key }) => key === 'review');

        expect(reviewStage.steps.map(({ key, done }) => [key, done])).toEqual([
          ['assign_reviewers', true],
          ['get_approval', true],
        ]);
      });

      it('checks off marking the merge request as ready', () => {
        const buildStage = findWorkPlan()
          .props('stages')
          .find(({ key }) => key === 'build');

        expect(buildStage.steps.find(({ key }) => key === 'mark_ready').done).toBe(true);
      });

      it('checks off the pipeline', () => {
        const verifyStage = findWorkPlan()
          .props('stages')
          .find(({ key }) => key === 'verify');

        expect(verifyStage.steps.find(({ key }) => key === 'pipeline_passes').done).toBe(true);
      });
    });

    it('checks off creating the merge request, linking the open and merged ones', () => {
      expect(findCreateMergeRequestStep()).toMatchObject({
        done: true,
        mergeRequests: [
          expect.objectContaining({ reference: '!11', webPath: openMergeRequest.webPath }),
          expect.objectContaining({ reference: '!12', webPath: mergedMergeRequest.webPath }),
        ],
      });
    });

    it('fetches the sessions of the open and merged closing merge requests only', () => {
      expect(mergeRequestSessionsHandler).toHaveBeenCalledTimes(2);
      [openMergeRequest, mergedMergeRequest].forEach((mergeRequest) => {
        expect(mergeRequestSessionsHandler).toHaveBeenCalledWith({
          projectPath: mergeRequest.project.fullPath,
          iid: mergeRequest.iid,
        });
      });
    });

    it('groups the sessions by stage, listing each once', () => {
      expect(sessionIdsByStage()).toEqual({
        triage: [],
        plan: [workplanSession.id],
        build: [developerSession.id],
        verify: [fixPipelineSession.id],
        review: [codeReviewSession.id],
        ship: [],
      });
    });

    it('shows no error', () => {
      expect(findError().exists()).toBe(false);
    });
  });

  describe('when the work item has no closing merge requests', () => {
    beforeEach(async () => {
      developmentHandler.mockResolvedValue(closingMergeRequestsResponse([]));
      createComponent();
      await waitForPromises();
    });

    it('leaves creating the merge request unchecked', () => {
      const buildStage = findWorkPlan()
        .props('stages')
        .find(({ key }) => key === 'build');

      expect(buildStage.steps.find(({ key }) => key === 'create_mr').done).toBeUndefined();
    });

    it('groups only the work item sessions', () => {
      expect(mergeRequestSessionsHandler).not.toHaveBeenCalled();
      expect(sessionIdsByStage()).toMatchObject({
        plan: [workplanSession.id],
        build: [developerSession.id],
        verify: [],
        review: [],
      });
    });
  });

  describe('when Triage is the current stage', () => {
    const startWorkItem = (props) => buildWorkItem({ status: { name: 'Start' }, ...props });
    const stageStatuses = () =>
      findWorkPlan()
        .props('stages')
        .slice(0, 3)
        .map(({ key, status, statusText }) => [key, status, statusText]);

    describe('when the work item has no workplan', () => {
      beforeEach(async () => {
        createComponent({ workItem: startWorkItem() });
        await waitForPromises();
      });

      it('keeps the stopped Generate Workplan session under Triage', () => {
        expect(sessionIdsByStage()).toMatchObject({
          triage: [workplanSession.id],
          plan: [],
        });
      });
    });

    describe('when the work item has a workplan', () => {
      const mountWithSessions = async (nodes) => {
        workItemSessionsHandler.mockResolvedValue(
          buildWorkItemSessionsQueryResponse({ workItemId: WORK_ITEM_ID, nodes }),
        );
        createComponent({ workItem: startWorkItem({ hasWorkplan: true }) });
        await waitForPromises();
      };

      describe('when its Generate Workplan session has stopped', () => {
        beforeEach(async () => {
          await mountWithSessions([workplanSession]);
        });

        it('marks Triage as done and makes Plan the current stage', () => {
          expect(stageStatuses()).toEqual([
            ['triage', 'done', null],
            ['plan', 'active', undefined],
            ['build', 'pending', undefined],
          ]);
        });

        it('lists the Generate Workplan session under Plan', () => {
          expect(sessionIdsByStage()).toMatchObject({
            triage: [],
            plan: [workplanSession.id],
          });
        });
      });

      describe('when a Generate Workplan session is running', () => {
        beforeEach(async () => {
          await mountWithSessions([{ ...workplanSession, status: 'RUNNING' }]);
        });

        it('keeps Triage as the current stage', () => {
          expect(stageStatuses()).toEqual([
            ['triage', 'active', 'Start'],
            ['plan', 'pending', undefined],
            ['build', 'pending', undefined],
          ]);
        });
      });

      describe('when another session is running', () => {
        beforeEach(async () => {
          await mountWithSessions([
            workplanSession,
            buildSession({
              id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/99',
              workflowDefinition: 'developer/v1',
              status: 'RUNNING',
            }),
          ]);
        });

        it('still makes Plan the current stage', () => {
          expect(stageStatuses()).toEqual([
            ['triage', 'done', null],
            ['plan', 'active', undefined],
            ['build', 'pending', undefined],
          ]);
        });
      });
    });
  });

  describe('when the sessions of a merge request fail to load', () => {
    beforeEach(async () => {
      mergeRequestSessionsHandler.mockRejectedValue(new Error('Request failed'));
      createComponent();
      await waitForPromises();
    });

    it('still groups the work item sessions and shows the error', () => {
      expect(findError().exists()).toBe(true);
      expect(sessionIdsByStage().plan).toEqual([workplanSession.id]);
      expect(Sentry.captureException).toHaveBeenCalled();
    });
  });

  describe('when the cache already holds the count of closing merge requests', () => {
    const countQuery = gql`
      query closingMergeRequestsCount($id: WorkItemID!) {
        workItem(id: $id) {
          id
          features {
            development {
              type
              closingMergeRequests {
                count
              }
            }
          }
        }
      }
    `;
    let apolloProvider;

    const readCount = () =>
      apolloProvider.defaultClient.cache.readQuery({
        query: countQuery,
        variables: { id: WORK_ITEM_ID },
      })?.workItem.features.development.closingMergeRequests.count;

    beforeEach(async () => {
      apolloProvider = createApolloProvider();
      apolloProvider.defaultClient.cache.writeQuery({
        query: countQuery,
        variables: { id: WORK_ITEM_ID },
        data: {
          workItem: {
            __typename: 'WorkItem',
            id: WORK_ITEM_ID,
            features: {
              __typename: 'WorkItemFeatures',
              development: {
                __typename: 'WorkItemWidgetDevelopment',
                type: 'DEVELOPMENT',
                closingMergeRequests: {
                  __typename: 'WorkItemClosingMergeRequestConnection',
                  count: closingMergeRequests.length,
                },
              },
            },
          },
        },
      });
      createComponent({ apolloProvider });
      await waitForPromises();
    });

    it('keeps the count after loading the closing merge requests', () => {
      expect(developmentHandler).toHaveBeenCalled();
      expect(readCount()).toBe(closingMergeRequests.length);
    });
  });

  describe('when the closing merge requests change while their sessions load', () => {
    const laterMergeRequest = buildMergeRequest({ iid: '14' });
    let resolveSessions;

    beforeEach(async () => {
      resolveSessions = {};
      mergeRequestSessionsHandler = jest.fn().mockImplementation(
        (variables) =>
          new Promise((resolve) => {
            const nodes =
              variables.iid === laterMergeRequest.iid ? [codeReviewSession] : [fixPipelineSession];
            resolveSessions[variables.iid] = () =>
              resolve(mergeRequestSessionsResponse(variables, nodes));
          }),
      );
      developmentHandler = jest
        .fn()
        .mockResolvedValue(closingMergeRequestsResponse([openMergeRequest]));
      const apolloProvider = createApolloProvider();
      createComponent({ apolloProvider });
      await waitForPromises();

      apolloProvider.defaultClient.cache.writeQuery({
        query: workItemClosingMergeRequestsQuery,
        variables: { id: WORK_ITEM_ID },
        data: closingMergeRequestsResponse([laterMergeRequest]).data,
      });
      jest.runOnlyPendingTimers();
      await waitForPromises();

      resolveSessions[laterMergeRequest.iid]();
      await waitForPromises();
      resolveSessions[openMergeRequest.iid]();
      await waitForPromises();
    });

    it('keeps the sessions of the newer merge requests', () => {
      expect(mergeRequestSessionsHandler).toHaveBeenCalledTimes(2);
      expect(sessionIdsByStage()).toMatchObject({ verify: [], review: [codeReviewSession.id] });
    });
  });

  describe('when the user cannot see one of the closing merge requests', () => {
    beforeEach(async () => {
      const response = closingMergeRequestsResponse([openMergeRequest]);
      response.data.workItem.features.development.closingMergeRequests.nodes.push({
        __typename: 'WorkItemClosingMergeRequest',
        id: 'gid://gitlab/MergeRequestsClosingIssues/99',
        mergeRequest: null,
      });
      developmentHandler = jest.fn().mockResolvedValue(response);
      createComponent();
      await waitForPromises();
    });

    it('links only the merge requests the user can see, without an error', () => {
      const buildStage = findWorkPlan()
        .props('stages')
        .find(({ key }) => key === 'build');

      expect(
        buildStage.steps
          .find(({ key }) => key === 'create_mr')
          .mergeRequests.map(({ reference }) => reference),
      ).toEqual([openMergeRequest.reference]);
      expect(findError().exists()).toBe(false);
    });
  });

  describe('when the closing merge requests fail to load', () => {
    beforeEach(async () => {
      developmentHandler.mockRejectedValue(new Error('Request failed'));
      createComponent();
      await waitForPromises();
    });

    it('still groups the work item sessions and shows the error', () => {
      expect(findError().exists()).toBe(true);
      expect(sessionIdsByStage().plan).toEqual([workplanSession.id]);
      expect(Sentry.captureException).toHaveBeenCalled();
    });
  });

  describe('when the work item sessions fail to load', () => {
    beforeEach(async () => {
      workItemSessionsHandler.mockRejectedValue(new Error('Request failed'));
      createComponent();
      await waitForPromises();
    });

    it('shows the error', () => {
      expect(findError().text()).toBe('Failed to load agent sessions for this work item.');
      expect(Sentry.captureException).toHaveBeenCalled();
    });
  });
});
