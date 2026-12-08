import Vue from 'vue';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { pinia } from '~/pinia/instance';
import Translate from '~/vue_shared/translate';
import GeoSettingsApp from './components/app.vue';
import { useGeoSettings } from './store';

Vue.use(Translate);

export default () => {
  const el = document.getElementById('js-geo-settings-form');

  const {
    dataset: { sitesPath },
  } = el;

  useGeoSettings(pinia).setInitialState({ sitesPath });

  return initVueApp({
    el,
    name: 'GeoSettingsAppRoot',
    pinia,
    component: GeoSettingsApp,
  });
};
