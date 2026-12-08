import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import initGroupLinkRoleSelector from 'ee/group_links/group_link_role_selector';
import GroupSelect from './components/group_select.vue';

export default () => {
  const el = document.getElementById('js-ldap-groups-select');
  const providerElement = document.getElementById('ldap_group_link_provider');

  if (!el) {
    return null;
  }

  return initVueApp({
    el,
    name: 'GroupSelectRoot',
    component: GroupSelect,
    props: { providerElement },
  });
};

initGroupLinkRoleSelector();
