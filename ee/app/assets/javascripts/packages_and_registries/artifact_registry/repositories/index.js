import { convertObjectPropsToCamelCase } from '@gitlab/frontend-utils';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { observable } from '~/lib/utils/observable';
import { injectVueAppBreadcrumbs } from '~/lib/utils/breadcrumbs';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { typePolicies } from '../graphql/cache_config';
import { createRouter } from '../router';
import { isReadOnlyStatus } from '../utils';
import App from './app.vue';
import ArtifactRegistryBreadcrumbs from './artifact_registry_breadcrumbs.vue';

Vue.use(VueApollo);

export const initArtifactRegistryRepositories = () => {
  const el = document.getElementById('js-artifact-registry-repositories');

  if (!el) return false;

  const {
    dataset: { appData },
  } = el;
  const {
    organizationGid,
    slug,
    basePath,
    clientBaseUrl,
    organizationAccessPath,
    registryStatus,
    gitlabComSubscriptions,
    supportUrl,
  } = convertObjectPropsToCamelCase(JSON.parse(appData));

  const apolloProvider = new VueApollo({
    defaultClient: createDefaultClient({}, { cacheConfig: { typePolicies } }),
  });

  // The artifact and version segments are both addressed by opaque ids, so each page publishes
  // the name it resolves into its own slot and the trail and the title render those instead.
  const breadCrumbState = observable('artifact_registry_breadcrumb', {
    artifactName: '',
    versionName: '',
    manifestName: '',
    updateArtifactName(value) {
      this.artifactName = value;
    },
    updateVersionName(value) {
      this.versionName = value;
    },
    updateManifestName(value) {
      this.manifestName = value;
    },
  });

  const router = createRouter(basePath, breadCrumbState);

  injectVueAppBreadcrumbs(router, ArtifactRegistryBreadcrumbs, apolloProvider);

  return initVueApp({
    el,
    name: 'ArtifactRegistryRepositoriesRoot',
    router,
    apolloProvider,
    provide: {
      breadCrumbState,
      organizationGid,
      slug,
      clientBaseUrl,
      organizationAccessPath,
      registryStatus,
      isRegistryReadOnly: isReadOnlyStatus(registryStatus),
    },
    props: {
      gitlabComSubscriptions,
      supportUrl,
      subscriptionsUrl: gon.subscriptions_url,
    },
    component: App,
  });
};
