import { mount } from '@vue/test-utils';
import Vue, { nextTick } from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import GeoSettingsForm from 'ee/geo_settings/components/geo_settings_form.vue';
import { useGeoSettings } from 'ee/geo_settings/store';
import { visitUrl } from '~/lib/utils/url_utility';
import { STRING_OVER_255, MOCK_SITES_PATH } from '../mock_data';

Vue.use(PiniaVuePlugin);

jest.mock('~/lib/utils/url_utility', () => ({
  visitUrl: jest.fn().mockName('visitUrlMock'),
}));

describe('GeoSettingsForm', () => {
  let wrapper;
  let pinia;
  let store;

  const createStore = ({ stubActions = true } = {}) => {
    pinia = createTestingPinia({ stubActions });
    store = useGeoSettings();
    store.sitesPath = MOCK_SITES_PATH;
  };

  const createComponent = () => {
    wrapper = mount(GeoSettingsForm, {
      global: { plugins: [pinia] },
    });
  };

  const findGeoSettingsTimeoutField = () => wrapper.find('#settings-timeout-field');
  const findGeoSettingsAllowedIpField = () => wrapper.find('#settings-allowed-ip-field');
  const findGeoSettingsSaveButton = () =>
    wrapper.findComponent('[data-testid="settingsSaveButton"]');
  const findGeoSettingsCancelButton = () =>
    wrapper.findComponent('[data-testid="settingsCancelButton"]');
  const findErrorMessage = () => wrapper.find('.invalid-feedback');

  describe('template', () => {
    beforeEach(() => {
      createStore();
      createComponent();
    });

    it('renders Geo Site Form Name Field', () => {
      expect(findGeoSettingsTimeoutField().exists()).toBe(true);
    });

    it('renders Geo Site Form Url Field', () => {
      expect(findGeoSettingsAllowedIpField().exists()).toBe(true);
    });

    describe('Save Button', () => {
      describe('with errors on form', () => {
        beforeEach(() => {
          store.formErrors.timeout = 'error';
        });

        it('disables button', () => {
          expect(findGeoSettingsSaveButton().attributes('aria-disabled')).toBe('true');
        });
      });

      describe('with no errors on form', () => {
        it('does not disable button', () => {
          expect(findGeoSettingsSaveButton().attributes('aria-disabled')).toBeUndefined();
        });
      });
    });
  });

  describe('methods', () => {
    beforeEach(() => {
      createStore();
      createComponent();
    });

    describe('save button', () => {
      it('calls updateGeoSettings when clicked', () => {
        findGeoSettingsSaveButton().vm.$emit('click');
        expect(store.updateGeoSettings).toHaveBeenCalledTimes(1);
      });
    });

    describe('form fields', () => {
      it('writes timeout and allowedIp changes to the store', async () => {
        findGeoSettingsTimeoutField().setValue(30);
        findGeoSettingsAllowedIpField().setValue('1.1.1.1');
        await nextTick();

        expect(store.timeout).toBe(30);
        expect(store.allowedIp).toBe('1.1.1.1');
      });
    });

    describe('cancel button', () => {
      it('calls visitUrl when clicked', () => {
        findGeoSettingsCancelButton().vm.$emit('click');
        expect(visitUrl).toHaveBeenCalledWith(MOCK_SITES_PATH);
      });
    });
  });

  describe('errors', () => {
    describe.each`
      data    | showError | errorMessage
      ${null} | ${true}   | ${"Connection timeout can't be blank"}
      ${''}   | ${true}   | ${"Connection timeout can't be blank"}
      ${0}    | ${true}   | ${'Connection timeout should be between 1-120'}
      ${121}  | ${true}   | ${'Connection timeout should be between 1-120'}
      ${10}   | ${false}  | ${null}
    `(`Timeout Field`, ({ data, showError, errorMessage }) => {
      beforeEach(async () => {
        createStore({ stubActions: false });
        createComponent();
        findGeoSettingsTimeoutField().setValue(data);
        findGeoSettingsTimeoutField().trigger('blur');
        await nextTick();
      });

      it(`${showError ? 'shows' : 'hides'} error when data is ${data}`, () => {
        expect(findGeoSettingsTimeoutField().classes('is-invalid')).toBe(showError);
        if (showError) {
          expect(findErrorMessage().text()).toBe(errorMessage);
        }
      });
    });

    describe.each`
      data               | showError | errorMessage
      ${null}            | ${true}   | ${"Allowed Geo IP can't be blank"}
      ${''}              | ${true}   | ${"Allowed Geo IP can't be blank"}
      ${STRING_OVER_255} | ${true}   | ${'Allowed Geo IP should be between 1 and 255 characters'}
      ${'asdf'}          | ${true}   | ${'Allowed Geo IP should contain valid IP addresses'}
      ${'1.1.1.1, asdf'} | ${true}   | ${'Allowed Geo IP should contain valid IP addresses'}
      ${'asdf, 1.1.1.1'} | ${true}   | ${'Allowed Geo IP should contain valid IP addresses'}
      ${'1.1.1.1'}       | ${false}  | ${null}
      ${'::/0'}          | ${false}  | ${null}
      ${'1.1.1.1, ::/0'} | ${false}  | ${null}
    `(`Allowed Geo IP Field`, ({ data, showError, errorMessage }) => {
      beforeEach(async () => {
        createStore({ stubActions: false });
        createComponent();
        findGeoSettingsAllowedIpField().setValue(data);
        findGeoSettingsAllowedIpField().trigger('blur');
        await nextTick();
      });

      it(`${showError ? 'shows' : 'hides'} error when data is ${data}`, () => {
        expect(findGeoSettingsAllowedIpField().classes('is-invalid')).toBe(showError);
        if (showError) {
          expect(findErrorMessage().text()).toBe(errorMessage);
        }
      });
    });
  });
});
