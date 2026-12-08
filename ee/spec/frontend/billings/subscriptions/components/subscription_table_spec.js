import { mount } from '@vue/test-utils';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import MockAdapter from 'axios-mock-adapter';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import SubscriptionTable from 'ee/billings/subscriptions/components/subscription_table.vue';
import SubscriptionTableRow from 'ee/billings/subscriptions/components/subscription_table_row.vue';
import { useBillingsSubscription } from 'ee/billings/subscriptions/store';
import { mockDataSubscription } from 'ee_jest/billings/mock_data';
import { extendedWrapper } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import createMockApollo from 'helpers/mock_apollo_helper';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_INTERNAL_SERVER_ERROR, HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { getSubscriptionData } from 'ee/fulfillment/shared_queries/subscription_actions.customer.query.graphql';
import { getTemporaryExtensionData } from 'ee/fulfillment/shared_queries/temporary_extension.customer.query.graphql';
import Tracking from '~/tracking';

jest.mock('~/alert');

Vue.use(VueApollo);

const defaultInjectedProps = {
  namespaceName: 'GitLab.com',
  customerPortalUrl: 'https://customers.gitlab.com/subscriptions',
  planName: 'Gold',
};

Vue.use(PiniaVuePlugin);

describe('SubscriptionTable component', () => {
  let pinia;
  let store;
  let wrapper;
  let mockApollo;

  const findAddSeatsButton = () => wrapper.findComponentByTestId('add-seats-button');
  const findManageButton = () => wrapper.findByTestId('manage-button');
  const findRenewButton = () => wrapper.findByTestId('renew-button');
  const findRefreshSeatsButton = () => wrapper.findByTestId('refresh-seats');
  const findSubscriptionHeader = () => wrapper.findByTestId('crud-title');
  const findCrudComponent = () => wrapper.findComponent(CrudComponent);

  const createComponentWithStore = async ({
    props = {},
    provide = {},
    state = {},
    apolloMock = { subscription: { canAddSeats: true, canRenew: true, nextTermStartDate: null } },
    temporaryExtensionMock = { temporaryExtension: { endDate: '2023-12-28' } },
  } = {}) => {
    pinia = createTestingPinia({ stubActions: false });
    store = useBillingsSubscription();
    jest.spyOn(store, 'fetchSubscription').mockResolvedValue();
    Object.assign(store, state);
    mockApollo = createMockApollo([
      [
        getSubscriptionData,
        jest.fn().mockResolvedValue({
          data: apolloMock,
        }),
      ],
      [
        getTemporaryExtensionData,
        jest.fn().mockResolvedValue({
          data: temporaryExtensionMock,
        }),
      ],
    ]);

    wrapper = extendedWrapper(
      mount(SubscriptionTable, {
        global: { plugins: [pinia] },
        apolloProvider: mockApollo,
        provide: {
          ...defaultInjectedProps,
          ...provide,
        },
        propsData: props,
      }),
    );

    await nextTick();
  };

  describe('when created', () => {
    beforeEach(() => {
      createComponentWithStore({
        provide: {
          planRenewHref: '/url/for/renew',
        },
        state: { isLoadingSubscription: true },
      });
    });

    it('shows loading icon', () => {
      expect(findCrudComponent().props('isLoading')).toBe(true);
    });

    it('fetches the subscription on creation', () => {
      expect(store.fetchSubscription).toHaveBeenCalledTimes(1);
    });
  });

  describe('with success', () => {
    beforeEach(async () => {
      await createComponentWithStore();
      store.isLoadingSubscription = false;
      store.receiveSubscriptionSuccess(mockDataSubscription.gold);
      await nextTick();
    });

    it('should render the card title "GitLab.com: Gold"', () => {
      expect(findSubscriptionHeader().text()).toContain('GitLab.com: Gold');
    });

    it('should render a "Usage" and a "Billing" row', () => {
      expect(wrapper.findAllComponents(SubscriptionTableRow)).toHaveLength(2);
    });
  });

  describe('edge case: null planName is provided', () => {
    it('should skip plan name in the card title "GitLab.com:"', async () => {
      await createComponentWithStore({
        provide: {
          planName: null,
        },
        state: {
          plan: {
            code: 'Silver',
          },
        },
      });
      await waitForPromises();

      expect(findSubscriptionHeader().text()).toContain('GitLab.com:');
    });
  });

  describe('when it is a trial', () => {
    it('renders the card title', async () => {
      await createComponentWithStore({
        provide: {
          planName: 'Gold Plan',
        },
        state: {
          plan: {
            trial: true,
          },
        },
      });

      await waitForPromises();

      expect(findSubscriptionHeader().text()).toContain('GitLab.com: Gold Plan Trial');
    });

    it('renders the title for a plan with Trial in the name', async () => {
      await createComponentWithStore({
        provide: {
          planName: 'Ultimate SaaS Trial Plan',
        },
        state: {
          plan: {
            trial: true,
          },
        },
      });

      await waitForPromises();

      expect(findSubscriptionHeader().text()).toContain('GitLab.com: Ultimate SaaS Plan Trial');
    });
  });

  describe('Read only mode', () => {
    beforeEach(async () => {
      await createComponentWithStore({
        provide: {
          readOnly: true,
        },
        state: {
          isLoadingSubscription: false,
          plan: {
            code: 'bronze',
          },
          billing: {
            subscriptionEndDate: new Date(),
          },
        },
      });
    });

    it('should not render manage button', () => {
      expect(findManageButton().exists()).toBe(false);
    });

    it('should not render renew button', () => {
      expect(findRenewButton().exists()).toBe(false);
    });
  });

  describe('Manage button', () => {
    describe.each`
      planCode    | expected | testDescription
      ${'bronze'} | ${true}  | ${'renders the button'}
      ${null}     | ${false} | ${'does not render the button'}
      ${'free'}   | ${false} | ${'does not render the button'}
    `(
      'given a plan with state: planCode = $planCode',
      ({ planCode, upgradable, expected, testDescription }) => {
        beforeEach(async () => {
          await createComponentWithStore({
            state: {
              isLoadingSubscription: false,
              plan: {
                code: planCode,
                upgradable,
              },
            },
          });
        });

        it(`${testDescription}`, () => {
          expect(findManageButton().exists()).toBe(expected);
        });
      },
    );
  });

  describe('Renew button', () => {
    describe.each`
      planCode    | canRenew | expected | testDescription
      ${'silver'} | ${true}  | ${true}  | ${'renders the button'}
      ${'silver'} | ${false} | ${false} | ${'does not render the button'}
      ${null}     | ${true}  | ${false} | ${'does not render the button'}
      ${'free'}   | ${true}  | ${false} | ${'does not render the button'}
    `(
      'given a plan with state: planCode = $planCode, canRenew = $canRenew',
      ({ planCode, canRenew, expected, testDescription }) => {
        beforeEach(async () => {
          await createComponentWithStore({
            state: {
              isLoadingSubscription: false,
              plan: {
                code: planCode,
              },
            },
            apolloMock: { subscription: { canAddSeats: true, canRenew, nextTermStartDate: null } },
          });
        });

        it(`${testDescription}`, () => {
          expect(findRenewButton().exists()).toBe(expected);
        });
      },
    );
  });

  describe('Add seats button', () => {
    describe.each`
      planCode    | canAddSeats | expected | testDescription
      ${'silver'} | ${true}     | ${true}  | ${'renders the button'}
      ${'silver'} | ${false}    | ${false} | ${'does not render the button'}
      ${null}     | ${true}     | ${false} | ${'does not render the button'}
      ${'free'}   | ${true}     | ${false} | ${'does not render the button'}
    `(
      'given a plan with state: planCode = $planCode',
      ({ planCode, canAddSeats, expected, testDescription }) => {
        beforeEach(async () => {
          createComponentWithStore({
            state: {
              isLoadingSubscription: false,
              plan: {
                code: planCode,
                upgradable: true,
              },
            },
            apolloMock: { subscription: { canAddSeats, canRenew: true, nextTermStartDate: null } },
          });

          await waitForPromises();
        });

        it(`${testDescription}`, () => {
          expect(findAddSeatsButton().exists()).toBe(expected);
        });
      },
    );

    it('tracks event', async () => {
      jest.spyOn(Tracking, 'event');
      createComponentWithStore({
        state: {
          isLoadingSubscription: false,
          plan: {
            code: 'silver',
            upgradable: true,
          },
        },
        apolloMock: {
          subscription: { canAddSeats: true, canRenew: true, nextTermStartDate: null },
        },
      });
      await waitForPromises();

      findAddSeatsButton().vm.$emit('click');

      expect(Tracking.event).toHaveBeenCalledWith(undefined, 'click_button', {
        label: 'add_seats_saas',
        property: 'billing_page',
      });
    });
  });

  describe('Refresh Seats feature flag is on', () => {
    let mock;

    const refreshSeatsHref = '/url';

    beforeEach(async () => {
      mock = new MockAdapter(axios);

      createComponentWithStore({
        state: {
          isLoadingSubscription: false,
        },
        provide: {
          refreshSeatsHref,
          glFeatures: { refreshBillingsSeats: true },
        },
      });

      await waitForPromises();
    });

    afterEach(() => {
      mock.restore();
    });

    it('displays the Refresh Seats button', () => {
      expect(findRefreshSeatsButton().exists()).toBe(true);
    });

    describe('when clicked', () => {
      beforeEach(async () => {
        mock.onPost(refreshSeatsHref).reply(HTTP_STATUS_OK);
        findRefreshSeatsButton().trigger('click');

        await waitForPromises();
      });

      it('makes call to BE to refresh seats', () => {
        expect(mock.history.post).toHaveLength(1);
        expect(createAlert).not.toHaveBeenCalled();
      });
    });

    describe('when clicked and BE error', () => {
      beforeEach(async () => {
        mock.onPost(refreshSeatsHref).reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);
        findRefreshSeatsButton().trigger('click');

        await waitForPromises();
      });

      it('alerts error', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Something went wrong trying to refresh seats',
          captureError: true,
          error: expect.any(Error),
        });
      });
    });
  });

  describe('Refresh Seats feature flag is off', () => {
    beforeEach(() => {
      createComponentWithStore({
        state: {
          isLoadingSubscription: false,
        },
        provide: {
          glFeatures: { refreshBillingsSeats: false },
        },
      });
    });

    it('does not display the Refresh Seats button', () => {
      expect(findRefreshSeatsButton().exists()).toBe(false);
    });
  });
});
