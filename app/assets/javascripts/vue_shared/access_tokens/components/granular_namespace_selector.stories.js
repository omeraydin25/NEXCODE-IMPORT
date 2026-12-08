import { mockGroups, mockProjects } from 'jest/vue_shared/access_tokens/mock_data';
import GranularNamespaceSelector from './granular_namespace_selector.vue';

export default {
  component: GranularNamespaceSelector,
  title: 'vue_shared/access_tokens/components/granular_namespace_selector',
};

const Template = (args, { argTypes }) => ({
  components: { GranularNamespaceSelector },
  props: Object.keys(argTypes),
  template: '<granular-namespace-selector v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  groups: mockGroups,
  projects: mockProjects,
  value: [],
  isLoading: false,
  error: '',
  title: 'Group or project',
  searchHint: '',
};

export const WithSelections = Template.bind({});
WithSelections.args = {
  groups: mockGroups,
  projects: mockProjects,
  value: [mockProjects[0], mockGroups[0]],
  isLoading: false,
  error: '',
  title: 'Group or project',
  searchHint: 'Select at least one group or project to grant access to.',
};

export const Loading = Template.bind({});
Loading.args = {
  groups: [],
  projects: [],
  value: [],
  isLoading: true,
  error: '',
  title: 'Group or project',
  searchHint: '',
};

export const WithError = Template.bind({});
WithError.args = {
  groups: mockGroups,
  projects: mockProjects,
  value: [],
  isLoading: false,
  error: 'You must select at least one namespace.',
  title: 'Group or project',
  searchHint: '',
};
