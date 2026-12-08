import { GlCard, GlLink } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import WhatsNext from 'ee/security_configuration/components/enable_scanners_wizard/whats_next.vue';

describe('EnableScannersWhatsNext', () => {
  let wrapper;

  const createComponent = ({ canReadSecrets = true } = {}) => {
    wrapper = shallowMountExtended(WhatsNext, {
      provide: {
        groupFullPath: 'my-group/sub-group',
        canReadSecrets,
      },
      stubs: { GlCard },
    });
  };

  const findCard = (testId) => wrapper.findByTestId(testId);
  const findCardLink = (testId) => findCard(testId).findComponent(GlLink);

  beforeEach(() => {
    createComponent();
  });

  it('renders the heading and intro', () => {
    expect(wrapper.find('h2').text()).toBe("What's next?");
    expect(wrapper.find('p').text()).toBe('A few things worth doing while the rollout finishes.');
  });

  describe('scanner coverage card', () => {
    it('renders its title and text', () => {
      expect(findCard('scanner-coverage-card').find('h3').text()).toBe('Check scanner coverage');
      expect(findCard('scanner-coverage-card').text()).toContain(
        "Each capability acts on its scanner's findings, so it has nothing to work on where that scanner isn't running.",
      );
    });

    it("links to the group's Scanners tab", () => {
      expect(findCardLink('scanner-coverage-card').text()).toBe('Review scanner coverage');
      expect(findCardLink('scanner-coverage-card').attributes('href')).toBe(
        '/groups/my-group/sub-group/-/security/configuration?tab=scanners',
      );
    });
  });

  describe('vulnerability report card', () => {
    it('renders its title and text', () => {
      expect(findCard('vulnerability-report-card').find('h3').text()).toBe(
        "Check what's left by hand",
      );
      expect(findCard('vulnerability-report-card').text()).toContain(
        'Anything below a severity floor, or waiting on an on-demand capability, can be run from the vulnerability report.',
      );
    });

    it("links to the group's vulnerability report", () => {
      expect(findCardLink('vulnerability-report-card').text()).toBe('Open vulnerability report');
      expect(findCardLink('vulnerability-report-card').attributes('href')).toBe(
        '/groups/my-group/sub-group/-/security/vulnerabilities',
      );
    });
  });

  describe('secrets manager card', () => {
    it('renders its title and text', () => {
      expect(findCard('secrets-manager-card').find('h3').text()).toBe(
        'Secure your sensitive information',
      );
      expect(findCard('secrets-manager-card').text()).toContain(
        'Use Secrets Manager to store your sensitive credentials, and then safely use them in your processes.',
      );
    });

    it("links to the group's secrets manager", () => {
      expect(findCardLink('secrets-manager-card').text()).toBe('Go to Secrets Manager');
      expect(findCardLink('secrets-manager-card').attributes('href')).toBe(
        '/groups/my-group/sub-group/-/secrets',
      );
    });

    describe('without access to secrets', () => {
      it('hides the card', () => {
        createComponent({ canReadSecrets: false });

        expect(findCard('secrets-manager-card').exists()).toBe(false);
        expect(wrapper.findAllComponents(GlCard)).toHaveLength(2);
      });
    });
  });
});
