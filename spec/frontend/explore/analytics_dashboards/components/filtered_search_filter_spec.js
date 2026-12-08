import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import MockAdapter from 'axios-mock-adapter';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import FilteredSearchFilter from '~/explore/analytics_dashboards/components/filtered_search_filter.vue';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_INTERNAL_SERVER_ERROR, HTTP_STATUS_OK } from '~/lib/utils/http_status';
import FilteredSearchBar from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import {
  mockAssigneeToken,
  mockAuthorToken,
  mockLabelToken,
  mockMilestoneToken,
  mockFilteredSearchFilters,
  mockFilteredSearchChangePayload,
  mockGroupLabelsResponse,
  mockProjectLabelsResponse,
  mockRepositoryBranchNamesResponse,
  mockSourceBranchToken,
  mockTargetBranchToken,
} from 'jest/explore/analytics_dashboards/mock_data';
import searchLabelsQuery from '~/explore/analytics_dashboards/graphql/search_labels.query.graphql';
import searchBranchesQuery from '~/explore/analytics_dashboards/graphql/search_branches.query.graphql';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import {
  OPERATORS_IS,
  OPERATORS_IS_NOT,
  OPERATORS_IS_NOT_OR,
  TOKEN_TYPE_ASSIGNEE,
  TOKEN_TYPE_AUTHOR,
  TOKEN_TYPE_LABEL,
  TOKEN_TYPE_MILESTONE,
} from '~/vue_shared/components/filtered_search_bar/constants';
import {
  FILTERED_SEARCH_OPERATOR_IS,
  FILTERED_SEARCH_OPERATOR_IS_NOT,
  FILTERED_SEARCH_OPERATOR_IS_NOT_OR,
  FILTERED_SEARCH_SUPPORTED_TOKENS,
} from '~/explore/analytics_dashboards/components/constants';

Vue.use(VueApollo);

describe('FilteredSearchFilter', () => {
  /** @type {import('helpers/vue_test_utils_helper').ExtendedWrapper} */
  let wrapper;

  const namespaceFullPath = 'gitlab';
  const defaultProvide = {
    namespaceFullPath,
    hasScopedLabelsFeature: false,
  };

  const defaultFilteredSearchBarProps = {
    namespace: 'gitlab',
    recentSearchesStorageKey: 'analytics-dashboard',
    searchInputPlaceholder: 'Filter results',
    termsAsTokens: true,
  };

  const allTokenOptions = FILTERED_SEARCH_SUPPORTED_TOKENS.map((token) => ({
    token,
  }));

  const groupLabelsQueryHandler = jest.fn().mockResolvedValue(mockGroupLabelsResponse);
  const projectLabelsQueryHandler = jest.fn().mockResolvedValue(mockProjectLabelsResponse);
  const repoBranchesQueryHandler = jest.fn().mockResolvedValue(mockRepositoryBranchNamesResponse);

  const createWrapper = ({
    props = {},
    provide = defaultProvide,
    isProject = false,
    labelsQueryHandler = groupLabelsQueryHandler,
  } = {}) => {
    const mockApollo = createMockApollo([
      [searchLabelsQuery, labelsQueryHandler],
      [searchBranchesQuery, repoBranchesQueryHandler],
    ]);

    wrapper = shallowMountExtended(FilteredSearchFilter, {
      apolloProvider: mockApollo,
      provide: {
        isProject,
        ...provide,
      },
      propsData: {
        ...props,
      },
    });
  };

  const getTokenWithNamespaceProps = ({
    token = {},
    fullPath = namespaceFullPath,
    isProject = false,
  } = {}) => ({
    ...token,
    fullPath,
    isProject,
  });

  const findFilteredSearchBar = () => wrapper.findComponent(FilteredSearchBar);
  const findToken = (token) =>
    findFilteredSearchBar()
      .props('tokens')
      .find(({ type }) => type === token);

  describe('default', () => {
    describe.each([true, false])('isProject=%s', (isProject) => {
      it('renders filtered search bar with default tokens', () => {
        createWrapper({ isProject });

        expect(findFilteredSearchBar().props()).toMatchObject({
          ...defaultFilteredSearchBarProps,
          tokens: expect.arrayContaining([
            expect.objectContaining(
              getTokenWithNamespaceProps({ token: mockMilestoneToken, isProject }),
            ),
            expect.objectContaining(mockLabelToken),
            expect.objectContaining(
              getTokenWithNamespaceProps({ token: mockAuthorToken, isProject }),
            ),
            expect.objectContaining(
              getTokenWithNamespaceProps({ token: mockAssigneeToken, isProject }),
            ),
          ]),
        });
      });

      it('fetches and displays correct labels upon selecting label token', async () => {
        const labelsQueryHandler = isProject ? projectLabelsQueryHandler : groupLabelsQueryHandler;

        createWrapper({ isProject, labelsQueryHandler });

        findToken(TOKEN_TYPE_LABEL).fetchLabels('search');

        await waitForPromises();

        expect(labelsQueryHandler).toHaveBeenCalledWith({
          fullPath: namespaceFullPath,
          search: 'search',
          isProject,
        });
      });
    });

    it('emits `change` event with selected filters upon filtered search bar submission', async () => {
      createWrapper();

      findFilteredSearchBar().vm.$emit('on-filter', mockFilteredSearchFilters);

      await nextTick();

      expect(wrapper.emitted('change')).toEqual([[mockFilteredSearchChangePayload]]);
    });
  });

  describe('initial filter value', () => {
    const initialFilterValue = {
      [TOKEN_TYPE_AUTHOR]: [
        {
          operator: '=',
          value: 'john_smith',
        },
      ],
    };

    beforeEach(() => {
      createWrapper({ props: { initialFilterValue } });
    });

    it('passes initial filter value to filtered search bar', () => {
      expect(findFilteredSearchBar().props('initialFilterValue')).toEqual([
        { type: TOKEN_TYPE_AUTHOR, value: { data: 'john_smith', operator: '=' } },
      ]);
    });
  });

  describe('options', () => {
    it('overrides default tokens in correct order', () => {
      const mockTokenOptions = [
        { token: TOKEN_TYPE_ASSIGNEE, unique: true },
        { token: TOKEN_TYPE_MILESTONE, maxSuggestions: 10 },
      ];

      createWrapper({ props: { options: mockTokenOptions } });

      expect(findFilteredSearchBar().props('tokens')).toEqual([
        expect.objectContaining({ ...mockAssigneeToken, unique: true }),
        expect.objectContaining({ ...mockMilestoneToken, maxSuggestions: 10 }),
      ]);
    });

    it.each`
      operatorEnumValue                     | expectedOperator
      ${FILTERED_SEARCH_OPERATOR_IS}        | ${OPERATORS_IS}
      ${FILTERED_SEARCH_OPERATOR_IS_NOT}    | ${OPERATORS_IS_NOT}
      ${FILTERED_SEARCH_OPERATOR_IS_NOT_OR} | ${OPERATORS_IS_NOT_OR}
      ${undefined}                          | ${undefined}
    `(
      "sets correct operator when token option's operator value is `$operatorEnumValue`",
      ({ operatorEnumValue, expectedOperator }) => {
        const mockTokenOption = { token: TOKEN_TYPE_MILESTONE, operator: operatorEnumValue };

        createWrapper({
          props: { options: [mockTokenOption] },
        });

        expect(findFilteredSearchBar().props('tokens')).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              ...mockMilestoneToken,
              operators: expectedOperator,
            }),
          ]),
        );
      },
    );

    it.each`
      isProject | branchesFromMergeRequests | expectedTokensLength
      ${true}   | ${false}                  | ${6}
      ${false}  | ${false}                  | ${4}
      ${true}   | ${true}                   | ${6}
      ${false}  | ${true}                   | ${6}
    `(
      'passes $expectedTokensLength tokens when isProject=$isProject and branchesFromMergeRequests=$branchesFromMergeRequests',
      ({ isProject, branchesFromMergeRequests, expectedTokensLength }) => {
        createWrapper({
          props: { options: allTokenOptions, branchesFromMergeRequests },
          isProject,
        });

        expect(findFilteredSearchBar().props('tokens')).toHaveLength(expectedTokensLength);
      },
    );

    describe.each`
      branchTokenOption  | branchToken
      ${'source_branch'} | ${mockSourceBranchToken}
      ${'target_branch'} | ${mockTargetBranchToken}
    `('with `$branchTokenOption` token', ({ branchTokenOption, branchToken }) => {
      beforeEach(() => {
        createWrapper({ props: { options: [{ token: branchTokenOption }] }, isProject: true });
      });

      it('passes branch token to filtered search bar', () => {
        expect(findFilteredSearchBar().props('tokens')).toEqual(
          expect.arrayContaining([expect.objectContaining(branchToken)]),
        );
      });

      it('fetches all branches when token selected', async () => {
        findToken(branchToken.type).fetchBranches();

        await waitForPromises();

        expect(repoBranchesQueryHandler).toHaveBeenCalledWith({
          fullPath: namespaceFullPath,
          searchPattern: '*',
        });
      });

      it('searches for branch names that match the search pattern', async () => {
        findToken(branchToken.type).fetchBranches('test');

        await waitForPromises();

        expect(repoBranchesQueryHandler).toHaveBeenCalledWith({
          fullPath: namespaceFullPath,
          searchPattern: '*test*',
        });
      });
    });

    describe.each`
      branchTokenOption  | branchToken              | endpoint
      ${'source_branch'} | ${mockSourceBranchToken} | ${'/-/autocomplete/merge_request_source_branches.json'}
      ${'target_branch'} | ${mockTargetBranchToken} | ${'/-/autocomplete/merge_request_target_branches.json'}
    `(
      'with `$branchTokenOption` token and branchesFromMergeRequests',
      ({ branchTokenOption, branchToken, endpoint }) => {
        let mockAxios;

        const mockBranches = [{ title: 'main' }, { title: 'feature/Test-1' }, { title: 'test-2' }];

        const createBranchWrapper = ({ isProject = false, namespaceId = 'gid://gitlab/Group/7' }) =>
          createWrapper({
            props: { options: [{ token: branchTokenOption }], branchesFromMergeRequests: true },
            isProject,
            provide: { ...defaultProvide, namespaceId },
          });

        beforeEach(() => {
          mockAxios = new MockAdapter(axios);
          mockAxios.onGet(endpoint).reply(HTTP_STATUS_OK, mockBranches);
        });

        afterEach(() => {
          mockAxios.restore();
        });

        it('passes branch token to filtered search bar', () => {
          createBranchWrapper({});

          expect(findFilteredSearchBar().props('tokens')).toEqual(
            expect.arrayContaining([expect.objectContaining(branchToken)]),
          );
        });

        it.each`
          isProject | namespaceId                 | params
          ${false}  | ${'gid://gitlab/Group/7'}   | ${{ group_id: 7 }}
          ${true}   | ${'gid://gitlab/Project/9'} | ${{ project_id: 9 }}
          ${true}   | ${'9'}                      | ${{ project_id: 9 }}
        `(
          'fetches the merge request branches of $namespaceId',
          async ({ isProject, namespaceId, params }) => {
            createBranchWrapper({ isProject, namespaceId });

            const result = await findToken(branchToken.type).fetchBranches();

            expect(mockAxios.history.get[0].params).toEqual(params);
            expect(result).toEqual({
              data: [{ name: 'main' }, { name: 'feature/Test-1' }, { name: 'test-2' }],
            });
          },
        );

        it('only returns branches matching the search, ignoring case', async () => {
          createBranchWrapper({});

          const result = await findToken(branchToken.type).fetchBranches('TEST');

          expect(result).toEqual({ data: [{ name: 'feature/Test-1' }, { name: 'test-2' }] });
        });

        it('requests the branches once across searches', async () => {
          createBranchWrapper({});

          await findToken(branchToken.type).fetchBranches();
          const result = await findToken(branchToken.type).fetchBranches('main');

          expect(mockAxios.history.get).toHaveLength(1);
          expect(result).toEqual({ data: [{ name: 'main' }] });
        });

        it('requests the branches again after a failed request', async () => {
          mockAxios.reset();
          mockAxios.onGet(endpoint).replyOnce(HTTP_STATUS_INTERNAL_SERVER_ERROR);
          mockAxios.onGet(endpoint).reply(HTTP_STATUS_OK, mockBranches);
          createBranchWrapper({});

          await expect(findToken(branchToken.type).fetchBranches()).rejects.toThrow();
          const result = await findToken(branchToken.type).fetchBranches();

          expect(mockAxios.history.get).toHaveLength(2);
          expect(result.data).toHaveLength(mockBranches.length);
        });

        it('returns no branches without a namespace', async () => {
          createBranchWrapper({ namespaceId: null });

          const result = await findToken(branchToken.type).fetchBranches();

          expect(result).toEqual({ data: [] });
          expect(mockAxios.history.get).toHaveLength(0);
        });
      },
    );
  });
});
