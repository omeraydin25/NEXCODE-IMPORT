import { GlAlert, GlLink, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import RegistryReadOnlyAlert from 'ee/packages_and_registries/artifact_registry/components/registry_read_only_alert.vue';

const SUBSCRIPTIONS_URL = 'https://customers.gitlab.com';
const SUPPORT_URL = 'https://support.gitlab.com';

describe('ArtifactRegistryReadOnlyAlert', () => {
  let wrapper;

  const findAlert = () => wrapper.findComponent(GlAlert);
  const findLinks = () => wrapper.findAllComponents(GlLink);
  const linkHrefs = () => findLinks().wrappers.map((link) => link.attributes('href'));
  const linkTexts = () => findLinks().wrappers.map((link) => link.text());

  const createComponent = ({ registryStatus, gitlabComSubscriptions = false } = {}) => {
    wrapper = shallowMountExtended(RegistryReadOnlyAlert, {
      propsData: {
        registryStatus,
        gitlabComSubscriptions,
        subscriptionsUrl: SUBSCRIPTIONS_URL,
        supportUrl: SUPPORT_URL,
      },
      stubs: { GlAlert, GlSprintf },
    });
  };

  describe.each([null, 'active', 'disabled', 'blocked', 'unknown', 'something-unrecognized'])(
    'when the status is %s',
    (registryStatus) => {
      beforeEach(() => {
        createComponent({ registryStatus });
      });

      it('renders no alert', () => {
        expect(findAlert().exists()).toBe(false);
      });
    },
  );

  it.each(['suspended', 'limit_blocked'])(
    'carries the id that disabled controls point to when the status is %s',
    (registryStatus) => {
      createComponent({ registryStatus });

      expect(findAlert().attributes('id')).toBe('artifact-registry-read-only-alert');
    },
  );

  describe('when the status is suspended', () => {
    beforeEach(() => {
      createComponent({ registryStatus: 'suspended' });
    });

    it('renders a warning that the registry is read-only until the subscription is renewed', () => {
      expect(findAlert().props()).toMatchObject({
        variant: 'warning',
        dismissible: false,
        title: 'Artifact Central is now read-only',
        primaryButtonText: 'Renew subscription',
        primaryButtonLink: SUBSCRIPTIONS_URL,
      });
      expect(findAlert().text()).toContain(
        'Your GitLab subscription no longer includes Artifact Central. You can only pull artifacts until you renew your subscription.',
      );
    });
  });

  describe('when the status is limit_blocked', () => {
    describe('on GitLab.com subscriptions', () => {
      beforeEach(() => {
        createComponent({ registryStatus: 'limit_blocked', gitlabComSubscriptions: true });
      });

      it('renders a read-only warning that links to the Customers Portal', () => {
        expect(findAlert().props()).toMatchObject({
          variant: 'warning',
          dismissible: false,
          title: 'Artifact Central is now read-only',
          primaryButtonText: 'Go to Customers Portal',
          primaryButtonLink: SUBSCRIPTIONS_URL,
        });
      });

      it('names every cause, linking only Support since the button opens the Customers Portal', () => {
        expect(findAlert().text()).toContain(
          'You can pull artifacts, but pushes are blocked due to one of the following issues with your GitLab Credits usage:',
        );
        expect(findAlert().text()).toContain(
          'On-demand billing must be accepted in the Customers Portal.',
        );
        expect(findAlert().text()).toContain(
          'The Artifact Central spend control must be increased in the Customers Portal.',
        );
        expect(findAlert().text()).toContain(
          "If you can't make these changes, contact your subscription owner.",
        );
        expect(wrapper.findAll('li')).toHaveLength(3);
        expect(linkTexts()).toEqual(['contact Support']);
        expect(linkHrefs()).toEqual([SUPPORT_URL]);
        expect(findLinks().at(0).attributes('target')).toBe('_blank');
        expect(findLinks().at(0).props('showExternalIcon')).toBe(true);
      });
    });

    describe('on Self-Managed or Dedicated', () => {
      beforeEach(() => {
        createComponent({ registryStatus: 'limit_blocked' });
      });

      it('names only the overage terms, with the button as its only link', () => {
        expect(findAlert().props()).toMatchObject({
          title: 'Artifact Central is now read-only',
          primaryButtonText: 'Go to Customers Portal',
          primaryButtonLink: SUBSCRIPTIONS_URL,
        });
        expect(findAlert().text()).toContain(
          'Accept on-demand billing in the Customers Portal, or contact your subscription owner.',
        );
        expect(wrapper.find('strong').text()).toBe('Customers Portal');
        expect(wrapper.findAll('li')).toHaveLength(0);
        expect(findLinks()).toHaveLength(0);
      });
    });
  });
});
