import { mockGroupPermissions, mockGroupResources } from 'jest/vue_shared/access_tokens/mock_data';
import GranularResourcesList from './granular_resources_list.vue';

export default {
  component: GranularResourcesList,
  title: 'vue_shared/access_tokens/components/granular_resources_list',
};

const Template = (args, { argTypes }) => ({
  components: { GranularResourcesList },
  props: Object.keys(argTypes),
  template: '<granular-resources-list v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  scope: 'namespace',
  permissions: mockGroupPermissions,
  isFiltering: false,
  value: [],
};

export const WithSelectedResources = Template.bind({});
WithSelectedResources.args = {
  scope: 'namespace',
  permissions: mockGroupPermissions,
  isFiltering: false,
  value: mockGroupResources,
};

export const Filtering = Template.bind({});
Filtering.args = {
  scope: 'namespace',
  permissions: mockGroupPermissions.filter((p) => p.resource === 'project'),
  isFiltering: true,
  value: ['project'],
};
