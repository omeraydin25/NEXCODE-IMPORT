import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { TEST_HOST } from 'helpers/test_constants';
import FeatureLibraryUpgradeCta from '~/super_sidebar/components/feature_library/feature_library_upgrade_cta.vue';

describe('FeatureLibraryUpgradeCta', () => {
  let wrapper;

  const createWrapper = (cta) => {
    wrapper = shallowMountExtended(FeatureLibraryUpgradeCta, {
      propsData: { cta },
      stubs: { GlButton },
    });
  };

  const findButton = () => wrapper.findComponent(GlButton);

  describe('with an external URL', () => {
    const cta = { type: 'upgrade', text: 'Upgrade to Premium', url: 'https://example.com/upgrade' };

    beforeEach(() => createWrapper(cta));

    it('renders a confirm button that opens the CTA URL in a new tab', () => {
      expect(findButton().props('variant')).toBe('confirm');
      expect(findButton().attributes('href')).toBe(cta.url);
      expect(findButton().attributes('target')).toBe('_blank');
      expect(findButton().text()).toBe(cta.text);
    });

    it('emits click with the CTA type', () => {
      findButton().vm.$emit('click');

      expect(wrapper.emitted('click')).toEqual([[cta.type]]);
    });
  });

  describe('with a URL in GitLab', () => {
    const cta = {
      type: 'upgrade',
      text: 'Upgrade to Ultimate',
      url: `${TEST_HOST}/groups/my-group/-/billings`,
    };

    beforeEach(() => createWrapper(cta));

    it('opens the CTA URL in the same tab', () => {
      expect(findButton().attributes('href')).toBe(cta.url);
      expect(findButton().attributes('target')).toBeUndefined();
      expect(findButton().text()).toBe(cta.text);
    });
  });

  describe('with a URL in GitLab that asks for a new tab', () => {
    const cta = {
      type: 'migrate',
      text: 'Migrate to Enterprise Edition',
      url: '/help/update/convert_to_ee/_index.md#convert-to-enterprise-edition',
      new_tab: true,
    };

    beforeEach(() => createWrapper(cta));

    it('opens the CTA URL in a new tab', () => {
      expect(findButton().attributes('href')).toBe(cta.url);
      expect(findButton().attributes('target')).toBe('_blank');
    });
  });

  describe('with a Learn more CTA', () => {
    const cta = {
      type: 'learn_more',
      text: 'Learn more',
      aria_label: 'Learn more about registration features (opens in a new tab)',
      url: '/help/administration/settings/usage_statistics.md#registration-features-program',
      new_tab: true,
    };

    beforeEach(() => createWrapper(cta));

    it('renders a default button with an external link icon, opening in a new tab', () => {
      expect(findButton().props('variant')).toBe('default');
      expect(findButton().attributes('target')).toBe('_blank');
      expect(findButton().props('icon')).toBe('external-link');
    });

    it('uses the CTA accessible name', () => {
      expect(findButton().attributes('aria-label')).toBe(cta.aria_label);
    });
  });

  it('renders no icon or accessible name on other CTAs', () => {
    createWrapper({
      type: 'upgrade',
      text: 'Upgrade to Premium',
      url: 'https://example.com/upgrade',
    });

    expect(findButton().props('icon')).toBe('');
    expect(findButton().attributes('aria-label')).toBeUndefined();
  });
});
