import { GlAlert, GlCard, GlToggle, GlLink, GlIcon, GlPopover, GlButton } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import VueApollo from 'vue-apollo';
import Vue from 'vue';
import { extendedWrapper } from 'helpers/vue_test_utils_helper';
import SecretPushProtectionFeatureCard from '~/security_configuration/components/secret_push_protection_feature_card.vue';
import createMockApollo from 'helpers/mock_apollo_helper';
import ProjectSetSecretPushProtection from '~/security_configuration/graphql/set_secret_push_protection.graphql';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import waitForPromises from 'helpers/wait_for_promises';
import { secretPushProtectionMock } from '../mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

const setMockResponse = {
  data: {
    setSecretPushProtection: {
      secretPushProtectionEnabled: true,
      warnings: [],
      errors: [],
    },
  },
};
const feature = secretPushProtectionMock;

const defaultProvide = {
  secretPushProtectionAvailable: true,
  secretPushProtectionEnabled: false,
  secretPushProtectionEnforced: false,
  userIsProjectAdmin: true,
  projectFullPath: 'flightjs/flight',
  secretDetectionConfigurationPath: 'flightjs/Flight/-/security/configuration/secret_detection',
};

describe('SecretPushProtectionFeatureCard component', () => {
  let wrapper;
  let apolloProvider;
  let requestHandlers;

  const createMockApolloProvider = (mockResponse = setMockResponse) => {
    requestHandlers = {
      setMutationHandler: jest.fn().mockResolvedValue(mockResponse),
    };
    return createMockApollo([[ProjectSetSecretPushProtection, requestHandlers.setMutationHandler]]);
  };

  const createComponent = ({ props = {}, provide = {}, mockResponse } = {}) => {
    apolloProvider = createMockApolloProvider(mockResponse);

    wrapper = extendedWrapper(
      shallowMount(SecretPushProtectionFeatureCard, {
        propsData: {
          feature,
          ...props,
        },
        provide: {
          ...defaultProvide,
          ...provide,
        },
        apolloProvider,
        stubs: {
          GlCard,
        },
      }),
    );
  };

  beforeEach(() => {
    createComponent();
  });

  afterEach(() => {
    apolloProvider = null;
  });

  const findToggle = () => wrapper.findComponent(GlToggle);
  const findLink = () => wrapper.findComponent(GlLink);
  const findLockIcon = () => wrapper.findComponent(GlIcon);
  const findPopover = () => wrapper.findComponent(GlPopover);
  const findSettingsButton = () => wrapper.findComponent(GlButton);
  const findAlert = () => wrapper.findComponent(GlAlert);

  it('renders correct name and description', () => {
    expect(wrapper.text()).toContain(feature.name);
    expect(wrapper.text()).toContain(feature.description);
  });

  it('shows the help link', () => {
    const link = findLink();
    expect(link.text()).toBe('Learn more.');
    expect(link.attributes('href')).toBe(feature.helpPath);
  });

  describe('settings button', () => {
    it('shows the settings button when licensed', () => {
      const { secretDetectionConfigurationPath } = defaultProvide;
      const button = findSettingsButton();

      expect(button.exists()).toBe(true);
      expect(button.props('icon')).toBe('settings');
      expect(button.attributes('href')).toBe(secretDetectionConfigurationPath);
    });
  });

  describe('when feature is available', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders toggle in correct default state', () => {
      expect(findToggle().props('disabled')).toBe(false);
      expect(findToggle().props('value')).toBe(false);
    });

    it('does not render lock icon', () => {
      expect(findLockIcon().exists()).toBe(false);
    });

    it('calls mutation on toggle change with correct payload', async () => {
      expect(findToggle().props('value')).toBe(false);
      findToggle().vm.$emit('change', true);

      expect(requestHandlers.setMutationHandler).toHaveBeenCalledWith({
        input: {
          namespacePath: defaultProvide.projectFullPath,
          enable: true,
        },
      });

      await waitForPromises();

      expect(findToggle().props('value')).toBe(true);
      expect(wrapper.text()).toContain('Enabled');
    });

    describe('when the mutation request fails', () => {
      it('shows a translated message instead of the raw error', async () => {
        const error = new Error('Network error');
        requestHandlers.setMutationHandler.mockRejectedValue(error);

        findToggle().vm.$emit('change', true);
        await waitForPromises();

        expect(findAlert().text()).toBe(
          'An error occurred while updating secret push protection. Try again.',
        );
        expect(findToggle().props('value')).toBe(false);
        expect(captureException).toHaveBeenCalledWith(error);
      });
    });

    describe('when the mutation returns an error', () => {
      const errorMessage = 'Setting is locked by a policy';

      beforeEach(async () => {
        createComponent({
          mockResponse: {
            data: {
              setSecretPushProtection: {
                secretPushProtectionEnabled: null,
                warnings: [],
                errors: [errorMessage],
              },
            },
          },
        });

        findToggle().vm.$emit('change', true);
        await waitForPromises();
      });

      it('shows the error message in a danger alert', () => {
        expect(findAlert().text()).toBe(errorMessage);
        expect(findAlert().props('variant')).toBe('danger');
      });

      it('leaves the toggle off', () => {
        expect(findToggle().props('value')).toBe(false);
      });

      it('clears the alert when a later toggle succeeds', async () => {
        requestHandlers.setMutationHandler.mockResolvedValue(setMockResponse);

        findToggle().vm.$emit('change', true);
        await waitForPromises();

        expect(findAlert().exists()).toBe(false);
        expect(findToggle().props('value')).toBe(true);
      });
    });

    describe('when the mutation returns warnings', () => {
      const warningMessage =
        "The change to the setting secret_push_protection_enabled would be blocked by the policy 'SPP baseline' if the policy were in enforce mode.";

      const warnedResponse = (warnings) => ({
        data: {
          setSecretPushProtection: {
            secretPushProtectionEnabled: true,
            warnings,
            errors: [],
          },
        },
      });

      beforeEach(async () => {
        createComponent({ mockResponse: warnedResponse([warningMessage]) });

        findToggle().vm.$emit('change', true);
        await waitForPromises();
      });

      it('shows the warning in a warning alert', () => {
        expect(findAlert().text()).toBe(warningMessage);
        expect(findAlert().props('variant')).toBe('warning');
      });

      it('keeps the new toggle value', () => {
        expect(findToggle().props('value')).toBe(true);
      });

      it('joins several warnings with a space', async () => {
        createComponent({
          mockResponse: warnedResponse([warningMessage, 'Another policy also objects.']),
        });

        findToggle().vm.$emit('change', true);
        await waitForPromises();

        expect(findAlert().text()).toBe(`${warningMessage} Another policy also objects.`);
      });

      it('shows no alert when the backend returns no warnings field', async () => {
        createComponent({ mockResponse: warnedResponse(null) });

        findToggle().vm.$emit('change', true);
        await waitForPromises();

        expect(findAlert().exists()).toBe(false);
        expect(findToggle().props('value')).toBe(true);
      });

      it('clears the warning when a later toggle passes cleanly', async () => {
        requestHandlers.setMutationHandler.mockResolvedValue(setMockResponse);

        findToggle().vm.$emit('change', false);
        await waitForPromises();

        expect(findAlert().exists()).toBe(false);
      });
    });
  });

  describe('when feature is not available', () => {
    describe('when instance setting is disabled', () => {
      beforeEach(() => {
        createComponent({
          provide: {
            secretPushProtectionAvailable: false,
          },
        });
      });

      it('renders correct text', () => {
        expect(wrapper.text()).toContain('Restricted by administrator');
      });

      it('should show disabled toggle', () => {
        expect(findToggle().props('disabled')).toBe(true);
      });

      it('renders lock icon', () => {
        expect(findLockIcon().exists()).toBe(true);
        expect(findLockIcon().props('name')).toBe('lock');
      });

      it('shows correct tooltip', () => {
        expect(findPopover().exists()).toBe(true);
        expect(findPopover().text()).toBe(
          'This feature has been restricted for all projects in the instance. Contact an administrator to request activation.',
        );
      });
    });

    describe('when feature is not available with current license', () => {
      beforeEach(() => {
        createComponent({
          props: {
            feature: {
              ...secretPushProtectionMock,
              available: false,
            },
          },
        });
      });

      it('should display correct message', () => {
        expect(wrapper.text()).toContain('Available with Ultimate');
      });

      it('should not render toggle', () => {
        expect(findToggle().exists()).toBe(false);
      });

      it('should not render lock icon', () => {
        expect(findLockIcon().exists()).toBe(false);
      });
    });
  });

  describe('when secret push protection is enforced', () => {
    beforeEach(() => {
      createComponent({
        provide: {
          secretPushProtectionAvailable: true,
          secretPushProtectionEnforced: true,
          secretPushProtectionEnabled: false,
        },
      });
    });

    it('renders enabled enforced status', () => {
      expect(wrapper.text()).toContain('Enforced by administrator');
    });

    it('shows checked disabled toggle', () => {
      expect(findToggle().props('value')).toBe(true);
      expect(findToggle().props('disabled')).toBe(true);
    });

    it('does not call mutation on toggle change', async () => {
      findToggle().vm.$emit('change', false);
      await waitForPromises();

      expect(requestHandlers.setMutationHandler).not.toHaveBeenCalled();
    });

    it('renders lock icon', () => {
      expect(findLockIcon().exists()).toBe(true);
      expect(findLockIcon().props('name')).toBe('lock');
    });

    it('shows enforced tooltip description', () => {
      expect(findPopover().exists()).toBe(true);
      expect(findPopover().text()).toBe(
        'This feature has been enforced for all projects in the instance by an administrator.',
      );
    });
  });

  describe('statusText', () => {
    it('shows "Enabled" when enabled but not enforced', () => {
      createComponent({
        provide: {
          secretPushProtectionEnforced: false,
          secretPushProtectionEnabled: true,
        },
      });

      expect(wrapper.text()).toContain('Enabled');
      expect(wrapper.text()).not.toContain('admin enforced');
    });

    it('shows "Not enabled" when available but not enabled', () => {
      createComponent({
        provide: {
          secretPushProtectionEnforced: false,
          secretPushProtectionEnabled: false,
        },
      });

      expect(wrapper.text()).toContain('Not enabled');
    });
  });

  describe('when user is not project admin', () => {
    describe('and cannot configure', () => {
      beforeEach(() => {
        createComponent({
          provide: {
            userIsProjectAdmin: false,
          },
          props: {
            feature: {
              ...secretPushProtectionMock,
              canUserConfigure: false,
            },
          },
        });
      });

      it('disables the toggle', () => {
        expect(findToggle().props('disabled')).toBe(true);
      });

      it('renders lock icon', () => {
        expect(findLockIcon().exists()).toBe(true);
        expect(findLockIcon().props('name')).toBe('lock');
      });

      it('shows access level tooltip', () => {
        expect(findPopover().exists()).toBe(true);
      });
    });

    describe('but can configure', () => {
      beforeEach(() => {
        createComponent({
          provide: {
            userIsProjectAdmin: false,
          },
          props: {
            feature: {
              ...secretPushProtectionMock,
              canUserConfigure: true,
            },
          },
        });
      });

      it('does not disable the toggle', () => {
        expect(findToggle().props('disabled')).toBe(false);
      });

      it('does not render lock icon', () => {
        expect(findLockIcon().exists()).toBe(false);
      });
    });
  });

  describe('watchers', () => {
    it('syncs toggleValue when secretPushProtectionEnabled changes', () => {
      createComponent({
        provide: {
          secretPushProtectionEnforced: false,
          secretPushProtectionEnabled: false,
        },
      });

      expect(wrapper.vm.projectToggleValue).toBe(false);

      wrapper.vm.$options.watch.secretPushProtectionEnabled.call(wrapper.vm, true);

      expect(wrapper.vm.projectToggleValue).toBe(true);
    });

    it('ignores secretPushProtectionEnabled changes when enforced', () => {
      createComponent({
        provide: {
          secretPushProtectionEnforced: true,
          secretPushProtectionEnabled: true,
        },
      });

      expect(wrapper.vm.projectToggleValue).toBe(true);

      wrapper.vm.$options.watch.secretPushProtectionEnabled.call(wrapper.vm, false);

      expect(wrapper.vm.projectToggleValue).toBe(true);
    });

    it('sets toggleValue to true when enforcement is activated', () => {
      createComponent({
        provide: {
          secretPushProtectionEnforced: false,
          secretPushProtectionEnabled: false,
        },
      });

      expect(wrapper.vm.projectToggleValue).toBe(false);

      wrapper.vm.$options.watch.secretPushProtectionEnforced.call(wrapper.vm, true);

      expect(wrapper.vm.projectToggleValue).toBe(true);
    });
  });
});
