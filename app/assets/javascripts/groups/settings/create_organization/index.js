import VueApollo from 'vue-apollo';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import GroupSettingsCreateOrganization from './components/app.vue';

export const initGroupSettingsCreateOrganizations = () => {
  const el = document.getElementById('js-group-settings-create-organization');

  if (!el) return false;

  const {
    dataset: { appData },
  } = el;
  const { groupFullPath, groupGid, groupOrganization } = convertObjectPropsToCamelCase(
    JSON.parse(appData),
  );

  const apolloProvider = new VueApollo({
    defaultClient: createDefaultClient(),
  });

  return initVueApp({
    el,
    name: 'GroupSettingsCreateOrganizationRoot',
    apolloProvider,
    component: GroupSettingsCreateOrganization,
    props: { groupFullPath, groupGid, groupOrganization },
  });
};
