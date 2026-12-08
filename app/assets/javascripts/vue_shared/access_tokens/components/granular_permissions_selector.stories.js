import createMockApollo from 'helpers/mock_apollo_helper';
import { mockAccessTokenPermissionsQueryResponse } from 'jest/vue_shared/access_tokens/mock_data';
import getAccessTokenPermissions from '../graphql/get_access_token_permissions.query.graphql';
import GranularPermissionsSelector from './granular_permissions_selector.vue';

export default {
  component: GranularPermissionsSelector,
  title: 'vue_shared/access_tokens/components/granular_permissions_selector',
};

const Template = (args, { argTypes }) => ({
  components: { GranularPermissionsSelector },
  props: Object.keys(argTypes),
  apolloProvider: createMockApollo([
    [getAccessTokenPermissions, () => Promise.resolve(mockAccessTokenPermissionsQueryResponse)],
  ]),
  template: '<granular-permissions-selector v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  value: { namespace: [], user: [], instance: [] },
  error: '',
};

export const WithPreselectedPermissions = Template.bind({});
WithPreselectedPermissions.args = {
  value: {
    namespace: ['read_project', 'write_project'],
    user: ['read_user'],
    instance: [],
  },
  error: '',
};

export const WithError = Template.bind({});
WithError.args = {
  value: { namespace: [], user: [], instance: [] },
  error: 'Please select at least one permission.',
};
