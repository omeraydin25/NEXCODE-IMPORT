import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { TYPENAME_GROUP, TYPENAME_PROJECT } from '~/graphql_shared/constants';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import WikiHistoryApp from './components/wiki_history_app.vue';
import { WIKI_CONTAINER_TYPE } from './constants';

export const mountWikiHistory = () => {
  const el = document.querySelector('#js-vue-wiki-history');

  if (!el) return false;

  const {
    containerId,
    containerType,
    pageSlug,
    pagePath,
    diffPath,
    templatesUrl,
    cloneSshUrl,
    cloneHttpUrl,
  } = el.dataset;

  const queryVariables =
    containerType === WIKI_CONTAINER_TYPE.GROUP
      ? { slug: pageSlug, namespaceId: convertToGraphQLId(TYPENAME_GROUP, containerId) }
      : { slug: pageSlug, projectId: convertToGraphQLId(TYPENAME_PROJECT, containerId) };

  Vue.use(VueApollo);
  const apolloProvider = new VueApollo({
    defaultClient: createDefaultClient(),
  });

  return initVueApp({
    el,
    name: 'WikiHistoryRoot',
    apolloProvider,
    provide: {
      queryVariables,
      pagePath,
      diffPath,
      templatesUrl,
      cloneSshUrl,
      cloneHttpUrl,
    },
    component: WikiHistoryApp,
  });
};
