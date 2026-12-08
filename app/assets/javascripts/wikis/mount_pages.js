import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import createDefaultClient from '~/lib/graphql';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import WikiPagesApp from './components/wiki_pages_app.vue';
import projectWikiPagesQuery from './graphql/wiki_pages.query.graphql';

export const mountWikiPages = ({ wikiPagesQuery = projectWikiPagesQuery } = {}) => {
  const el = document.querySelector('#js-vue-wiki-pages');

  if (!el) return false;

  const {
    containerFullPath,
    wikiBasePath,
    pagesUrl,
    newPageUrl,
    templatesUrl,
    cloneSshUrl,
    cloneHttpUrl,
    sortDirection,
    canCreate,
  } = el.dataset;

  Vue.use(VueApollo);
  const apolloProvider = new VueApollo({
    defaultClient: createDefaultClient(),
  });

  return initVueApp({
    el,
    name: 'WikiPagesRoot',
    apolloProvider,
    provide: {
      wikiPagesQuery,
      containerFullPath,
      wikiBasePath,
      pagesUrl,
      newPageUrl,
      templatesUrl,
      cloneSshUrl,
      cloneHttpUrl,
      sortDirection,
      canCreate: parseBoolean(canCreate),
    },
    component: WikiPagesApp,
  });
};
