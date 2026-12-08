import Vue from 'vue';
import VueRouter from 'vue-router';
import { pinia } from '~/pinia/instance';
import { useAccessTokens } from '../stores/access_tokens';
import AccessTokenStatistics from './access_token_statistics.vue';

Vue.use(VueRouter);

const createRouter = () =>
  new VueRouter({
    mode: 'abstract',
    routes: [{ path: '*', component: { render: () => null } }],
  });

export default {
  component: AccessTokenStatistics,
  title: 'vue_shared/access_tokens/components/access_token_statistics',
};

const createStoryWithStatistics = (statistics) => {
  return (args, { argTypes }) => {
    const store = useAccessTokens(pinia);
    store.statistics = statistics;

    return {
      components: { AccessTokenStatistics },
      props: Object.keys(argTypes),
      pinia,
      router: createRouter(),
      template: '<access-token-statistics v-bind="$props" />',
    };
  };
};

const defaultStats = [
  {
    title: 'Active tokens',
    tooltipTitle: 'Filter tokens for active tokens',
    value: 12,
    filters: [
      {
        type: 'state',
        value: {
          data: 'active',
          operator: '=',
        },
      },
    ],
  },
  {
    title: 'Expiring soon',
    tooltipTitle: 'Filter tokens expiring in less than two weeks',
    value: 3,
    filters: [
      {
        type: 'expires',
        value: {
          data: 'DATE_HOLDER',
          operator: '<',
        },
      },
    ],
  },
  {
    title: 'Revoked tokens',
    tooltipTitle: 'Filter tokens for revoked tokens',
    value: 5,
    filters: [
      {
        type: 'state',
        value: {
          data: 'revoked',
          operator: '=',
        },
      },
    ],
  },
];

export const Default = createStoryWithStatistics(defaultStats).bind({});
