import {
  getDefaultStateType,
  getStatuses,
  sortStatuses,
  getSortValueEE,
  getSortedWorkItems,
  isWorkplanEnabled,
  canCheckWorkplanCredits,
  getWorkplanBillingConfig,
  getWorkplanFlowState,
  getWorkplanCreditsProblem,
  workplanGenerationDisabledReason,
  workItemRoadmapPath,
} from 'ee/work_items/utils';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';
import { STATUS_CATEGORY_VALUE_MAP, HEALTH_STATUS_VALUE_MAP } from 'ee/work_items/constants';
import {
  HEALTH_STATUS_ASC,
  HEALTH_STATUS_DESC,
  BLOCKING_ISSUES_ASC,
  BLOCKING_ISSUES_DESC,
  STATUS_ASC,
  STATUS_DESC,
  WEIGHT_ASC,
  WEIGHT_DESC,
  CREATED_ASC,
} from '~/work_items/list/constants';
import { getSortValue as getSortValueCE } from '~/work_items/utils';
import { namespaceWorkItemTypesQueryResponse } from 'jest/work_items/mock_data';

jest.mock('ee/ai/utils/chat_panel_config');

describe('isWorkplanEnabled', () => {
  it.each`
    description                                          | workItem                                                     | expected
    ${'workItem is undefined'}                           | ${undefined}                                                 | ${false}
    ${'no agent plan widget or feature'}                 | ${{ features: {} }}                                          | ${false}
    ${'features.agentPlan without aiPlanningEnabled'}    | ${{ features: { agentPlan: {} } }}                           | ${false}
    ${'features.agentPlan with aiPlanningEnabled false'} | ${{ features: { agentPlan: { aiPlanningEnabled: false } } }} | ${false}
    ${'features.agentPlan with aiPlanningEnabled true'}  | ${{ features: { agentPlan: { aiPlanningEnabled: true } } }}  | ${true}
  `('returns $expected when $description', ({ workItem, expected }) => {
    expect(isWorkplanEnabled(workItem)).toBe(expected);
  });
});

describe('getDefaultStateType', () => {
  const mockLifecycle = {
    defaultClosedStatus: { id: 'closed-id' },
    defaultDuplicateStatus: { id: 'duplicate-id' },
    defaultOpenStatus: { id: 'open-id' },
  };

  it('returns DEFAULT_STATE_CLOSED if status matches defaultClosedStatus', () => {
    const status = { id: 'closed-id' };
    expect(getDefaultStateType(mockLifecycle, status)).toBe('closed');
  });

  it('returns DEFAULT_STATE_DUPLICATE if status matches defaultDuplicateStatus', () => {
    const status = { id: 'duplicate-id' };
    expect(getDefaultStateType(mockLifecycle, status)).toBe('duplicate');
  });

  it('returns DEFAULT_STATE_OPEN if status matches defaultOpenStatus', () => {
    const status = { id: 'open-id' };
    expect(getDefaultStateType(mockLifecycle, status)).toBe('open');
  });

  it('returns null if status does not match any default status', () => {
    const status = { id: 'some-other-id' };
    expect(getDefaultStateType(mockLifecycle, status)).toBeNull();
  });
});

describe('sortStatuses', () => {
  it('sorts, and deduplicates statuses', () => {
    const statuses = [
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1',
        category: 'to_do',
        name: 'To do',
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/2',
        category: 'in_progress',
        name: 'In progress',
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/3',
        category: 'done',
        name: 'Done',
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/4',
        category: 'canceled',
        name: "Won't do",
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/5',
        category: 'canceled',
        name: 'Duplicate',
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/1',
        category: 'to_do',
        name: 'To do',
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/7',
        category: 'in_progress',
        name: 'In dev',
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/8',
        category: 'in_progress',
        name: 'In review',
      },
      {
        id: 'gid://gitlab/WorkItems::Statuses::SystemDefined::Status/9',
        category: 'done',
        name: 'Complete',
      },
    ];

    expect(sortStatuses(statuses)).toEqual([
      expect.objectContaining({ name: 'To do' }),
      expect.objectContaining({ name: 'In progress' }),
      expect.objectContaining({ name: 'In dev' }),
      expect.objectContaining({ name: 'In review' }),
      expect.objectContaining({ name: 'Done' }),
      expect.objectContaining({ name: 'Complete' }),
      expect.objectContaining({ name: "Won't do" }),
      expect.objectContaining({ name: 'Duplicate' }),
    ]);
  });
});

describe('getStatuses', () => {
  it('merges, sorts, and deduplicates statuses', () => {
    expect(
      getStatuses(namespaceWorkItemTypesQueryResponse.data.namespace.workItemTypes.nodes),
    ).toEqual([
      expect.objectContaining({ name: 'To do' }),
      expect.objectContaining({ name: 'In progress' }),
      expect.objectContaining({ name: 'In dev' }),
      expect.objectContaining({ name: 'In review' }),
      expect.objectContaining({ name: 'Done' }),
      expect.objectContaining({ name: 'Complete' }),
      expect.objectContaining({ name: "Won't do" }),
      expect.objectContaining({ name: 'Duplicate' }),
    ]);
  });

  describe('ordering within a category', () => {
    const workItemType = (allowedStatuses) => ({
      widgetDefinitions: [{ type: 'STATUS', allowedStatuses }],
    });
    const inDev = { id: '4', category: 'in_progress', name: 'In dev' };
    const inReview = { id: '3', category: 'in_progress', name: 'In review' };

    it('follows the lifecycle order', () => {
      expect(getStatuses([workItemType([inDev, inReview])])).toEqual([inDev, inReview]);
    });

    it('ranks a status shared by several lifecycles by its first appearance', () => {
      expect(
        getStatuses([workItemType([inReview, inDev]), workItemType([inDev, inReview])]),
      ).toEqual([inReview, inDev]);
    });
  });
});

describe('getSortValueEE', () => {
  it.each`
    sortKey                 | item                                                                 | expectedValue
    ${WEIGHT_ASC}           | ${{ features: { weight: { weight: 5 } } }}                           | ${5}
    ${WEIGHT_DESC}          | ${{ features: { weight: { weight: 5 } } }}                           | ${5}
    ${STATUS_ASC}           | ${{ features: { status: { status: { category: 'in_progress' } } } }} | ${STATUS_CATEGORY_VALUE_MAP.in_progress}
    ${STATUS_DESC}          | ${{ features: { status: { status: { category: 'in_progress' } } } }} | ${STATUS_CATEGORY_VALUE_MAP.in_progress}
    ${HEALTH_STATUS_ASC}    | ${{ features: { healthStatus: { healthStatus: 'onTrack' } } }}       | ${HEALTH_STATUS_VALUE_MAP.onTrack}
    ${HEALTH_STATUS_DESC}   | ${{ features: { healthStatus: { healthStatus: 'onTrack' } } }}       | ${HEALTH_STATUS_VALUE_MAP.onTrack}
    ${BLOCKING_ISSUES_ASC}  | ${{ features: { linkedItems: { blockingCount: 3 } } }}               | ${3}
    ${BLOCKING_ISSUES_DESC} | ${{ features: { linkedItems: { blockingCount: 3 } } }}               | ${3}
  `('returns expected value for $sortKey', ({ sortKey, item, expectedValue }) => {
    expect(getSortValueEE(item, sortKey)).toBe(expectedValue);
  });

  it.each`
    sortKey                | item                                        | description
    ${WEIGHT_ASC}          | ${{ features: {} }}                         | ${'weight widget is missing'}
    ${STATUS_ASC}          | ${{ features: {} }}                         | ${'status widget is missing'}
    ${STATUS_ASC}          | ${{ features: { status: { status: {} } } }} | ${'status category is missing'}
    ${HEALTH_STATUS_ASC}   | ${{ features: {} }}                         | ${'health status widget is missing'}
    ${HEALTH_STATUS_ASC}   | ${{ features: { healthStatus: {} } }}       | ${'health status value is missing'}
    ${BLOCKING_ISSUES_ASC} | ${{ features: {} }}                         | ${'linked items widget is missing'}
  `('returns null when $description', ({ sortKey, item }) => {
    expect(getSortValueEE(item, sortKey)).toBeNull();
  });

  it('falls back to CE getSortValue for unsupported sort keys', () => {
    const item = { createdAt: '2024-01-01T00:00:00Z' };

    expect(getSortValueEE(item, CREATED_ASC)).toEqual(getSortValueCE(item, CREATED_ASC));
  });
});

describe('getSortedWorkItems (EE)', () => {
  it('sorts work items by weight ascending and keeps nulls last', () => {
    const items = [
      { id: 1, features: { weight: { weight: null } } },
      { id: 2, features: { weight: { weight: 5 } } },
      { id: 3, features: { weight: { weight: 1 } } },
      { id: 4, features: {} },
    ];

    const sorted = getSortedWorkItems(items, WEIGHT_ASC);

    expect(sorted.map(({ id }) => id)).toEqual([3, 2, 1, 4]);
  });
});

describe('workplanGenerationDisabledReason', () => {
  it.each`
    description                        | available | expected
    ${'availability is unknown'}       | ${null}   | ${''}
    ${'the project is configured'}     | ${true}   | ${''}
    ${'the project is not configured'} | ${false}  | ${"Workplan generation isn't turned on for this project."}
  `('returns "$expected" when $description', ({ available, expected }) => {
    expect(workplanGenerationDisabledReason(available)).toBe(expected);
  });
});

describe('getWorkplanCreditsProblem', () => {
  it.each`
    description                     | credits                                                                                         | expected
    ${'the check has not resolved'} | ${null}                                                                                         | ${null}
    ${'credits are available'}      | ${{ gitlabCreditsAvailable: true, gitlabCreditsUnavailableReason: null }}                       | ${null}
    ${'credits are exhausted'}      | ${{ gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: null }}                      | ${'exhausted'}
    ${'no namespace can be billed'} | ${{ gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: 'NAMESPACE_MISSING' }}       | ${'exhausted'}
    ${'usage billing is forbidden'} | ${{ gitlabCreditsAvailable: false, gitlabCreditsUnavailableReason: 'USAGE_BILLING_FORBIDDEN' }} | ${'billing_forbidden'}
  `('returns $expected when $description', ({ credits, expected }) => {
    expect(getWorkplanCreditsProblem(credits)).toBe(expected);
  });
});

describe('getWorkplanBillingConfig', () => {
  it('reads billing data from the Duo panel config', () => {
    getChatPanelConfig.mockReturnValue({
      defaultProps: {
        isTrial: true,
        isFreeAddonCreditsUser: false,
        canBuyAddon: true,
        purchaseCreditsPath: '/purchase',
        chatTitle: 'ignored',
      },
    });

    expect(getWorkplanBillingConfig()).toEqual({
      isTrial: true,
      isFreeAddonCreditsUser: false,
      canBuyAddon: true,
      purchaseCreditsPath: '/purchase',
    });
  });

  it('falls back to no billing data when the Duo panel is not on the page', () => {
    getChatPanelConfig.mockReturnValue(null);

    expect(getWorkplanBillingConfig()).toEqual({
      isTrial: false,
      isFreeAddonCreditsUser: false,
      canBuyAddon: false,
      purchaseCreditsPath: '',
    });
  });
});

describe('getWorkplanFlowState', () => {
  const project = {
    duoFeaturesEnabled: true,
    namespace: { id: 'gid://gitlab/Group/1' },
    duoWorkflowStatusCheck: {
      remoteFlowsEnabled: true,
      foundationalFlowsEnabled: true,
      enabledFoundationalFlows: ['workplan/v1'],
    },
  };
  const buildWorkItem = (generateWorkItemAgentPlan) => ({
    userPermissions: { generateWorkItemAgentPlan },
  });

  it.each`
    description                                      | data                                                 | expected
    ${'the user can generate a workplan'}            | ${{ project, workItem: buildWorkItem(true) }}        | ${{ available: true, canStart: true }}
    ${'the user cannot generate a workplan'}         | ${{ project, workItem: buildWorkItem(false) }}       | ${{ available: true, canStart: false }}
    ${'the permission is not returned'}              | ${{ project, workItem: buildWorkItem(null) }}        | ${{ available: true, canStart: true }}
    ${'the work item has no project, as on a group'} | ${{ project: null, workItem: buildWorkItem(false) }} | ${{ available: false, canStart: true }}
  `('when $description, returns $expected', ({ data, expected }) => {
    expect(getWorkplanFlowState(data)).toMatchObject(expected);
  });
});

describe('canCheckWorkplanCredits', () => {
  const flow = { available: true, canStart: true, namespaceId: 'gid://gitlab/Group/1' };

  it.each`
    description                        | workplanFlow                      | expected
    ${'the flow is not loaded'}        | ${null}                           | ${false}
    ${'the project is not configured'} | ${{ ...flow, available: false }}  | ${false}
    ${'the user cannot start a flow'}  | ${{ ...flow, canStart: false }}   | ${false}
    ${'there is no namespace'}         | ${{ ...flow, namespaceId: null }} | ${false}
    ${'a flow can start'}              | ${flow}                           | ${true}
  `('returns $expected when $description', ({ workplanFlow, expected }) => {
    expect(canCheckWorkplanCredits(workplanFlow)).toBe(expected);
  });
});

describe('workItemRoadmapPath', () => {
  it('constructs a path to the roadmap page', () => {
    expect(workItemRoadmapPath('project/group', '2')).toBe(
      '/groups/project/group/-/roadmap?epic_iid=2&layout=MONTHS&timeframe_range_type=CURRENT_YEAR',
    );
  });
});
