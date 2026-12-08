import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import getWorkItemsCountOnlyQuery from 'ee/work_items/list/graphql/get_work_items_count_only.query.graphql';
import getBoardColumnTotalsQuery from 'ee/work_items/board/graphql/get_board_column_totals.query.graphql';
import BoardColumnCount from '~/work_items/board/components/board_column_count.vue';
import {
  mockStatus,
  buildBoardWorkItemsCountResponse,
  buildBoardWorkItemsTotalsResponse,
} from 'jest/work_items/board/mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

describe('BoardColumnCount (EE)', () => {
  let wrapper;

  const countQueryHandler = jest.fn();
  const totalsQueryHandler = jest.fn();

  const createComponent = ({ withTotals = true } = {}) => {
    wrapper = shallowMountExtended(BoardColumnCount, {
      apolloProvider: createMockApollo([
        [getWorkItemsCountOnlyQuery, countQueryHandler],
        [getBoardColumnTotalsQuery, totalsQueryHandler],
      ]),
      propsData: {
        value: mockStatus,
        strategy: { groupFilter: (value) => ({ status: { name: value.name } }) },
        rootPageFullPath: 'full/path',
        baseQueryVariables: { state: 'opened' },
        withTotals,
      },
    });
  };

  describe('when withTotals is true', () => {
    it('queries the totals instead of the count, with the count limit', async () => {
      totalsQueryHandler.mockResolvedValue(
        buildBoardWorkItemsTotalsResponse({ count: 3, weight: '8' }),
      );
      createComponent();
      await waitForPromises();

      expect(totalsQueryHandler).toHaveBeenCalledWith(
        expect.objectContaining({ countLimit: 1000 }),
      );
      expect(countQueryHandler).not.toHaveBeenCalled();
    });

    it('emits the count and the weight as a number', async () => {
      totalsQueryHandler.mockResolvedValue(
        buildBoardWorkItemsTotalsResponse({ count: 3, weight: '8' }),
      );
      createComponent();
      await waitForPromises();

      expect(wrapper.emitted('change')).toEqual([
        [{ valueId: mockStatus.id, count: 3, weight: 8 }],
      ]);
    });

    it('emits a null weight when the weight is unavailable', async () => {
      totalsQueryHandler.mockResolvedValue(
        buildBoardWorkItemsTotalsResponse({ count: 1001, weight: null }),
      );
      createComponent();
      await waitForPromises();

      expect(wrapper.emitted('change')).toEqual([
        [{ valueId: mockStatus.id, count: 1001, weight: null }],
      ]);
    });

    it('emits a null count and weight when the totals exceed the time limit', async () => {
      totalsQueryHandler.mockResolvedValue(buildBoardWorkItemsTotalsResponse(null));
      createComponent();
      await waitForPromises();

      expect(wrapper.emitted('change')).toEqual([
        [{ valueId: mockStatus.id, count: null, weight: null }],
      ]);
    });
  });

  describe('when withTotals is false', () => {
    it('emits the count with a null weight, without asking for the totals', async () => {
      countQueryHandler.mockResolvedValue(buildBoardWorkItemsCountResponse(3));
      createComponent({ withTotals: false });
      await waitForPromises();

      expect(totalsQueryHandler).not.toHaveBeenCalled();
      expect(wrapper.emitted('change')).toEqual([
        [{ valueId: mockStatus.id, count: 3, weight: null }],
      ]);
    });
  });
});
