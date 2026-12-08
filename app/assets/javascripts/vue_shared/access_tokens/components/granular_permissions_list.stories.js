import {
  mockGroupPermissions,
  mockGroupResources,
  mockUserPermissions,
  mockUserResources,
} from 'jest/vue_shared/access_tokens/mock_data';
import GranularPermissionsList from './granular_permissions_list.vue';

export default {
  component: GranularPermissionsList,
  title: 'vue_shared/access_tokens/components/granular_permissions_list',
};

const Template = (args, { argTypes }) => ({
  components: { GranularPermissionsList },
  props: Object.keys(argTypes),
  template: '<granular-permissions-list v-bind="$props" />',
});

export const NamespaceScope = Template.bind({});
NamespaceScope.args = {
  scope: 'namespace',
  permissions: mockGroupPermissions,
  selectedResources: mockGroupResources,
  value: ['read_project'],
};

export const UserScope = Template.bind({});
UserScope.args = {
  scope: 'user',
  permissions: mockUserPermissions,
  selectedResources: mockUserResources,
  value: ['read_user'],
};
