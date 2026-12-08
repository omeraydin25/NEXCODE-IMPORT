import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import createDefaultClient from '~/lib/graphql';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import OrganizationAccessApp from './components/organization_access_app.vue';
import OrganizationAccessResourceApp from './components/resource_access_app.vue';
import { RESOURCE_ARTIFACT_REGISTRY } from './constants';
import { cacheConfig } from './graphql/cache_config';
import { mockResolvers } from './graphql/mock_resolvers';

Vue.use(VueApollo);

const createApolloProvider = () =>
  new VueApollo({ defaultClient: createDefaultClient(mockResolvers, { cacheConfig }) });

export const initOrganizationAccess = () => {
  const el = document.getElementById('js-organization-access');

  if (!el) return false;

  const { organizationPath } = el.dataset;

  return initVueApp({
    el,
    name: 'OrganizationAccessRoot',
    component: OrganizationAccessApp,
    apolloProvider: createApolloProvider(),
    props: { organizationPath },
  });
};

export const initOrganizationAccessArtifactRegistry = () => {
  const el = document.getElementById('js-organization-access-artifact-registry');

  if (!el) return false;

  const { organizationGid, canInviteMembers } = el.dataset;

  return initVueApp({
    el,
    name: 'OrganizationAccessArtifactRegistryRoot',
    component: OrganizationAccessResourceApp,
    apolloProvider: createApolloProvider(),
    provide: {
      organizationGid,
      canInviteMembers: parseBoolean(canInviteMembers),
    },
    props: { resourceKey: RESOURCE_ARTIFACT_REGISTRY },
  });
};
