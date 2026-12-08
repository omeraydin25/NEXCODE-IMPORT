// The checkbox label cap that lets long names truncate lives in the page bundle.
import '../../../../../../../app/assets/stylesheets/page_bundles/explore_analytics_dashboards.scss';
import WorkforceUnitPicker from './workforce_unit_picker.vue';

export default {
  component: WorkforceUnitPicker,
  title: 'ee/explore/analytics_dashboards/components/workforce_unit_picker',
};

const Template = (args, { argTypes }) => ({
  components: { WorkforceUnitPicker },
  props: Object.keys(argTypes),
  data() {
    return { selected: args.value };
  },
  template: `
    <div style="min-height: 32rem">
      <workforce-unit-picker v-bind="$props" :value="selected" @input="selected = $event" />
    </div>`,
});

const items = [
  { id: 'acme', name: 'Acme', parentId: null },
  { id: 'engineering', name: 'Engineering', parentId: 'acme' },
  { id: 'platform', name: 'Platform', parentId: 'engineering' },
  { id: 'product', name: 'Product Engineering', parentId: 'engineering' },
  { id: 'sales', name: 'Sales', parentId: 'acme' },
  { id: 'support', name: 'Customer Support', parentId: 'acme' },
  { id: 'finance', name: 'Finance', parentId: null },
];

// Top-level items start open and everything beneath them closed.
export const Default = Template.bind({});
Default.args = {
  items,
  value: [],
};

// Picked items are pinned in a Selected section and reach the page once the listbox closes.
// Everything beneath a pick shows ticked and locked, and its parents show a dash.
export const WithSelection = Template.bind({});
WithSelection.args = {
  ...Default.args,
  value: ['engineering', 'sales'],
};

// An item whose parent is not in the list is shown as a top-level item.
export const OrphanedItems = Template.bind({});
OrphanedItems.args = {
  ...Default.args,
  items: [...items, { id: 'lost', name: 'Parent not loaded', parentId: 'missing' }],
};

export const Loading = Template.bind({});
Loading.args = {
  ...Default.args,
  items: [],
  loading: true,
};

export const LongNames = Template.bind({});
LongNames.args = {
  ...Default.args,
  items: [
    { id: 'long', name: 'Platform engineering and developer productivity tooling', parentId: null },
    {
      id: 'longer',
      name: 'A child with an exceptionally long name to test truncation in the filter',
      parentId: 'long',
    },
    { id: 'short', name: 'Short name', parentId: 'long' },
  ],
};
