import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockClient } from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import setWindowLocation from 'helpers/set_window_location_helper';
import {
  OPERATORS_IS,
  TOKEN_TYPE_APPROVER,
} from '~/vue_shared/components/filtered_search_bar/constants';
import IssuableList from '~/vue_shared/issuable/list/components/issuable_list_root.vue';
import SearchList from '~/merge_request_dashboard/components/search_list.vue';
import getMergeRequestsQuery from 'ee/merge_request_dashboard/queries/search/get_merge_requests.query.graphql';
import getMergeRequestsApprovalsQuery from 'ee/merge_request_dashboard/queries/search/get_merge_requests_approvals.query.graphql';
import getMergeRequestsCountQuery from 'ee/merge_request_dashboard/queries/search/get_merge_requests_count.query.graphql';

Vue.use(VueApollo);

const pageInfo = {
  hasNextPage: false,
  hasPreviousPage: false,
  startCursor: null,
  endCursor: null,
  __typename: 'PageInfo',
};

describe('Merge request dashboard search list (EE)', () => {
  let wrapper;
  let mergeRequestsQueryHandler;
  let approvalsQueryHandler;
  let countQueryHandler;

  const findIssuableList = () => wrapper.findComponent(IssuableList);

  function createComponent() {
    mergeRequestsQueryHandler = jest
      .fn()
      .mockResolvedValue({ data: { mergeRequests: { nodes: [], pageInfo } } });
    approvalsQueryHandler = jest.fn().mockResolvedValue({ data: { mergeRequests: { nodes: [] } } });
    countQueryHandler = jest.fn().mockResolvedValue({ data: { mergeRequests: { count: 0 } } });

    const apolloProvider = new VueApollo({
      defaultClient: createMockClient([]),
      clients: {
        searchClient: createMockClient([
          [getMergeRequestsQuery, mergeRequestsQueryHandler],
          [getMergeRequestsApprovalsQuery, approvalsQueryHandler],
          [getMergeRequestsCountQuery, countQueryHandler],
        ]),
      },
    });

    wrapper = shallowMountExtended(SearchList, {
      apolloProvider,
      provide: {
        autocompleteAwardEmojisPath: '/emojis',
        autocompleteUsersPath: '/users',
        dashboardLabelsPath: '/dashboard/labels',
        dashboardMilestonesPath: '/dashboard/milestones',
        hasScopedLabelsFeature: false,
        initialSort: '',
        isPublicVisibilityRestricted: false,
        isSignedIn: true,
      },
      mocks: { $router: { push: jest.fn() }, $route: { query: {}, fullPath: '/search' } },
    });
  }

  it('offers an Approver token with only the is operator', async () => {
    createComponent();
    await waitForPromises();

    const approverToken = findIssuableList()
      .props('searchTokens')
      .find((token) => token.type === TOKEN_TYPE_APPROVER);

    expect(approverToken.operators).toEqual(OPERATORS_IS);
  });

  describe.each`
    scenario                   | search                                                    | approver
    ${'the approver param'}    | ${'?approver[]=root'}                                     | ${'root'}
    ${'the legacy HAML param'} | ${'?approver_usernames[]=root&approver_usernames[]=jane'} | ${['root', 'jane']}
  `('with only $scenario', ({ search, approver }) => {
    beforeEach(async () => {
      setWindowLocation(search);
      createComponent();
      await waitForPromises();
    });

    it('filters the list, approvals and count by approver', () => {
      const expected = expect.objectContaining({ approver });

      expect(mergeRequestsQueryHandler).toHaveBeenCalledWith(expected);
      expect(approvalsQueryHandler).toHaveBeenCalledWith(expected);
      expect(countQueryHandler).toHaveBeenCalledWith(expected);
    });
  });
});
