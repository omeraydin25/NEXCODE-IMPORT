import { pinia } from '~/pinia/instance';
import AccessTokenTable from './access_token_table.vue';

const mockTokens = [
  {
    id: 1,
    name: 'Production Deploy Key',
    description: 'Automated runner token for production deploys',
    scopes: ['api', 'read_repository'],
    createdAt: '2025-01-10T10:00:00.000Z',
    lastUsedAt: '2025-11-20T14:30:00.000Z',
    expiresAt: new Date(Date.now() + 365 * 86400000).toISOString().split('T')[0],
    active: true,
    revoked: false,
  },
  {
    id: 2,
    name: 'Expiring Token',
    description: 'Temporary dev integration token',
    scopes: ['read_api'],
    createdAt: '2025-10-01T08:00:00.000Z',
    lastUsedAt: '2025-11-25T09:00:00.000Z',
    expiresAt: new Date(Date.now() + 5 * 86400000).toISOString().split('T')[0],
    active: true,
    revoked: false,
  },
  {
    id: 3,
    name: 'Revoked Migration Token',
    description: 'One-off migration script token',
    scopes: ['read_user', 'read_repository'],
    createdAt: '2024-05-12T12:00:00.000Z',
    lastUsedAt: '2024-06-01T15:20:00.000Z',
    expiresAt: new Date(Date.now() - 365 * 86400000).toISOString().split('T')[0],
    active: false,
    revoked: true,
  },
];

export default {
  component: AccessTokenTable,
  title: 'vue_shared/access_tokens/components/access_token_table',
  parameters: {
    a11y: {
      config: {
        rules: [
          // Disables 'empty-table-header' and 'button-name' axe rules due to the table's empty
          // options column header and icon-only disclosure dropdown button.
          { id: 'empty-table-header', enabled: false },
          { id: 'button-name', enabled: false },
        ],
      },
    },
  },
};

const Template = (args, { argTypes }) => ({
  components: { AccessTokenTable },
  props: Object.keys(argTypes),
  pinia,
  provide: {
    accessTokenMaxDate: null,
    accessTokenMinDate: null,
  },
  template: '<access-token-table v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  busy: false,
  tokens: mockTokens,
};

export const Empty = Template.bind({});
Empty.args = {
  busy: false,
  tokens: [],
};

export const Busy = Template.bind({});
Busy.args = {
  busy: true,
  tokens: mockTokens,
};
