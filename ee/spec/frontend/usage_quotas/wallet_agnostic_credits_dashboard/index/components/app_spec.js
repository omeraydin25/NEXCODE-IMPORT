import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlButton, GlLink, GlSprintf, GlTab } from '@gitlab/ui';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import GitlabCreditsDashboardApp from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/components/app.vue';
import CreditsConsumptionChart from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/components/credits_consumption_chart.vue';
import DateRangeFilter from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/shared/components/date_range_filter.vue';
import subscriptionCreditsUsageQuery from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/graphql/get_subscription_credits_usage_overview.query.graphql';
import subscriptionNonBillableUsageQuery from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/graphql/get_subscription_non_billable_usage.query.graphql';
import {
  THIS_MONTH,
  LAST_MONTH,
  LAST_7_DAYS,
  LAST_30_DAYS,
  CUSTOM,
  TODAY,
} from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/shared/components/constants';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import setWindowLocation from 'helpers/set_window_location_helper';
import { TEST_HOST } from 'helpers/test_constants';
import { updateHistory } from '~/lib/utils/url_utility';
import createMockApollo from 'helpers/mock_apollo_helper';
import { logError } from '~/lib/logger';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import UsageCards from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/components/usage_cards.vue';
import ProductsDropdownFilter from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/components/products_dropdown_filter.vue';
import ProductsList from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/components/products_list.vue';
import UsersList from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/index/components/users_list.vue';
import {
  mockSubscriptionCreditsUsageData,
  mockSubscriptionNonBillableUsageData,
} from '../../mock_data';

const DATE_RANGE_OPTIONS = [THIS_MONTH, LAST_MONTH, LAST_7_DAYS, LAST_30_DAYS, CUSTOM];

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  updateHistory: jest.fn(),
}));
jest.mock('~/lib/logger');
jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

describe('GitlabCreditsDashboardApp', () => {
  /** @type {import('helpers/vue_test_utils_helper').ExtendedWrapper} */
  let wrapper;

  /** @type { jest.Mock} */
  let subscriptionCreditsUsageHandler;

  /** @type { jest.Mock} */
  let subscriptionNonBillableUsageHandler;

  const createComponent = ({ provide = {}, handler } = {}) => {
    const requestHandler = handler || subscriptionCreditsUsageHandler;

    const apolloProvider = createMockApollo([
      [subscriptionCreditsUsageQuery, requestHandler],
      [subscriptionNonBillableUsageQuery, subscriptionNonBillableUsageHandler],
    ]);

    wrapper = shallowMountExtended(GitlabCreditsDashboardApp, {
      apolloProvider,
      provide: {
        userUsagePath: '/test-group/-/usage_quotas/usage_billing/users/__USERNAME__',
        ...provide,
      },
      stubs: {
        GlSprintf,
      },
    });
  };

  const findErrorAlert = () => wrapper.findByTestId('error-alert');
  const findOutdatedClientAlert = () => wrapper.findByTestId('outdated-client-alert');
  const findUsageBillingDisabledAlert = () =>
    wrapper.findComponentByTestId('usage-billing-disabled-alert');
  const findUsageScopeAlert = () => wrapper.findByTestId('usage-scope-copy');
  const findLoadingIndicator = () => wrapper.findByTestId('skeleton-loaders');
  const findTabs = () => wrapper.findAllComponents(GlTab);
  const findProductsList = () => wrapper.findComponent(ProductsList);
  const findProductCredits = () =>
    Object.fromEntries(
      findProductsList()
        .props('products')
        .map(({ id, creditsUsedTotal }) => [id, creditsUsedTotal]),
    );
  const findUsersList = () => wrapper.findComponent(UsersList);
  const findCreditsConsumptionChart = () => wrapper.findComponent(CreditsConsumptionChart);
  const findDateRangeFilter = () => wrapper.findComponent(DateRangeFilter);
  const findProductsDropdownFilter = () => wrapper.findComponent(ProductsDropdownFilter);
  const findUserDataDisabledMessage = () => wrapper.findByTestId('user-data-disabled-message');
  const findCreditCapsButton = () => wrapper.findComponent(PageHeading).findComponent(GlButton);

  const billableProducts = mockSubscriptionCreditsUsageData.data.subscriptionUsage.products;
  const billableProductCredits = Object.fromEntries(
    billableProducts.map(({ id, creditsUsed }) => [id, creditsUsed]),
  );

  // The default range is THIS_MONTH, which ends in the future, so the daily
  // average divides by the days elapsed so far.
  const daysElapsedThisMonth = TODAY.getUTCDate();

  beforeEach(() => {
    subscriptionCreditsUsageHandler = jest.fn().mockResolvedValue(mockSubscriptionCreditsUsageData);
    subscriptionNonBillableUsageHandler = jest
      .fn()
      .mockResolvedValue(mockSubscriptionNonBillableUsageData);
    window.gon = { display_gitlab_credits_user_data: true };
  });

  describe('loading state', () => {
    beforeEach(async () => {
      subscriptionCreditsUsageHandler = jest.fn().mockReturnValue(new Promise(() => {}));
      createComponent();
      await waitForPromises();
    });

    it('shows loading state when fetching data', () => {
      expect(findLoadingIndicator().exists()).toBe(true);
    });

    it('calls the apollo query', () => {
      expect(subscriptionCreditsUsageHandler).toHaveBeenCalledTimes(1);
    });

    it('passes loading prop to products dropdown filter', () => {
      expect(findProductsDropdownFilter().props('loading')).toBe(true);
    });
  });

  describe('rendering elements', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders the heading', () => {
      expect(wrapper.findComponent(PageHeading).props('heading')).toBe('GitLab Credits Overview');
    });

    describe('Credit caps button', () => {
      describe('without namespacePath (admin)', () => {
        beforeEach(async () => {
          createComponent();
          await waitForPromises();
        });

        it('renders the button', () => {
          expect(findCreditCapsButton().exists()).toBe(true);
        });

        it('renders the button with correct text', () => {
          expect(findCreditCapsButton().text()).toBe('Credit caps');
        });

        it('links to the admin credit caps path', () => {
          expect(findCreditCapsButton().props('href')).toBe(
            '/admin/gitlab_credits_dashboard/credit_caps',
          );
        });
      });

      describe('with namespacePath (group)', () => {
        beforeEach(async () => {
          createComponent({ provide: { namespacePath: 'my-group' } });
          await waitForPromises();
        });

        it('renders the button', () => {
          expect(findCreditCapsButton().exists()).toBe(true);
        });

        it('links to the group credit caps path', () => {
          expect(findCreditCapsButton().props('href')).toBe(
            '/groups/my-group/-/settings/gitlab_credits_dashboard/credit_caps',
          );
        });
      });
    });

    it('does not show the error alert', () => {
      expect(findErrorAlert().exists()).toBe(false);
    });

    it('shows the usage scope info alert', () => {
      expect(findUsageScopeAlert().text()).toMatchInterpolatedText(
        'This dashboard displays usage of all GitLab Duo Agent Platform features, including non-billable beta and experiment features. For billable usage only, view the dashboard in Customers Portal.',
      );
    });

    it('does not show loading state after data is loaded', () => {
      expect(findLoadingIndicator().exists()).toBe(false);
    });

    it('renders UsageCards with billed and non-billable usage', () => {
      expect(wrapper.findComponent(UsageCards).props()).toEqual({
        activeUsersCount: 215,
        dailyAverage: 14150 / daysElapsedThisMonth,
        peakDayDate: '2026-02-03',
        peakDayUsage: 1120,
        totalCredits: 14150,
      });
    });

    it('renders the Usage by user tab first', () => {
      expect(findTabs().at(0).attributes('title')).toBe('Usage by user');
    });

    it('renders the Usage by product tab second', () => {
      expect(findTabs().at(1).attributes('title')).toBe('Usage by product');
    });

    it('renders UsersList with users data', () => {
      expect(findUsersList().props('users')).toEqual(
        mockSubscriptionCreditsUsageData.data.subscriptionUsage.usersUsage.users,
      );
    });

    it('renders ProductsList with each product total including its non-billable usage', () => {
      expect(findProductCredits()).toEqual({
        ...billableProductCredits,
        hosted_runners: 3500,
        storage: 1510,
      });
    });

    it('keeps the billable credits and adds the non-billable and total credits', () => {
      expect(findProductsList().props('products')[0]).toEqual({
        ...billableProducts[0],
        creditsUsed: 3200,
        creditsUsedNonBillable: 300,
        creditsUsedTotal: 3500,
      });
    });

    it('renders ProductsList with the total usage as the share denominator', () => {
      expect(findProductsList().props('totalCredits')).toBe(14150);
    });

    it('does not show the user data disabled message', () => {
      expect(findUserDataDisabledMessage().exists()).toBe(false);
    });
  });

  describe('user data visibility', () => {
    describe('when gon.display_gitlab_credits_user_data is true', () => {
      beforeEach(async () => {
        window.gon = { display_gitlab_credits_user_data: true };
        createComponent();
        await waitForPromises();
      });

      it('renders the UsersList component', () => {
        expect(findUsersList().exists()).toBe(true);
      });

      it('does not show the user data disabled message', () => {
        expect(findUserDataDisabledMessage().exists()).toBe(false);
      });
    });

    describe('when gon.display_gitlab_credits_user_data is false', () => {
      beforeEach(async () => {
        window.gon = { display_gitlab_credits_user_data: false };
        createComponent();
        await waitForPromises();
      });

      it('does not render the UsersList component', () => {
        expect(findUsersList().exists()).toBe(false);
      });

      it('shows the user data disabled message', () => {
        expect(findUserDataDisabledMessage().text()).toContain('Displaying user data is disabled.');
      });

      it('renders a help link in the disabled message', () => {
        expect(findUserDataDisabledMessage().findComponent(GlLink).exists()).toBe(true);
      });
    });

    describe('when gon.display_gitlab_credits_user_data is false on the organization dashboard', () => {
      beforeEach(async () => {
        window.gon = { display_gitlab_credits_user_data: false };
        createComponent({
          provide: {
            organizationId: 'gid://gitlab/Organizations::Organization/1',
            userUsagePath: undefined,
          },
        });
        await waitForPromises();
      });

      it('shows the organization message with a help link', () => {
        expect(findUserDataDisabledMessage().text()).toContain(
          'Displaying user data is turned off for this organization.',
        );
        expect(findUserDataDisabledMessage().findComponent(GlLink).attributes('href')).toBe(
          '/help/user/group/manage#display-gitlab-credits-user-data',
        );
      });
    });
  });

  describe('when there is no non-billable usage', () => {
    beforeEach(async () => {
      subscriptionNonBillableUsageHandler = jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: { __typename: 'GitlabSubscriptionUsage', nonBillableUsage: [] },
        },
      });
      createComponent();
      await waitForPromises();
    });

    it('renders UsageCards with billed usage only', () => {
      expect(wrapper.findComponent(UsageCards).props()).toMatchObject({
        dailyAverage: 13800 / daysElapsedThisMonth,
        peakDayDate: '2026-02-17',
        peakDayUsage: 980,
        totalCredits: 13800,
      });
    });

    it('renders ProductsList with billed usage only', () => {
      expect(findProductCredits()).toEqual(billableProductCredits);
      expect(findProductsList().props('totalCredits')).toBe(13800);
    });
  });

  describe('daily average', () => {
    const findDailyAverage = () => wrapper.findComponent(UsageCards).props('dailyAverage');

    const mockCreditsUsed = (creditsUsed) =>
      jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: {
            ...mockSubscriptionCreditsUsageData.data.subscriptionUsage,
            creditsUsed,
          },
        },
      });

    const selectRange = async (range) => {
      findDateRangeFilter().vm.$emit('input', range);
      await waitForPromises();
    };

    beforeEach(() => {
      subscriptionNonBillableUsageHandler = jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: { __typename: 'GitlabSubscriptionUsage', nonBillableUsage: [] },
        },
      });
    });

    it('divides the range total by the elapsed days of a range ending in the future', async () => {
      createComponent({ handler: mockCreditsUsed(30) });
      await waitForPromises();

      expect(findDailyAverage()).toBe(30 / daysElapsedThisMonth);
    });

    it('divides the range total by every day of a fully elapsed range', async () => {
      createComponent({ handler: mockCreditsUsed(62) });
      await waitForPromises();
      await selectRange(LAST_MONTH);

      // LAST_MONTH spans a whole calendar month, so its end date is the length.
      const daysInLastMonth = Number(LAST_MONTH.endDate.slice(-2));

      expect(findDailyAverage()).toBe(62 / daysInLastMonth);
    });

    it('is zero when creditsUsed is null', async () => {
      createComponent({ handler: mockCreditsUsed(null) });
      await waitForPromises();

      expect(findDailyAverage()).toBe(0);
    });

    it('is zero for a range that has not started yet', async () => {
      createComponent({ handler: mockCreditsUsed(10) });
      await waitForPromises();

      const nextYear = TODAY.getUTCFullYear() + 1;
      await selectRange({
        value: CUSTOM.value,
        startDate: `${nextYear}-01-01`,
        endDate: `${nextYear}-01-31`,
      });

      expect(findDailyAverage()).toBe(0);
    });
  });

  describe('when dailyUsage is empty', () => {
    beforeEach(async () => {
      subscriptionCreditsUsageHandler = jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: {
            ...mockSubscriptionCreditsUsageData.data.subscriptionUsage,
            dailyUsage: [],
          },
        },
      });
      subscriptionNonBillableUsageHandler = jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: { __typename: 'GitlabSubscriptionUsage', nonBillableUsage: [] },
        },
      });
      createComponent();
      await waitForPromises();
    });

    it('renders UsageCards with zeroed peak day values', () => {
      expect(wrapper.findComponent(UsageCards).props()).toMatchObject({
        peakDayUsage: 0,
        peakDayDate: '',
      });
    });
  });

  describe('group dashboard', () => {
    beforeEach(async () => {
      createComponent({ provide: { namespacePath: 'test-namespace' } });
      await waitForPromises();
    });

    it('passes namespacePath to the query', () => {
      expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
        expect.objectContaining({
          namespacePath: 'test-namespace',
        }),
      );
    });
  });

  describe('organization dashboard', () => {
    const organizationId = 'gid://gitlab/Organizations::Organization/1';

    beforeEach(async () => {
      createComponent({ provide: { organizationId, userUsagePath: undefined } });
      await waitForPromises();
    });

    it('passes organizationId to both queries', () => {
      expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
        expect.objectContaining({ namespacePath: null, organizationId }),
      );
      expect(subscriptionNonBillableUsageHandler).toHaveBeenCalledWith(
        expect.objectContaining({ namespacePath: null, organizationId }),
      );
    });

    it('does not render the credit caps button without an organizationPath', () => {
      expect(findCreditCapsButton().exists()).toBe(false);
    });

    describe('with organizationPath', () => {
      beforeEach(async () => {
        createComponent({
          provide: { organizationId, organizationPath: 'my-org', userUsagePath: undefined },
        });
        await waitForPromises();
      });

      it('links the credit caps button to the organization credit caps path', () => {
        expect(findCreditCapsButton().props('href')).toBe(
          '/o/my-org/-/gitlab_credits_dashboard/credit_caps',
        );
      });
    });

    it('does not link users to a per-user usage page', () => {
      expect(findUsersList().props('userUsagePath')).toBeNull();
    });
  });

  describe('error state', () => {
    beforeEach(async () => {
      subscriptionCreditsUsageHandler = jest
        .fn()
        .mockRejectedValue(new Error('Failed to fetch data'));
      createComponent();
      await waitForPromises();
    });

    it('logs the error to console and Sentry', () => {
      expect(logError).toHaveBeenCalledWith(expect.any(Error));
      expect(captureException).toHaveBeenCalledWith(expect.any(Error));
    });

    it('shows an error alert', () => {
      expect(findErrorAlert().exists()).toBe(true);
    });

    it('does not show the loading indicator', () => {
      expect(findLoadingIndicator().exists()).toBe(false);
    });
  });

  describe('usage billing disabled state', () => {
    beforeEach(async () => {
      subscriptionCreditsUsageHandler = jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: {
            ...mockSubscriptionCreditsUsageData.data.subscriptionUsage,
            enabled: false,
          },
        },
      });
      createComponent();
      await waitForPromises();
    });

    it('shows the disabled alert', () => {
      expect(findUsageBillingDisabledAlert().exists()).toBe(true);
    });

    it('does not show the loading indicator', () => {
      expect(findLoadingIndicator().exists()).toBe(false);
    });

    it('does not show the error alert', () => {
      expect(findErrorAlert().exists()).toBe(false);
    });

    it('does not show the main content', () => {
      expect(wrapper.findComponent(UsageCards).exists()).toBe(false);
    });

    it('renders the disabled alert as non-dismissible', () => {
      expect(findUsageBillingDisabledAlert().props('dismissible')).toBe(false);
    });
  });

  describe('outdated client state', () => {
    beforeEach(async () => {
      subscriptionCreditsUsageHandler = jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: {
            ...mockSubscriptionCreditsUsageData.data.subscriptionUsage,
            isOutdatedClient: true,
          },
        },
      });
      window.gon = {
        display_gitlab_credits_user_data: true,
        subscriptions_url: 'https://customers.gitlab.com',
      };
      createComponent();
      await waitForPromises();
    });

    it('shows the outdated client alert', () => {
      expect(findOutdatedClientAlert().exists()).toBe(true);
    });

    it('renders main content alongside the alert', () => {
      expect(wrapper.findComponent(UsageCards).exists()).toBe(true);
    });

    it('does not show the error alert', () => {
      expect(findErrorAlert().exists()).toBe(false);
    });

    it('links to the subscriptions URL in the outdated client alert', () => {
      expect(findOutdatedClientAlert().findComponent(GlLink).attributes('href')).toBe(
        'https://customers.gitlab.com',
      );
    });
  });

  describe('when isOutdatedClient is false', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('does not show the outdated client alert', () => {
      expect(findOutdatedClientAlert().exists()).toBe(false);
    });
  });

  describe('users sorting', () => {
    it('queries with default sort on mount', async () => {
      createComponent();
      await waitForPromises();

      expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
        expect.objectContaining({ usersListSort: 'TOTAL_CREDITS_USED_DESC' }),
      );
    });

    describe('after initial load', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
        subscriptionCreditsUsageHandler.mockClear();
      });

      it('refetches with new sort key when UsersList emits sort-change', async () => {
        findUsersList().vm.$emit('sort-change', { sortBy: 'name', sortAscending: false });
        await waitForPromises();

        expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
          expect.objectContaining({ usersListSort: 'NAME_DESC' }),
        );
      });

      it('refetches with ascending sort key when UsersList emits sort-change ascending', async () => {
        findUsersList().vm.$emit('sort-change', {
          sortBy: 'totalCreditsUsed',
          sortAscending: true,
        });
        await waitForPromises();

        expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
          expect.objectContaining({ usersListSort: 'TOTAL_CREDITS_USED_ASC' }),
        );
      });

      it('resets pagination when sort changes', async () => {
        findUsersList().vm.$emit('next-page', 'usersEndCursor');
        await waitForPromises();
        subscriptionCreditsUsageHandler.mockClear();

        findUsersList().vm.$emit('sort-change', { sortBy: 'name', sortAscending: false });
        await waitForPromises();

        expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
          expect.objectContaining({
            usersListFirst: 20,
            usersListAfter: null,
            usersListBefore: null,
            usersListLast: null,
          }),
        );
      });
    });
  });

  describe('users pagination', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
      subscriptionCreditsUsageHandler.mockClear();
    });

    it('refetches when UsersList emits next-page', async () => {
      findUsersList().vm.$emit('next-page', 'usersEndCursor');
      await waitForPromises();

      expect(subscriptionCreditsUsageHandler).toHaveBeenCalled();
    });

    it('refetches when UsersList emits prev-page', async () => {
      findUsersList().vm.$emit('prev-page', 'usersStartCursor');
      await waitForPromises();

      expect(subscriptionCreditsUsageHandler).toHaveBeenCalled();
    });
  });

  describe('ProductsDropdownFilter', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders the ProductsDropdownFilter', () => {
      expect(findProductsDropdownFilter().exists()).toBe(true);
    });

    it('passes products transformed into grouped dropdown items', () => {
      expect(findProductsDropdownFilter().props('products')).toEqual([
        {
          options: [{ text: 'Code Suggestions', value: 'code_suggestions' }],
          text: 'Code Review Summary',
        },
      ]);
    });

    it('is rendered while loading', async () => {
      subscriptionCreditsUsageHandler = jest.fn().mockReturnValue(new Promise(() => {}));
      createComponent();
      await waitForPromises();

      expect(findProductsDropdownFilter().exists()).toBe(true);
    });

    it('is rendered when there is an error', async () => {
      subscriptionCreditsUsageHandler = jest
        .fn()
        .mockRejectedValue(new Error('Failed to fetch data'));
      createComponent();
      await waitForPromises();

      expect(findProductsDropdownFilter().exists()).toBe(true);
    });
  });

  describe('flowTypes filtering', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('queries with empty flowTypes by default', () => {
      expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
        expect.objectContaining({ flowTypes: [] }),
      );
    });

    it('refetches with selected flowTypes when ProductsDropdownFilter emits select', async () => {
      subscriptionCreditsUsageHandler.mockClear();

      findProductsDropdownFilter().vm.$emit('select', ['code_suggestions', 'duo_chat']);
      await waitForPromises();

      expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
        expect.objectContaining({ flowTypes: ['code_suggestions', 'duo_chat'] }),
      );
    });
  });

  describe('CreditsConsumptionChart', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('passes the correct props to CreditsConsumptionChart', () => {
      expect(findCreditsConsumptionChart().props('dailyUsage')).toEqual(
        mockSubscriptionCreditsUsageData.data.subscriptionUsage.dailyUsage,
      );
      expect(findCreditsConsumptionChart().props('billableCredits')).toBe(13800);
    });
  });

  describe('non-billable usage', () => {
    const nonBillableEntry = (productId) => ({
      __typename: 'GitlabSubscriptionUsageNonBillableUsage',
      productId,
      skipReason: 'promo',
      totalCreditsUsed: 10,
      dailyUsage: [
        { __typename: 'GitlabSubscriptionDailyUsage', creditsUsed: 10, date: '2026-02-01' },
      ],
    });

    const mockNonBillableUsage = (nonBillableUsage) =>
      jest.fn().mockResolvedValue({
        data: {
          subscriptionUsage: { __typename: 'GitlabSubscriptionUsage', nonBillableUsage },
        },
      });

    describe('when the query succeeds', () => {
      beforeEach(async () => {
        createComponent({ provide: { namespacePath: 'test-group' } });
        await waitForPromises();
      });

      it('queries non-billable usage with the dashboard filters', () => {
        expect(subscriptionNonBillableUsageHandler).toHaveBeenCalledWith({
          namespacePath: 'test-group',
          organizationId: null,
          startDate: expect.any(String),
          endDate: expect.any(String),
          flowTypes: [],
        });
      });

      it('passes non-billable usage to CreditsConsumptionChart', () => {
        expect(findCreditsConsumptionChart().props('nonBillableUsage')).toEqual(
          mockSubscriptionNonBillableUsageData.data.subscriptionUsage.nonBillableUsage,
        );
      });

      it('refetches with selected flowTypes when ProductsDropdownFilter emits select', async () => {
        findProductsDropdownFilter().vm.$emit('select', ['code_suggestions']);
        await waitForPromises();

        expect(subscriptionNonBillableUsageHandler).toHaveBeenLastCalledWith(
          expect.objectContaining({ flowTypes: ['code_suggestions'] }),
        );
      });
    });

    describe('while non-billable usage is refetching', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();

        subscriptionNonBillableUsageHandler.mockReturnValue(new Promise(() => {}));
        findProductsDropdownFilter().vm.$emit('select', ['code_suggestions']);
        await waitForPromises();
      });

      it('does not pass the previous non-billable usage to CreditsConsumptionChart', () => {
        expect(findCreditsConsumptionChart().props('nonBillableUsage')).toEqual([]);
      });

      it('renders ProductsList with billed usage only', () => {
        expect(findProductCredits()).toEqual(billableProductCredits);
        expect(findProductsList().props('totalCredits')).toBe(13800);
      });
    });

    describe('when usage belongs to a product the dashboard does not show', () => {
      beforeEach(async () => {
        subscriptionNonBillableUsageHandler = mockNonBillableUsage([
          nonBillableEntry('hosted_runners'),
          nonBillableEntry('hidden_product'),
        ]);
        createComponent();
        await waitForPromises();
      });

      it('passes only usage of displayed products to CreditsConsumptionChart', () => {
        expect(
          findCreditsConsumptionChart()
            .props('nonBillableUsage')
            .map(({ productId }) => productId),
        ).toEqual(['hosted_runners']);
      });

      it('adds only usage of displayed products to ProductsList', () => {
        expect(findProductCredits()).toEqual({
          ...billableProductCredits,
          hosted_runners: 3210,
        });
        expect(findProductsList().props('totalCredits')).toBe(13810);
      });
    });

    describe('when a product has several non-billable usage entries', () => {
      beforeEach(async () => {
        subscriptionNonBillableUsageHandler = mockNonBillableUsage([
          nonBillableEntry('hosted_runners'),
          { ...nonBillableEntry('hosted_runners'), skipReason: null },
          { ...nonBillableEntry('storage'), totalCreditsUsed: null },
        ]);
        createComponent();
        await waitForPromises();
      });

      it('adds them all to that product in ProductsList', () => {
        expect(findProductCredits()).toEqual({
          ...billableProductCredits,
          hosted_runners: 3220,
        });
        expect(findProductsList().props('totalCredits')).toBe(13820);
      });
    });

    describe('when a product has no billable usage', () => {
      beforeEach(async () => {
        subscriptionCreditsUsageHandler = jest.fn().mockResolvedValue({
          data: {
            subscriptionUsage: {
              ...mockSubscriptionCreditsUsageData.data.subscriptionUsage,
              products: billableProducts.map((product) =>
                product.id === 'storage' ? { ...product, creditsUsed: null } : product,
              ),
            },
          },
        });
        createComponent();
        await waitForPromises();
      });

      it('renders its non-billable usage in ProductsList', () => {
        expect(findProductCredits()).toEqual({
          ...billableProductCredits,
          hosted_runners: 3500,
          storage: 50,
        });
      });
    });

    describe('when nonBillableUsage is null', () => {
      beforeEach(async () => {
        subscriptionNonBillableUsageHandler = mockNonBillableUsage(null);
        createComponent();
        await waitForPromises();
      });

      it('passes an empty list to CreditsConsumptionChart', () => {
        expect(findCreditsConsumptionChart().props('nonBillableUsage')).toEqual([]);
      });

      it('renders ProductsList with billed usage only', () => {
        expect(findProductCredits()).toEqual(billableProductCredits);
        expect(findProductsList().props('totalCredits')).toBe(13800);
      });
    });

    describe('when the query fails', () => {
      beforeEach(async () => {
        subscriptionNonBillableUsageHandler = jest
          .fn()
          .mockRejectedValue(new Error('nonBillableUsage is temporarily unavailable'));
        createComponent();
        await waitForPromises();
      });

      it('logs the error to console and Sentry', () => {
        expect(logError).toHaveBeenCalledWith(expect.any(Error));
        expect(captureException).toHaveBeenCalledWith(expect.any(Error));
      });

      it('does not show the error alert', () => {
        expect(findErrorAlert().exists()).toBe(false);
      });

      it('still renders the billed usage chart without non-billable usage', () => {
        expect(findCreditsConsumptionChart().props('dailyUsage')).toEqual(
          mockSubscriptionCreditsUsageData.data.subscriptionUsage.dailyUsage,
        );
        expect(findCreditsConsumptionChart().props('nonBillableUsage')).toEqual([]);
      });

      it('renders ProductsList with billed usage only', () => {
        expect(findProductCredits()).toEqual(billableProductCredits);
        expect(findProductsList().props('totalCredits')).toBe(13800);
      });
    });
  });

  describe('DateRangeFilter', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the DateRangeFilter', () => {
      expect(findDateRangeFilter().exists()).toBe(true);
    });

    it('passes all DATE_RANGE_OPTIONS to the filter', () => {
      expect(findDateRangeFilter().props('options')).toEqual(DATE_RANGE_OPTIONS);
    });

    it('passes customDateRangeLimit to the filter', () => {
      expect(findDateRangeFilter().props('customDateRangeLimit')).toBe(366);
    });

    it('passes a UTC Date as customDateRangeMaxDate', () => {
      const maxDate = findDateRangeFilter().props('customDateRangeMaxDate');
      expect(maxDate.toISOString()).toBe('2020-07-06T00:00:00.000Z');
    });

    it('initialises with the first DATE_RANGE_OPTIONS entry selected', () => {
      expect(findDateRangeFilter().props('value')).toMatchObject(DATE_RANGE_OPTIONS[0]);
    });

    describe('when date range changes to a preset', () => {
      it('refetches with the new startDate and endDate', async () => {
        const newRange = DATE_RANGE_OPTIONS[1];
        subscriptionCreditsUsageHandler.mockClear();

        findDateRangeFilter().vm.$emit('input', {
          value: newRange.value,
          startDate: newRange.startDate,
          endDate: newRange.endDate,
        });
        await waitForPromises();

        expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
          expect.objectContaining({
            startDate: newRange.startDate,
            endDate: newRange.endDate,
          }),
        );
      });

      it('passes updated dates to CreditsConsumptionChart', async () => {
        const newRange = DATE_RANGE_OPTIONS[2];

        findDateRangeFilter().vm.$emit('input', {
          value: newRange.value,
          startDate: newRange.startDate,
          endDate: newRange.endDate,
        });
        await waitForPromises();

        expect(findCreditsConsumptionChart().props('startDate')).toBe(newRange.startDate);
        expect(findCreditsConsumptionChart().props('endDate')).toBe(newRange.endDate);
      });
    });

    describe('when custom date range is fully set', () => {
      it('refetches with custom startDate and endDate', async () => {
        subscriptionCreditsUsageHandler.mockClear();

        findDateRangeFilter().vm.$emit('input', {
          value: CUSTOM.value,
          startDate: '2026-01-01',
          endDate: '2026-01-31',
        });
        await waitForPromises();

        expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
          expect.objectContaining({
            startDate: '2026-01-01',
            endDate: '2026-01-31',
          }),
        );
      });
    });

    it('carries the selected range over to UsersList', async () => {
      findDateRangeFilter().vm.$emit('input', LAST_MONTH);
      await waitForPromises();

      expect(findUsersList().props('selectedDateRange')).toEqual(LAST_MONTH);
    });

    describe('URL persistence', () => {
      it('writes the selected range to the URL', async () => {
        findDateRangeFilter().vm.$emit('input', LAST_MONTH);
        await waitForPromises();

        expect(updateHistory).toHaveBeenCalledWith({
          url: `${TEST_HOST}/?start_date=${LAST_MONTH.startDate}&end_date=${LAST_MONTH.endDate}`,
          replace: true,
        });
      });

      it('removes the date params from the URL when This month is selected', async () => {
        setWindowLocation(`?start_date=${LAST_MONTH.startDate}&end_date=${LAST_MONTH.endDate}`);
        findDateRangeFilter().vm.$emit('input', THIS_MONTH);
        await waitForPromises();

        expect(updateHistory).toHaveBeenCalledWith({ url: `${TEST_HOST}/`, replace: true });
      });
    });

    describe('when the URL has a date range', () => {
      it('selects the preset whose dates match the URL', async () => {
        setWindowLocation(`?start_date=${LAST_7_DAYS.startDate}&end_date=${LAST_7_DAYS.endDate}`);
        createComponent();
        await waitForPromises();

        expect(findDateRangeFilter().props('value')).toEqual(LAST_7_DAYS);
      });

      it('selects a custom range and queries it when no preset matches', async () => {
        setWindowLocation('?start_date=2020-06-03&end_date=2020-06-10');
        subscriptionCreditsUsageHandler.mockClear();
        createComponent();
        await waitForPromises();

        expect(findDateRangeFilter().props('value')).toMatchObject({
          value: CUSTOM.value,
          startDate: '2020-06-03',
          endDate: '2020-06-10',
        });
        expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
          expect.objectContaining({ startDate: '2020-06-03', endDate: '2020-06-10' }),
        );
      });

      it('falls back to This month when the params are malformed', async () => {
        setWindowLocation('?start_date=bad&end_date=2020-06-10');
        createComponent();
        await waitForPromises();

        expect(findDateRangeFilter().props('value')).toMatchObject({ value: THIS_MONTH.value });
      });
    });
  });

  describe('subscription start date', () => {
    // The test clock is 2020-07-06, so LAST_MONTH ends before this date and
    // LAST_7_DAYS / LAST_30_DAYS start before it.
    const subscriptionStartDate = '2020-07-01';

    const createWithSubscriptionStartDate = (value = subscriptionStartDate) => {
      createComponent({ provide: { subscriptionStartDate: value } });
    };

    const findOptionValues = () =>
      findDateRangeFilter()
        .props('options')
        .map(({ value }) => value);

    const findOption = (value) =>
      findDateRangeFilter()
        .props('options')
        .find((option) => option.value === value);

    it('drops presets that end before the subscription started', () => {
      createWithSubscriptionStartDate();

      expect(findOptionValues()).not.toContain(LAST_MONTH.value);
    });

    it('clamps presets that start before the subscription started', () => {
      createWithSubscriptionStartDate();

      expect(findOption(LAST_7_DAYS.value)).toMatchObject({
        startDate: subscriptionStartDate,
        endDate: LAST_7_DAYS.endDate,
      });
    });

    it('leaves presets within the subscription period untouched', () => {
      createWithSubscriptionStartDate();

      expect(findOption(THIS_MONTH.value)).toMatchObject(THIS_MONTH);
    });

    it('keeps the custom option available', () => {
      createWithSubscriptionStartDate();

      expect(findOptionValues()).toContain(CUSTOM.value);
    });

    it('passes the subscription start date as the custom range min date', () => {
      createWithSubscriptionStartDate();

      expect(findDateRangeFilter().props('customDateRangeMinDate')).toEqual(
        new Date(2020, 6, 1, 0, 0, 0),
      );
    });

    it('queries with a start date clamped to the subscription start date', async () => {
      createComponent({
        provide: { subscriptionStartDate: '2020-07-04' },
      });
      await waitForPromises();

      expect(subscriptionCreditsUsageHandler).toHaveBeenCalledWith(
        expect.objectContaining({ startDate: '2020-07-04' }),
      );
    });

    describe('when no subscription start date is provided', () => {
      beforeEach(() => createComponent());

      it('offers all presets', () => {
        expect(findDateRangeFilter().props('options')).toEqual(DATE_RANGE_OPTIONS);
      });

      it('does not restrict the custom range min date', () => {
        expect(findDateRangeFilter().props('customDateRangeMinDate')).toBeNull();
      });
    });
  });

  describe('error clearing', () => {
    it('clears the error when a new date range is selected', async () => {
      subscriptionCreditsUsageHandler = jest
        .fn()
        .mockRejectedValueOnce(new Error('Failed'))
        .mockResolvedValue(mockSubscriptionCreditsUsageData);

      createComponent();
      await waitForPromises();

      expect(findErrorAlert().exists()).toBe(true);

      findDateRangeFilter().vm.$emit('input', {
        value: DATE_RANGE_OPTIONS[1].value,
        startDate: DATE_RANGE_OPTIONS[1].startDate,
        endDate: DATE_RANGE_OPTIONS[1].endDate,
      });
      await waitForPromises();

      expect(findErrorAlert().exists()).toBe(false);
    });
  });
});
