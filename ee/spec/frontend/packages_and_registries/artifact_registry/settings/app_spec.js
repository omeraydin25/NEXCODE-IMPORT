import { GlAlert, GlSprintf } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import InputCopyToggleVisibility from '~/vue_shared/components/input_copy_toggle_visibility/input_copy_toggle_visibility.vue';
import App from 'ee/packages_and_registries/artifact_registry/settings/app.vue';
import ActivationSection from 'ee/packages_and_registries/artifact_registry/settings/activation_section.vue';
import RegistryReadOnlyAlert from 'ee/packages_and_registries/artifact_registry/components/registry_read_only_alert.vue';
import getArtifactRegistryQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_artifact_registry.query.graphql';
import {
  CLIENT_BASE_URL,
  ORGANIZATION_GID,
  REGISTRY_HANDLE,
  mockArtifactRegistry,
  mockArtifactRegistryResponse,
} from '../mock_data';

Vue.use(VueApollo);

describe('ArtifactRegistrySettingsApp', () => {
  let wrapper;
  let registryHandler;

  const defaultProps = {
    supportUrl: 'https://support.gitlab.com',
    subscriptionsUrl: 'https://customers.gitlab.com',
  };

  const resolveRegistry = (status) => {
    registryHandler = jest.fn(() =>
      Promise.resolve(mockArtifactRegistryResponse(mockArtifactRegistry({ status }))),
    );
  };

  const createComponent = ({ props = {}, stubs = {}, mountFn = shallowMountExtended } = {}) => {
    wrapper = mountFn(App, {
      apolloProvider: createMockApollo([[getArtifactRegistryQuery, registryHandler]]),
      propsData: { ...defaultProps, ...props },
      provide: {
        organizationGid: ORGANIZATION_GID,
        organizationId: '42',
        clientBaseUrl: CLIENT_BASE_URL,
      },
      stubs: { GlSprintf, ...stubs },
    });
  };

  beforeEach(() => {
    resolveRegistry('active');
  });

  const findSettingsBlock = () => wrapper.findComponentByTestId('artifact-registry-settings');
  const findOrganizationIdBlock = () =>
    wrapper.findComponentByTestId('artifact-registry-organization-id');
  const findOrganizationIdInput = () => wrapper.findComponent(InputCopyToggleVisibility);
  const findActivationSection = () => wrapper.findComponent(ActivationSection);
  // The alert announces on its own: `GlAlert` carries `role="alert"` for the success and
  // danger variants, so wrapping it in a live region would nest one inside another. The
  // screen-reader-only `aria-live` span used elsewhere in this tree is for announcing
  // plain text, which has no alert to carry it.
  const findAlert = () => wrapper.findComponentByTestId('settings-alert-region');
  const findAlerts = () => wrapper.findAllComponents(GlAlert);
  const findReadOnlyAlert = () => wrapper.findComponent(RegistryReadOnlyAlert);

  const announce = async (outcome, message) => {
    findActivationSection().vm.$emit(outcome, message);
    await nextTick();
  };

  describe('the Activation block', () => {
    beforeEach(() => createComponent());

    it('renders the Activation settings block', () => {
      expect(findSettingsBlock().props('title')).toBe('Activation');
    });

    it('describes the section as controlling access rather than creating a registry', () => {
      expect(findSettingsBlock().text()).toContain(
        'Control Artifact Central access for this organization. When enabled, all projects and groups have access to a unified registry.',
      );
    });

    it('renders the activation section inside the block', () => {
      expect(findSettingsBlock().findComponent(ActivationSection).exists()).toBe(true);
    });
  });

  describe('the read-only alert', () => {
    const findReadOnlyAlertBody = () => wrapper.findByTestId('registry-read-only-alert');

    it('passes the status the registry query reads, and the alert links, to the alert', async () => {
      resolveRegistry('limit_blocked');
      createComponent({ props: { gitlabComSubscriptions: true } });
      await waitForPromises();

      expect(findReadOnlyAlert().props()).toEqual({
        registryStatus: 'limit_blocked',
        gitlabComSubscriptions: true,
        subscriptionsUrl: 'https://customers.gitlab.com',
        supportUrl: 'https://support.gitlab.com',
      });
    });

    it.each`
      status             | shown
      ${'active'}        | ${false}
      ${'suspended'}     | ${true}
      ${'limit_blocked'} | ${true}
    `('shows the alert: $shown, when the registry is $status', async ({ status, shown }) => {
      resolveRegistry(status);
      createComponent({ stubs: { RegistryReadOnlyAlert } });
      await waitForPromises();

      expect(findReadOnlyAlertBody().exists()).toBe(shown);
    });

    it('passes no status until the registry query answers', () => {
      createComponent();

      expect(findReadOnlyAlert().props('registryStatus')).toBeNull();
    });

    it('passes no status when the registry query fails', async () => {
      registryHandler = jest.fn().mockRejectedValue(new Error('GraphQL error'));
      createComponent();
      await waitForPromises();

      expect(findReadOnlyAlert().props('registryStatus')).toBeNull();
    });

    it('shares one registry request with the Activation section', async () => {
      resolveRegistry('suspended');
      createComponent({ stubs: { ActivationSection, RegistryReadOnlyAlert } });
      await waitForPromises();

      expect(registryHandler).toHaveBeenCalledTimes(1);
      expect(findReadOnlyAlertBody().exists()).toBe(true);
      expect(wrapper.findByTestId('registry-handle').text()).toContain(REGISTRY_HANDLE);
    });

    it('places the alert above the settings sections', () => {
      createComponent();

      expect(wrapper.element.firstElementChild).toBe(findReadOnlyAlert().element);
    });
  });

  describe('the outcome of an action', () => {
    beforeEach(() => createComponent());

    it('announces nothing until an action reports an outcome', () => {
      expect(findAlerts()).toHaveLength(0);
    });

    it('announces a successful action as a success', async () => {
      await announce('success', 'Artifact Central was disabled.');

      expect(findAlert().props('variant')).toBe('success');
      expect(findAlert().text()).toBe('Artifact Central was disabled.');
    });

    it('announces a failed action as a failure', async () => {
      await announce('error', 'Something went wrong. Please try again.');

      expect(findAlert().props('variant')).toBe('danger');
      expect(findAlert().text()).toBe('Something went wrong. Please try again.');
    });

    it('replaces the announcement it was showing, so two runs do not read as two outcomes', async () => {
      await announce('success', 'Artifact Central was enabled.');
      await announce('error', 'Something went wrong. Please try again.');

      expect(findAlerts()).toHaveLength(1);
      expect(findAlerts().at(0).text()).toBe('Something went wrong. Please try again.');
    });

    it('clears the announcement once it is dismissed', async () => {
      await announce('success', 'Artifact Central was disabled.');

      findAlert().vm.$emit('dismiss');
      await nextTick();

      expect(findAlerts()).toHaveLength(0);
    });
  });

  describe('the organization ID', () => {
    beforeEach(() => createComponent());

    it('renders the Organization ID settings block', () => {
      expect(findOrganizationIdBlock().props('title')).toBe('Organization ID');
    });

    it('explains the ID goes in the organization header', () => {
      expect(findOrganizationIdBlock().text()).toContain(
        'Use this ID in the X-GitLab-Organization-ID header when you call the Artifact Central API.',
      );
      expect(findOrganizationIdBlock().find('code').text()).toBe('X-GitLab-Organization-ID');
    });

    it('shows the ID read-only with a copy button and no visibility toggle', () => {
      expect(findOrganizationIdInput().props()).toMatchObject({
        value: '42',
        readonly: true,
        showCopyButton: true,
        showToggleVisibilityButton: false,
        copyButtonTitle: 'Copy organization ID',
      });
    });

    it('labels the input so screen readers can name it', () => {
      createComponent({ mountFn: mountExtended, stubs: { ActivationSection: true } });

      expect(wrapper.findByLabelText('Organization ID').element.value).toBe('42');
    });
  });
});
