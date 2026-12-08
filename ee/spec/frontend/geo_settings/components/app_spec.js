import { GlLoadingIcon } from '@gitlab/ui';
import Vue from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';

import PageHeading from '~/vue_shared/components/page_heading.vue';
import GeoSettingsApp from 'ee/geo_settings/components/app.vue';
import GeoSettingsForm from 'ee/geo_settings/components/geo_settings_form.vue';
import { useGeoSettings } from 'ee/geo_settings/store';

Vue.use(PiniaVuePlugin);

describe('GeoSettingsApp', () => {
  let wrapper;
  let pinia;
  let store;

  const createComponent = () => {
    wrapper = shallowMountExtended(GeoSettingsApp, {
      global: { plugins: [pinia] },
      stubs: {
        PageHeading,
      },
    });
  };

  const findGeoSettingsContainer = () => wrapper.findByTestId('geoSettingsContainer');
  const containsGeoSettingsForm = () => wrapper.findComponent(GeoSettingsForm).exists();
  const containsGlLoadingIcon = () => wrapper.findComponent(GlLoadingIcon).exists();

  describe('renders', () => {
    beforeEach(() => {
      pinia = createTestingPinia();
      store = useGeoSettings();
      createComponent();
    });

    it('the settings container', () => {
      expect(findGeoSettingsContainer().exists()).toBe(true);
    });

    it('header text', () => {
      expect(findGeoSettingsContainer().text()).toContain('Geo Settings');
    });

    describe('when not loading', () => {
      it('Geo Settings Form', () => {
        expect(containsGeoSettingsForm()).toBe(true);
      });

      it('not GlLoadingIcon', () => {
        expect(containsGlLoadingIcon()).toBe(false);
      });
    });

    describe('when loading', () => {
      beforeEach(() => {
        store.isLoading = true;
      });

      it('not Geo Settings Form', () => {
        expect(containsGeoSettingsForm()).toBe(false);
      });

      it('GlLoadingIcon', () => {
        expect(containsGlLoadingIcon()).toBe(true);
      });
    });
  });

  describe('onCreate', () => {
    beforeEach(() => {
      pinia = createTestingPinia();
      store = useGeoSettings();
      createComponent();
    });

    it('calls fetchGeoSettings', () => {
      expect(store.fetchGeoSettings).toHaveBeenCalledTimes(1);
    });
  });
});
