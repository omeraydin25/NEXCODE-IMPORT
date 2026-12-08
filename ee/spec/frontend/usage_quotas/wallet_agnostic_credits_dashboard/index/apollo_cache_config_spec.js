import { createCache } from '~/lib/graphql';
import { usageBillingCacheConfig } from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/apollo_cache_config';
import overviewQuery from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/graphql/get_subscription_credits_usage_overview.query.graphql';
import nonBillableQuery from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/graphql/get_subscription_non_billable_usage.query.graphql';

describe('usageBillingCacheConfig', () => {
  const baseVariables = {
    namespacePath: 'group/sub',
    startDate: '2026-01-01',
    endDate: '2026-01-31',
    flowTypes: [],
    usersListFirst: null,
    usersListLast: null,
    usersListAfter: null,
    usersListBefore: null,
    usersListSort: null,
  };

  const overviewData = {
    subscriptionUsage: {
      __typename: 'GitlabSubscriptionUsage',
      enabled: true,
      isOutdatedClient: false,
      startDate: '2026-01-01',
      endDate: '2026-01-31',
      creditsUsed: 42,
      dailyUsage: [
        { __typename: 'GitlabSubscriptionDailyUsage', creditsUsed: 7, date: '2026-01-01' },
      ],
      usersUsage: {
        __typename: 'GitlabSubscriptionUsageUsersUsage',
        totalActiveUsers: 1,
        users: {
          __typename: 'GitlabSubscriptionUsageUserConnection',
          nodes: [
            {
              __typename: 'GitlabSubscriptionUsageUser',
              id: 'gid://gitlab/User/1',
              name: 'Alice',
              username: 'alice',
              avatarUrl: '/alice.png',
              entityType: 'USER',
              usage: {
                __typename: 'GitlabSubscriptionUsageUserUsage',
                totalCreditsUsed: 42,
                nonBillableCreditsUsed: 3,
              },
              blockedStatus: { __typename: 'GitlabSubscriptionUsageBlockedStatus', blocked: false },
            },
          ],
          pageInfo: {
            __typename: 'PageInfo',
            hasNextPage: false,
            hasPreviousPage: false,
            startCursor: null,
            endCursor: null,
          },
        },
      },
      products: [
        {
          __typename: 'GitlabSubscriptionUsageProduct',
          id: 'gid://gitlab/Product/1',
          title: 'Duo',
          creditsUsed: 42,
          flowTypes: [
            {
              __typename: 'GitlabSubscriptionUsageProductFlowType',
              id: 'gid://gitlab/FlowType/1',
              title: 'Chat',
            },
          ],
        },
      ],
    },
  };

  const nonBillableData = {
    subscriptionUsage: {
      __typename: 'GitlabSubscriptionUsage',
      nonBillableUsage: [
        {
          __typename: 'GitlabSubscriptionUsageNonBillableUsage',
          productId: 'gid://gitlab/Product/1',
          skipReason: 'TRIAL',
          totalCreditsUsed: 3,
          dailyUsage: [
            { __typename: 'GitlabSubscriptionDailyUsage', creditsUsed: 3, date: '2026-01-01' },
          ],
        },
      ],
    },
  };

  it('merges the overview and non-billable results that share one subscriptionUsage field', () => {
    const cache = createCache(usageBillingCacheConfig);

    cache.writeQuery({ query: overviewQuery, variables: baseVariables, data: overviewData });
    cache.writeQuery({ query: nonBillableQuery, variables: baseVariables, data: nonBillableData });

    // Both queries select subscriptionUsage with the same args, so they normalize to one
    // store entry. Without merge:true the second write replaces the first and the overview
    // fields are lost; with it, both reads keep their data.
    const overviewRead = cache.readQuery({ query: overviewQuery, variables: baseVariables });
    const nonBillableRead = cache.readQuery({ query: nonBillableQuery, variables: baseVariables });

    expect(overviewRead).toEqual(overviewData);
    expect(nonBillableRead).toEqual(nonBillableData);
  });

  it('keeps the existing data when an incoming write resolves subscriptionUsage to null', () => {
    const cache = createCache(usageBillingCacheConfig);

    cache.writeQuery({ query: overviewQuery, variables: baseVariables, data: overviewData });
    cache.writeQuery({
      query: nonBillableQuery,
      variables: baseVariables,
      data: { subscriptionUsage: null },
    });

    const overviewRead = cache.readQuery({ query: overviewQuery, variables: baseVariables });

    expect(overviewRead).toEqual(overviewData);
  });
});
