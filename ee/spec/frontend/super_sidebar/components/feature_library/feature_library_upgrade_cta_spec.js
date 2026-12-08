import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import HandRaiseLeadButton from 'ee/hand_raise_leads/hand_raise_lead/components/hand_raise_lead_button.vue';
import FeatureLibraryUpgradeCtaEE from 'ee/super_sidebar/components/feature_library/feature_library_upgrade_cta.vue';
import FeatureLibraryUpgradeCta from '~/super_sidebar/components/feature_library/feature_library_upgrade_cta.vue';

describe('FeatureLibraryUpgradeCtaEE', () => {
  let wrapper;

  const createWrapper = (cta) => {
    wrapper = shallowMountExtended(FeatureLibraryUpgradeCtaEE, {
      propsData: { cta },
    });
  };

  const findHandRaiseLeadButton = () => wrapper.findComponent(HandRaiseLeadButton);
  const findCeCta = () => wrapper.findComponent(FeatureLibraryUpgradeCta);

  describe('with a hand raise lead payload', () => {
    const cta = {
      type: 'talk_to_sales',
      text: 'Talk to sales',
      hand_raise_lead: {
        glm_content: 'feature_catalog_premium',
        cta_tracking: {
          action: 'click_button',
          label: 'feature_catalog_talk_to_sales',
          property: 'premium',
        },
      },
    };

    beforeEach(() => createWrapper(cta));

    it('renders the hand raise lead button with the payload', () => {
      expect(findHandRaiseLeadButton().props()).toMatchObject({
        buttonText: cta.text,
        buttonAttributes: { variant: 'confirm' },
        glmContent: cta.hand_raise_lead.glm_content,
        ctaTracking: cta.hand_raise_lead.cta_tracking,
      });
      expect(findCeCta().exists()).toBe(false);
    });

    it('emits click with the CTA type', () => {
      findHandRaiseLeadButton().vm.$emit('click');

      expect(wrapper.emitted('click')).toEqual([[cta.type]]);
    });
  });

  describe('without a hand raise lead payload', () => {
    const cta = { type: 'upgrade', text: 'Upgrade to Premium', url: 'https://example.com/upgrade' };

    beforeEach(() => createWrapper(cta));

    it('renders the CE button with the CTA', () => {
      expect(findCeCta().props('cta')).toEqual(cta);
      expect(findHandRaiseLeadButton().exists()).toBe(false);
    });

    it('emits click with the CTA type', () => {
      findCeCta().vm.$emit('click', cta.type);

      expect(wrapper.emitted('click')).toEqual([[cta.type]]);
    });
  });
});
