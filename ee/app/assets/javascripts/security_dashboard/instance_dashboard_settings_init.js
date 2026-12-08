import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import ProjectManager from './settings/project_manager.vue';
import apolloProvider from './graphql/provider';

export default (el) => {
  if (!el) {
    return null;
  }

  const { isAuditor } = el.dataset;

  return initVueApp({
    el,
    name: 'SecurityDashboardSettingsRoot',
    apolloProvider,
    component: ProjectManager,
    props: {
      isAuditor: parseBoolean(isAuditor),
    },
  });
};
