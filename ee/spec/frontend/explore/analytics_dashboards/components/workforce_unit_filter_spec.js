import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import WorkforceUnitFilter from 'ee/explore/analytics_dashboards/components/workforce_unit_filter.vue';
import getWorkforceHierarchiesQuery from 'ee/explore/analytics_dashboards/graphql/workforce_hierarchies.query.graphql';
import WorkforceUnitPicker from 'ee/explore/analytics_dashboards/components/workforce_unit_picker.vue';
import * as Sentry from '~/sentry/sentry_browser_wrapper';

Vue.use(VueApollo);

jest.mock('~/sentry/sentry_browser_wrapper');

const unitGid = (id) => `gid://gitlab/Workforce::Unit/${id}`;
const unit = (id, name, parentId = null) => ({
  __typename: 'WorkforceUnit',
  id: unitGid(id),
  name,
  parentId: parentId && unitGid(parentId),
});
const hierarchy = ({ id = 1, units, hasNextPage = false } = {}) => ({
  __typename: 'WorkforceHierarchy',
  id: `gid://gitlab/Workforce::Hierarchy/${id}`,
  units: {
    __typename: 'WorkforceUnitConnection',
    nodes: units,
    pageInfo: {
      __typename: 'PageInfo',
      hasNextPage,
      endCursor: hasNextPage ? `cursor-${units.at(-1).id}` : null,
    },
  },
});
const response = (nodes, { hasNextPage = false } = {}) => ({
  data: {
    workforceHierarchies: {
      edges: nodes.map(({ id }) => ({ __typename: 'WorkforceHierarchyEdge', cursor: `h-${id}` })),
      pageInfo: {
        __typename: 'PageInfo',
        hasNextPage,
        endCursor: hasNextPage ? `h-${nodes.at(-1).id}` : null,
      },
      nodes,
    },
  },
});
const hierarchyCursor = (id) => `h-gid://gitlab/Workforce::Hierarchy/${id}`;
const plain = ({ id, name, parentId }) => ({ id, name, parentId });

describe('WorkforceUnitFilter', () => {
  let wrapper;
  let mockApollo;

  const createComponent = ({ handler, props = {} } = {}) => {
    mockApollo = createControlledMockApollo([[getWorkforceHierarchiesQuery, handler]]);
    wrapper = shallowMountExtended(WorkforceUnitFilter, {
      apolloProvider: mockApollo.apolloProvider,
      propsData: props,
    });
  };
  const createLoadedComponent = (options) => {
    createComponent(options);

    return mockApollo.resolveAll();
  };

  const findFilter = () => wrapper.findComponent(WorkforceUnitPicker);
  const readyReport = () => {
    const [[available, loaded, isComplete]] = wrapper.emitted('ready');

    return [available, loaded.map(({ id }) => id), isComplete];
  };
  const range = (count) => Array.from({ length: count }, (_, index) => unitGid(index + 1));

  const units = [unit(1, 'Engineering'), unit(3, 'Platform', 1), unit(2, 'Sales')];

  it('renders nothing while loading when no unit is selected, without reporting availability', () => {
    createComponent({ handler: jest.fn().mockResolvedValue(response([])) });

    expect(findFilter().exists()).toBe(false);
    expect(wrapper.emitted('ready')).toBeUndefined();
  });

  describe('with the units of a previous load', () => {
    const preloaded = {
      units: [{ id: unitGid(1), name: 'Engineering', parentId: null }],
      isComplete: false,
    };

    let handler;

    beforeEach(async () => {
      handler = jest.fn().mockResolvedValue(response([]));
      createComponent({ handler, props: { preloaded } });
      await waitForPromises();
    });

    it('does not query again', () => {
      expect(handler).not.toHaveBeenCalled();
    });

    it('shows the units without a loading state', () => {
      expect(findFilter().props()).toMatchObject({ loading: false, items: preloaded.units });
    });

    it('reports them again, with whether that load was complete', () => {
      expect(wrapper.emitted('ready')).toEqual([[true, preloaded.units, false]]);
    });
  });

  it('renders a loading filter while loading when a unit is selected', () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(response([])),
      props: { value: [unitGid(1)] },
    });

    expect(findFilter().props()).toMatchObject({ loading: true, items: [] });
  });

  it('renders nothing and reports it unavailable when the user has no hierarchy', async () => {
    await createLoadedComponent({ handler: jest.fn().mockResolvedValue(response([])) });

    expect(findFilter().exists()).toBe(false);
    expect(wrapper.emitted('ready')).toEqual([[false, [], true]]);
  });

  describe('when the query fails', () => {
    const error = new Error('boom');

    beforeEach(() => {
      createComponent({ handler: jest.fn() });

      return mockApollo.rejectQuery(getWorkforceHierarchiesQuery, error);
    });

    it('renders nothing and does not report it unavailable', () => {
      expect(findFilter().exists()).toBe(false);
      expect(wrapper.emitted('ready')).toBeUndefined();
    });

    it('reports the error to Sentry and emits it', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
      expect(wrapper.emitted('error')).toEqual([[error]]);
    });
  });

  describe('with a hierarchy', () => {
    beforeEach(() =>
      createLoadedComponent({
        handler: jest.fn().mockResolvedValue(response([hierarchy({ units })])),
        props: { value: [unitGid(1)] },
      }),
    );

    it('passes the units as a flat list', () => {
      expect(findFilter().props()).toMatchObject({
        loading: false,
        items: [
          { id: unitGid(1), name: 'Engineering', parentId: null },
          { id: unitGid(3), name: 'Platform', parentId: unitGid(1) },
          { id: unitGid(2), name: 'Sales', parentId: null },
        ],
      });
      expect(
        findFilter()
          .props('items')
          .map((item) => Object.keys(item)),
      ).toEqual(Array(3).fill(['id', 'name', 'parentId']));
    });

    it('passes the selected unit GIDs', () => {
      expect(findFilter().props('value')).toEqual([unitGid(1)]);
    });

    it('reports it available with the loaded units and a complete load once loaded', () => {
      const [[available, loaded, isComplete]] = wrapper.emitted('ready');

      expect(available).toBe(true);
      expect(loaded.map(({ id }) => id)).toEqual([unitGid(1), unitGid(3), unitGid(2)]);
      expect(isComplete).toBe(true);
    });

    it('emits the selected unit GIDs', () => {
      findFilter().vm.$emit('input', [unitGid(2)]);

      expect(wrapper.emitted('input')).toEqual([[[unitGid(2)]]]);
    });
  });

  describe('with several hierarchies', () => {
    it('merges their units into one list', async () => {
      await createLoadedComponent({
        handler: jest
          .fn()
          .mockResolvedValue(
            response([
              hierarchy({ id: 1, units: [unit(1, 'Alpha')] }),
              hierarchy({ id: 2, units: [unit(2, 'Beta')] }),
            ]),
          ),
      });

      expect(
        findFilter()
          .props('items')
          .map(({ name }) => name),
      ).toEqual(['Alpha', 'Beta']);
    });
  });

  describe('with more hierarchies than one page holds', () => {
    const names = () =>
      findFilter()
        .props('items')
        .map(({ name }) => name);

    it('loads the next page of hierarchies with its cursor', async () => {
      const handler = jest
        .fn()
        .mockResolvedValueOnce(
          response([hierarchy({ id: 1, units: [unit(1, 'Alpha')] })], { hasNextPage: true }),
        )
        .mockResolvedValueOnce(response([hierarchy({ id: 2, units: [unit(2, 'Beta')] })]));
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenCalledTimes(2);
      expect(handler).toHaveBeenNthCalledWith(2, { hierarchiesAfter: hierarchyCursor(1) });
      expect(names()).toEqual(['Alpha', 'Beta']);
    });

    it('pages the units of a hierarchy on a later page from the page cursor', async () => {
      const handler = jest
        .fn()
        .mockResolvedValueOnce(
          response([hierarchy({ id: 1, units: [unit(1, 'Alpha')] })], { hasNextPage: true }),
        )
        .mockResolvedValueOnce(
          response([hierarchy({ id: 2, units: [unit(2, 'Beta')], hasNextPage: true })]),
        )
        .mockResolvedValueOnce(response([hierarchy({ id: 2, units: [unit(3, 'Gamma', 2)] })]));
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenNthCalledWith(3, {
        hierarchiesFirst: 1,
        hierarchiesAfter: hierarchyCursor(1),
        unitsAfter: `cursor-${unitGid(2)}`,
      });
      expect(names()).toEqual(['Alpha', 'Beta', 'Gamma']);
    });

    it('stops when the cursor does not advance', async () => {
      const stuck = response([hierarchy({ units: [unit(1, 'Alpha')] })], { hasNextPage: true });
      const handler = jest.fn().mockResolvedValue(stuck);
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenCalledTimes(2);
      expect(names()).toEqual(['Alpha']);
      expect(readyReport()).toEqual([true, [unitGid(1)], true]);
    });

    it('stops after 10 pages and reports it', async () => {
      let page = 0;
      const handler = jest.fn().mockImplementation(() => {
        page += 1;
        return Promise.resolve(
          response([hierarchy({ id: page, units: [unit(page, `Unit ${page}`)] })], {
            hasNextPage: true,
          }),
        );
      });
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenCalledTimes(10);
      expect(names()).toHaveLength(10);
      expect(Sentry.captureException).toHaveBeenCalledWith(
        new Error('Workforce hierarchies span more than 10 pages'),
      );
      expect(readyReport()).toEqual([true, range(10), false]);
    });
  });

  describe('pagination', () => {
    it('loads every page of a hierarchy', async () => {
      const handler = jest
        .fn()
        .mockResolvedValueOnce(
          response([hierarchy({ units: [unit(1, 'First')], hasNextPage: true })]),
        )
        .mockResolvedValueOnce(response([hierarchy({ units: [unit(2, 'Second', 1)] })]));
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenCalledTimes(2);
      expect(handler).toHaveBeenNthCalledWith(1, {});
      expect(handler).toHaveBeenNthCalledWith(2, {
        hierarchiesFirst: 1,
        hierarchiesAfter: null,
        unitsAfter: `cursor-${unitGid(1)}`,
      });
      expect(findFilter().props('items')).toEqual([
        plain({ id: unitGid(1), name: 'First', parentId: null }),
        plain({ id: unitGid(2), name: 'Second', parentId: unitGid(1) }),
      ]);
    });

    it('requests only the hierarchy with more pages, with its own cursor', async () => {
      const first = response([
        hierarchy({ id: 1, units: [unit(1, 'A1')] }),
        hierarchy({ id: 2, units: [unit(5, 'B1')], hasNextPage: true }),
      ]);
      const handler = jest
        .fn()
        .mockResolvedValueOnce(first)
        .mockResolvedValueOnce(response([hierarchy({ id: 2, units: [unit(7, 'B2')] })]));
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenCalledTimes(2);
      expect(handler).toHaveBeenNthCalledWith(2, {
        hierarchiesFirst: 1,
        hierarchiesAfter: first.data.workforceHierarchies.edges[0].cursor,
        unitsAfter: `cursor-${unitGid(5)}`,
      });
      expect(
        findFilter()
          .props('items')
          .map(({ name }) => name),
      ).toEqual(['A1', 'B1', 'B2']);
    });

    it('stops when a later page returns a different hierarchy', async () => {
      const handler = jest
        .fn()
        .mockResolvedValueOnce(
          response([hierarchy({ id: 1, units: [unit(1, 'First')], hasNextPage: true })]),
        )
        .mockResolvedValueOnce(response([hierarchy({ id: 2, units: [unit(9, 'Other')] })]));
      await createLoadedComponent({ handler });

      expect(
        findFilter()
          .props('items')
          .map(({ name }) => name),
      ).toEqual(['First']);
    });

    it('stops when the cursor does not advance', async () => {
      const stuck = response([hierarchy({ units: [unit(1, 'First')], hasNextPage: true })]);
      const handler = jest.fn().mockResolvedValue(stuck);
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenCalledTimes(2);
      expect(readyReport()).toEqual([true, [unitGid(1)], true]);
    });

    it('stops after 20 pages and reports it', async () => {
      let page = 0;
      const handler = jest.fn().mockImplementation(() => {
        page += 1;
        return Promise.resolve(
          response([hierarchy({ units: [unit(page, `Unit ${page}`)], hasNextPage: true })]),
        );
      });
      await createLoadedComponent({ handler });

      expect(handler).toHaveBeenCalledTimes(20);
      expect(findFilter().props('items')).toHaveLength(20);
      expect(Sentry.captureException).toHaveBeenCalledWith(
        new Error('Workforce hierarchy gid://gitlab/Workforce::Hierarchy/1 has too many units'),
      );
      expect(readyReport()).toEqual([true, range(20), false]);
    });
  });
});
