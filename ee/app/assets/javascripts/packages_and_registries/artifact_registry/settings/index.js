import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { convertObjectPropsToCamelCase } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import App from './app.vue';

Vue.use(VueApollo);

export const initArtifactRegistrySettings = () => {
  const el = document.getElementById('js-artifact-registry-settings');

  if (!el) return false;

  const {
    dataset: { appData },
  } = el;
  const { organizationGid, clientBaseUrl, gitlabComSubscriptions, supportUrl } =
    convertObjectPropsToCamelCase(JSON.parse(appData));

  const apolloProvider = new VueApollo({ defaultClient: createDefaultClient() });

  return initVueApp({
    el,
    name: 'ArtifactRegistrySettingsRoot',
    apolloProvider,
    provide: {
      organizationGid,
      organizationId: String(getIdFromGraphQLId(organizationGid)),
      clientBaseUrl,
    },
    props: {
      gitlabComSubscriptions,
      supportUrl,
      subscriptionsUrl: gon.subscriptions_url,
    },
    component: App,
  });
};
