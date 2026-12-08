import { mockGroupPermissions } from 'jest/vue_shared/access_tokens/mock_data';
import GranularResourcePanel from './granular_resource_panel.vue';

export default {
  component: GranularResourcePanel,
  title: 'vue_shared/access_tokens/components/granular_resource_panel',
};

const Template = (args, { argTypes }) => ({
  components: { GranularResourcePanel },
  props: Object.keys(argTypes),
  template: '<granular-resource-panel v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  activeBoundary: 'namespace',
  permissions: mockGroupPermissions,
  selectedResources: { namespace: [], user: [], instance: [] },
  isLoading: false,
};

export const WithSelections = Template.bind({});
WithSelections.args = {
  activeBoundary: 'namespace',
  permissions: mockGroupPermissions,
  selectedResources: { namespace: ['project', 'repository'], user: ['user'], instance: [] },
  isLoading: false,
};

export const Loading = Template.bind({});
Loading.args = {
  activeBoundary: 'namespace',
  permissions: [],
  selectedResources: { namespace: [], user: [], instance: [] },
  isLoading: true,
};
