import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import SecurityInventoryApp from 'ee/security_inventory/components/app.vue';
import BlsaWhatsNewSpotlight from 'ee/vue_shared/components/blsa_whats_new_spotlight.vue';

describe('SecurityInventoryApp', () => {
  let wrapper;

  const createComponent = ({ provide = {} } = {}) => {
    wrapper = shallowMountExtended(SecurityInventoryApp, {
      provide: {
        canAdminRootGroup: false,
        showBlsaSpotlight: false,
        ...provide,
      },
    });
  };

  const findBlsaSpotlight = () => wrapper.findComponent(BlsaWhatsNewSpotlight);

  describe('BLSA spotlight', () => {
    it('renders it when showBlsaSpotlight is true', () => {
      createComponent({ provide: { showBlsaSpotlight: true } });

      expect(findBlsaSpotlight().exists()).toBe(true);
    });

    it('does not render it when showBlsaSpotlight is false', () => {
      createComponent({ provide: { showBlsaSpotlight: false } });

      expect(findBlsaSpotlight().exists()).toBe(false);
    });

    it('passes canAdminRootGroup through as canAct', () => {
      createComponent({ provide: { showBlsaSpotlight: true, canAdminRootGroup: true } });

      expect(findBlsaSpotlight().props('canAct')).toBe(true);
    });
  });
});
