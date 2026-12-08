import { pinia } from '~/pinia/instance';
import AccessTokenForm from './access_token_form.vue';

const availableScopes = [
  { value: 'api', text: 'api (Grants complete read/write access to the scoped API)' },
  { value: 'read_api', text: 'read_api (Grants read access to the API)' },
  { value: 'read_user', text: 'read_user (Grants read-only access to user profile)' },
  { value: 'read_repository', text: 'read_repository (Grants read access to repositories)' },
  {
    value: 'write_repository',
    text: 'write_repository (Grants read and write access to repositories)',
  },
  { value: 'read_registry', text: 'read_registry (Grants read access to container registry)' },
];

export default {
  component: AccessTokenForm,
  title: 'vue_shared/access_tokens/components/access_token_form',
};

const tomorrow = new Date(Date.now() + 86400000).toISOString().split('T')[0];
const oneMonthFromNow = new Date(Date.now() + 30 * 86400000).toISOString().split('T')[0];

const Template = (args, { argTypes }) => ({
  components: { AccessTokenForm },
  props: Object.keys(argTypes),
  pinia,
  provide: {
    accessTokenMaxDate: args.accessTokenMaxDate ?? null,
    accessTokenMinDate: args.accessTokenMinDate ?? tomorrow,
    accessTokenAvailableScopes: availableScopes,
    accessTokenTableUrl: '/-/user_settings/personal_access_tokens',
  },
  template: '<access-token-form v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  name: '',
  description: '',
  scopes: [],
};

export const Prefilled = Template.bind({});
Prefilled.args = {
  name: 'CI automation token',
  description: 'Used by automated deployment pipelines',
  scopes: ['read_repository', 'read_api'],
};

export const WithMaxExpirationDate = Template.bind({});
WithMaxExpirationDate.args = {
  name: 'Expiring token',
  description: 'Subject to company maximum expiration policy',
  scopes: ['read_user'],
  accessTokenMaxDate: oneMonthFromNow,
  accessTokenMinDate: tomorrow,
};
