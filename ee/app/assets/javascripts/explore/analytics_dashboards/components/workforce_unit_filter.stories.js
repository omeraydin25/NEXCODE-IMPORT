import createMockApollo from 'helpers/mock_apollo_helper';
// The checkbox label cap that lets long names truncate lives in the page bundle.
import '../../../../../../../app/assets/stylesheets/page_bundles/explore_analytics_dashboards.scss';
import getWorkforceHierarchiesQuery from '../graphql/workforce_hierarchies.query.graphql';
import WorkforceUnitFilter from './workforce_unit_filter.vue';

export default {
  component: WorkforceUnitFilter,
  title: 'ee/explore/analytics_dashboards/components/workforce_unit_filter',
};

const unitGid = (id) => `gid://gitlab/Workforce::Unit/${id}`;
const unit = (id, name, parentId = null) => ({
  __typename: 'WorkforceUnit',
  id: unitGid(id),
  name,
  parentId: parentId && unitGid(parentId),
});

const respondWith = (units) => () =>
  Promise.resolve({
    data: {
      workforceHierarchies: {
        pageInfo: { __typename: 'PageInfo', hasNextPage: false, endCursor: null },
        nodes: [
          {
            __typename: 'WorkforceHierarchy',
            id: 'gid://gitlab/Workforce::Hierarchy/1',
            units: {
              __typename: 'WorkforceUnitConnection',
              nodes: units,
              pageInfo: { __typename: 'PageInfo', hasNextPage: false, endCursor: null },
            },
          },
        ],
      },
    },
  });

const Template = (args, { argTypes }) => ({
  components: { WorkforceUnitFilter },
  apolloProvider: createMockApollo([[getWorkforceHierarchiesQuery, args.requestHandler]]),
  props: Object.keys(argTypes),
  data() {
    return { selected: args.value };
  },
  template: `
    <div style="min-height: 32rem">
      <workforce-unit-filter :value="selected" @input="selected = $event" />
    </div>`,
});

const units = [
  unit(1, 'Acme'),
  unit(2, 'Engineering', 1),
  unit(3, 'Platform', 2),
  unit(4, 'Product Engineering', 2),
  unit(5, 'Sales', 1),
  unit(6, 'Customer Support', 1),
  unit(7, 'Finance'),
];

export const Default = Template.bind({});
Default.args = {
  requestHandler: respondWith(units),
  value: [],
};

export const WithSelection = Template.bind({});
WithSelection.args = {
  ...Default.args,
  value: [unitGid(2), unitGid(5)],
};
