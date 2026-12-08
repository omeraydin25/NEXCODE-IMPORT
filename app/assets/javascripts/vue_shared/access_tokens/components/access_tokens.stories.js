import MockAdapter from 'axios-mock-adapter';
import Vue from 'vue';
import VueRouter from 'vue-router';
import axios from '~/lib/utils/axios_utils';
import { pinia } from '~/pinia/instance';
import AccessTokens from './access_tokens.vue';

Vue.use(VueRouter);

const createRouter = () =>
  new VueRouter({
    mode: 'abstract',
    routes: [{ path: '*', component: { render: () => null } }],
  });

const mockTokens = [
  {
    id: 1,
    name: 'Personal access token',
    description: 'Access token description',
    scopes: ['api', 'read_user'],
    createdAt: '2025-01-10T10:00:00.000Z',
    lastUsedAt: '2025-11-20T14:30:00.000Z',
    expiresAt: new Date(Date.now() + 365 * 86400000).toISOString().split('T')[0],
    active: true,
    revoked: false,
  },
];

export default {
  component: AccessTokens,
  title: 'vue_shared/access_tokens/components/access_tokens',
  parameters: {
    a11y: {
      config: {
        rules: [
          // Disables 'empty-table-header' and 'button-name' axe rules due to the nested table's
          // empty options column header and icon-only disclosure dropdown button.
          { id: 'empty-table-header', enabled: false },
          { id: 'button-name', enabled: false },
        ],
      },
    },
  },
};

const Template = (args, { argTypes }) => ({
  components: { AccessTokens },
  props: Object.keys(argTypes),
  pinia,
  router: createRouter(),
  provide: {
    accessTokenCreate: '/api/v4/tokens/:id',
    accessTokenRevoke: '/api/v4/tokens/:id',
    accessTokenRotate: '/api/v4/tokens/:id/rotate',
    accessTokenShow: '/api/v4/tokens/:id',
    accessTokenMaxDate: null,
    accessTokenMinDate: new Date(Date.now() + 86400000).toISOString().split('T')[0],
    accessTokenAvailableScopes: [
      { value: 'api', text: 'api' },
      { value: 'read_user', text: 'read_user' },
    ],
    accessTokenTableUrl: '/-/user_settings/personal_access_tokens',
  },
  created() {
    this.mock = new MockAdapter(axios, { onNoMatch: 'passthrough' });
    this.mock.onGet(/\/api\/.*\/users\/1/).reply(200, {
      id: 1,
      name: 'Jane Doe',
      username: 'janedoe',
      avatar_url: 'https://gitlab.com/uploads/-/system/user/avatar/1/avatar.png',
    });
    this.mock.onGet('/api/v4/tokens/1').reply(200, mockTokens, {
      'x-per-page': '20',
      'x-total': '1',
      'x-page': '1',
      'x-total-pages': '1',
    });
  },
  beforeUnmount() {
    this.mock.restore();
  },
  template: '<access-tokens v-bind="$props" />',
});

export const Default = Template.bind({});
Default.args = {
  id: 1,
  showAvatar: false,
};

export const WithAvatar = Template.bind({});
WithAvatar.args = {
  id: 1,
  showAvatar: true,
};
