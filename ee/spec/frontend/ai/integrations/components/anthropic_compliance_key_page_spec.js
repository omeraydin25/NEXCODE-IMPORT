import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlLoadingIcon } from '@gitlab/ui';
import { visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import AnthropicComplianceKeyPage from 'ee/ai/integrations/components/anthropic_compliance_key_page.vue';
import AnthropicComplianceKeyForm from 'ee/ai/integrations/components/anthropic_compliance_key_form.vue';
import getIntegrationQuery from 'ee/ai/integrations/graphql/anthropic_compliance_integration.query.graphql';
import createIntegrationMutation from 'ee/ai/integrations/graphql/create_anthropic_compliance_integration.mutation.graphql';
import updateIntegrationMutation from 'ee/ai/integrations/graphql/update_anthropic_compliance_integration.mutation.graphql';

jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('@gitlab/frontend-utils', () => ({
  ...jest.requireActual('@gitlab/frontend-utils'),
  visitUrlWithAlerts: jest.fn(),
}));

Vue.use(VueApollo);

const GROUP_PATH = 'my-group';
const INTEGRATIONS_PATH = '/groups/my-group/-/automate/integrations';

const integrationResponse = (integration) => ({
  data: {
    group: {
      __typename: 'Group',
      id: 'gid://gitlab/Group/1',
      anthropicComplianceIntegration: integration && {
        __typename: 'AnthropicComplianceIntegration',
        enabled: true,
        disabledReason: null,
        lastSuccessfulSyncAt: null,
        ...integration,
      },
    },
  },
});

const payload =
  (key, typename) =>
  (errors = []) => ({
    data: {
      [key]: { __typename: typename, errors, errorReason: errors.length ? 'INVALID_KEY' : null },
    },
  });
const createResponse = payload(
  'anthropicComplianceIntegrationCreate',
  'AnthropicComplianceIntegrationCreatePayload',
);
const updateResponse = payload(
  'anthropicComplianceIntegrationUpdate',
  'AnthropicComplianceIntegrationUpdatePayload',
);

describe('AnthropicComplianceKeyPage', () => {
  let wrapper;
  let apollo;
  let queryHandler;
  let createHandler;
  let updateHandler;

  const createComponent = () => {
    apollo = createControlledMockApollo([
      [getIntegrationQuery, queryHandler],
      [createIntegrationMutation, createHandler],
      [updateIntegrationMutation, updateHandler],
    ]);

    wrapper = shallowMountExtended(AnthropicComplianceKeyPage, {
      apolloProvider: apollo.apolloProvider,
      propsData: { groupFullPath: GROUP_PATH, integrationsPath: INTEGRATIONS_PATH },
      stubs: { PageHeading },
    });
  };

  // Loads the page with `integration` (null means no key is saved).
  const loadComponent = async (integration) => {
    queryHandler.mockResolvedValue(integrationResponse(integration));
    createComponent();
    await apollo.resolveQuery(getIntegrationQuery);
  };

  const findHeading = () => wrapper.findByTestId('page-heading');
  const findForm = () => wrapper.findComponent(AnthropicComplianceKeyForm);
  const submitKey = async (apiKey = 'sk-ant-key') => {
    findForm().vm.$emit('submit', apiKey);
    await Vue.nextTick();
  };

  beforeEach(() => {
    queryHandler = jest.fn();
    createHandler = jest.fn().mockResolvedValue(createResponse());
    updateHandler = jest.fn().mockResolvedValue(updateResponse());
  });

  it('shows a loading icon until the integration loads', async () => {
    queryHandler.mockResolvedValue(integrationResponse(null));
    createComponent();

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
    expect(findForm().exists()).toBe(false);
    expect(queryHandler).toHaveBeenCalledWith({ fullPath: GROUP_PATH });

    await apollo.resolveQuery(getIntegrationQuery);

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(false);
  });

  describe('when the integration cannot be loaded', () => {
    const error = new Error('Network error');

    beforeEach(async () => {
      queryHandler.mockResolvedValue(integrationResponse(null));
      createComponent();
      await apollo.rejectQuery(getIntegrationQuery, error);
    });

    it('shows an error instead of the form, which could create a second integration', () => {
      expect(wrapper.findByTestId('anthropic-compliance-key-load-error').text()).toBe(
        'Something went wrong. Please try again.',
      );
      expect(findForm().exists()).toBe(false);
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });
  });

  describe('when no key is saved', () => {
    beforeEach(async () => {
      await loadComponent(null);
    });

    it('names the vendor and what the Compliance API shows', () => {
      expect(wrapper.text()).toContain('Anthropic');
      expect(wrapper.text()).toContain('See everything Claude does for your organization');
    });

    it('sets up the integration', () => {
      expect(findHeading().text()).toBe('Set up the Claude Compliance API');
      expect(findForm().props()).toMatchObject({
        submitText: 'Enable Compliance API',
        cancelPath: INTEGRATIONS_PATH,
        isReplacing: false,
        isSubmitting: false,
      });
    });

    it('creates the integration with the key, showing progress', async () => {
      await submitKey();

      expect(createHandler).toHaveBeenCalledWith({ groupPath: GROUP_PATH, apiKey: 'sk-ant-key' });
      expect(updateHandler).not.toHaveBeenCalled();
      expect(findForm().props('isSubmitting')).toBe(true);
    });

    it('returns to the integrations page with a confirmation once the key is saved', async () => {
      await submitKey();
      await apollo.resolveMutation(createIntegrationMutation);

      expect(visitUrlWithAlerts).toHaveBeenCalledWith(INTEGRATIONS_PATH, [
        expect.objectContaining({ message: 'Compliance Access Key saved.', variant: 'success' }),
      ]);
    });

    it('stays on the page with the error when Anthropic rejects the key', async () => {
      await submitKey();
      await apollo.resolveMutation(
        createIntegrationMutation,
        createResponse(['The Compliance Access Key was rejected by Anthropic.']),
      );

      expect(visitUrlWithAlerts).not.toHaveBeenCalled();
      expect(findForm().props()).toMatchObject({
        errorMessage: 'The Compliance Access Key was rejected by Anthropic.',
        isSubmitting: false,
      });
    });

    it('refetches the integration when the save fails', async () => {
      await submitKey();
      await apollo.resolveMutation(
        createIntegrationMutation,
        createResponse(['The group already has an Anthropic Compliance integration.']),
      );

      expect(queryHandler).toHaveBeenCalledTimes(2);
    });

    it('shows a generic error when the request fails', async () => {
      const error = new Error('Network error');

      await submitKey();
      await apollo.rejectMutation(createIntegrationMutation, error);

      expect(findForm().props()).toMatchObject({
        errorMessage: 'Something went wrong. Please try again.',
        isSubmitting: false,
      });
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });
  });

  describe('when a key is saved', () => {
    beforeEach(async () => {
      await loadComponent({ enabled: false });
    });

    it('edits the key', () => {
      expect(findHeading().text()).toBe('Edit Compliance API key');
      expect(findForm().props()).toMatchObject({ submitText: 'Save changes', isReplacing: true });
    });

    it('updates the key without changing whether syncing is on', async () => {
      await submitKey('sk-ant-new');
      await apollo.resolveMutation(updateIntegrationMutation);

      expect(updateHandler).toHaveBeenCalledWith({ groupPath: GROUP_PATH, apiKey: 'sk-ant-new' });
      expect(createHandler).not.toHaveBeenCalled();
      expect(visitUrlWithAlerts).toHaveBeenCalledWith(INTEGRATIONS_PATH, expect.any(Array));
    });
  });
});
