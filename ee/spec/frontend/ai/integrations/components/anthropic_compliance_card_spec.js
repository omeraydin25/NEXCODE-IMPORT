import Vue from 'vue';
import VueApollo from 'vue-apollo';
import {
  GlAlert,
  GlBadge,
  GlButton,
  GlDisclosureDropdown,
  GlLink,
  GlLoadingIcon,
  GlModal,
  GlSprintf,
} from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import AnthropicComplianceCard from 'ee/ai/integrations/components/anthropic_compliance_card.vue';
import getIntegrationQuery from 'ee/ai/integrations/graphql/anthropic_compliance_integration.query.graphql';
import updateIntegrationMutation from 'ee/ai/integrations/graphql/update_anthropic_compliance_integration.mutation.graphql';
import deleteIntegrationMutation from 'ee/ai/integrations/graphql/delete_anthropic_compliance_integration.mutation.graphql';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

const GROUP_PATH = 'my-group';
const AUDIT_EVENTS_PATH = '/groups/my-group/-/automate/governance?tab=agent-artifacts';
const KEY_PAGE_PATH = '/groups/my-group/-/automate/integrations/anthropic-compliance';
const LAST_SYNC = '2026-11-23T10:00:00Z';

const integrationResponse = (integration) => ({
  data: {
    group: {
      __typename: 'Group',
      id: 'gid://gitlab/Group/1',
      anthropicComplianceIntegration: integration && {
        __typename: 'AnthropicComplianceIntegration',
        enabled: true,
        disabledReason: null,
        lastSuccessfulSyncAt: LAST_SYNC,
        ...integration,
      },
    },
  },
});

const payload =
  (key, typename) =>
  (errors = []) => ({
    data: {
      [key]: { __typename: typename, errors, errorReason: errors.length ? 'NOT_FOUND' : null },
    },
  });
const updateResponse = payload(
  'anthropicComplianceIntegrationUpdate',
  'AnthropicComplianceIntegrationUpdatePayload',
);
const deleteResponse = payload(
  'anthropicComplianceIntegrationDelete',
  'AnthropicComplianceIntegrationDeletePayload',
);

describe('AnthropicComplianceCard', () => {
  let wrapper;
  let apollo;
  let queryHandler;
  let updateHandler;
  let deleteHandler;

  const createComponent = ({
    canManage = true,
    auditEventsPath = AUDIT_EVENTS_PATH,
    attachTo,
  } = {}) => {
    apollo = createControlledMockApollo([
      [getIntegrationQuery, queryHandler],
      [updateIntegrationMutation, updateHandler],
      [deleteIntegrationMutation, deleteHandler],
    ]);

    wrapper = shallowMountExtended(AnthropicComplianceCard, {
      apolloProvider: apollo.apolloProvider,
      propsData: {
        groupFullPath: GROUP_PATH,
        auditEventsPath,
        keyPagePath: KEY_PAGE_PATH,
        canManage,
      },
      // Real GlButton and GlLink can take focus; real GlSprintf renders the status text.
      stubs: { GlAlert, GlButton, GlLink, GlSprintf },
      attachTo,
    });
  };

  // Loads the card with `integration` (null means no key is saved).
  const loadComponent = async (integration, options) => {
    queryHandler.mockResolvedValue(integrationResponse(integration));
    createComponent(options);
    await apollo.resolveQuery(getIntegrationQuery);
  };

  // Resolves a pending mutation, then the refetch that follows it with `integration`.
  const settleMutation = async (mutation, integration, response) => {
    queryHandler.mockResolvedValue(integrationResponse(integration));
    await apollo.resolveMutation(mutation, response);
    await apollo.resolveQuery(getIntegrationQuery);
  };

  const findEnableButton = () => wrapper.findComponentByTestId('anthropic-compliance-enable');
  const findStateBadge = () => wrapper.findComponent(GlBadge);
  const findLastSync = () => wrapper.findByTestId('anthropic-compliance-last-sync');
  const findAuditEventsLink = () =>
    wrapper.findComponentByTestId('anthropic-compliance-audit-events-link');
  const findActions = () => wrapper.findComponent(GlDisclosureDropdown);
  const findActionTexts = () =>
    findActions()
      .props('items')
      .map((item) => item.text);
  const findAction = (text) =>
    findActions()
      .props('items')
      .find((item) => item.text === text);
  const findDisabledReason = () => wrapper.findByTestId('anthropic-compliance-disabled-reason');
  const findDisabledReasonBody = () =>
    wrapper.findByTestId('anthropic-compliance-disabled-reason-body');
  const findDisabledReasonAction = () =>
    wrapper.findComponentByTestId('anthropic-compliance-disabled-reason-action');
  const findActionError = () => wrapper.findByTestId('anthropic-compliance-action-error');
  const findModal = () => wrapper.findComponent(GlModal);

  beforeEach(() => {
    queryHandler = jest.fn();
    updateHandler = jest.fn().mockResolvedValue(updateResponse());
    deleteHandler = jest.fn().mockResolvedValue(deleteResponse());
  });

  it('shows a loading icon until the integration loads', async () => {
    queryHandler.mockResolvedValue(integrationResponse(null));
    createComponent();

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
    expect(findEnableButton().exists()).toBe(false);
    expect(queryHandler).toHaveBeenCalledWith({ fullPath: GROUP_PATH });

    await apollo.resolveQuery(getIntegrationQuery);

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(false);
  });

  it('names the Compliance API, its vendor, and what it does', async () => {
    await loadComponent(null);

    expect(wrapper.text()).toContain('Compliance API');
    expect(wrapper.text()).toContain('Anthropic');
    expect(wrapper.text()).toContain(
      "See your organization's Claude activity in the AI Governance audit log.",
    );
  });

  describe('when the integration cannot be loaded', () => {
    const error = new Error('Network error');

    beforeEach(async () => {
      queryHandler.mockResolvedValue(integrationResponse(null));
      createComponent();
      await apollo.rejectQuery(getIntegrationQuery, error);
    });

    it('shows an error and reports it', () => {
      expect(wrapper.findByTestId('anthropic-compliance-load-error').text()).toBe(
        'Something went wrong. Please try again.',
      );
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });

    it('does not offer to add a key, which could duplicate a saved one', () => {
      expect(findEnableButton().exists()).toBe(false);
      expect(findActions().exists()).toBe(false);
    });
  });

  describe('when no key is saved', () => {
    beforeEach(async () => {
      await loadComponent(null);
    });

    it('links Enable to the key page, without a state, log link, sync time, or actions', () => {
      expect(findEnableButton().text()).toBe('Enable');
      expect(findEnableButton().props('href')).toBe(KEY_PAGE_PATH);
      expect(findStateBadge().exists()).toBe(false);
      expect(findAuditEventsLink().exists()).toBe(false);
      expect(findLastSync().exists()).toBe(false);
      expect(findActions().exists()).toBe(false);
    });
  });

  describe('when the integration is enabled', () => {
    beforeEach(async () => {
      await loadComponent({});
    });

    it('shows that it is active', () => {
      expect(findStateBadge().text()).toBe('Active');
      expect(findStateBadge().props('variant')).toBe('success');
    });

    it('links to the audit log, and says below the link when the audit log was last updated', () => {
      expect(findAuditEventsLink().text()).toBe('View log');
      expect(findAuditEventsLink().attributes('href')).toBe(AUDIT_EVENTS_PATH);
      expect(findLastSync().text()).toContain('Audit log updated');
      expect(findLastSync().findComponent(TimeAgoTooltip).props('time')).toBe(LAST_SYNC);
      expect(findDisabledReason().exists()).toBe(false);
    });

    it('offers to edit the key, disable, or remove the integration, without an Enable button', () => {
      expect(findEnableButton().exists()).toBe(false);
      expect(findActionTexts()).toEqual([
        'Edit Compliance API key',
        'Disable Compliance API',
        'Remove Compliance API',
      ]);
    });

    it('links Edit Compliance API key to the key page', () => {
      expect(findAction('Edit Compliance API key').href).toBe(KEY_PAGE_PATH);
    });

    describe('when the owner disables it', () => {
      beforeEach(async () => {
        findAction('Disable Compliance API').action();
        await Vue.nextTick();
      });

      it('keeps the key, sending only the enabled flag, and shows the new state', async () => {
        expect(updateHandler).toHaveBeenCalledWith({ groupPath: GROUP_PATH, enabled: false });
        expect(deleteHandler).not.toHaveBeenCalled();

        await settleMutation(updateIntegrationMutation, { enabled: false });

        expect(findStateBadge().text()).toBe('Inactive');
        expect(findEnableButton().exists()).toBe(true);
      });

      it('ignores a second action while the first one runs', () => {
        findAction('Disable Compliance API').action();

        expect(updateHandler).toHaveBeenCalledTimes(1);
      });

      it('shows the error and the refreshed state when another owner removed it', async () => {
        await settleMutation(
          updateIntegrationMutation,
          null,
          updateResponse(['The group has no Anthropic Compliance integration.']),
        );

        expect(findActionError().text()).toBe('The group has no Anthropic Compliance integration.');
        expect(findEnableButton().props('href')).toBe(KEY_PAGE_PATH);
      });
    });

    describe('when the owner removes the integration', () => {
      beforeEach(async () => {
        findAction('Remove Compliance API').action();
        await Vue.nextTick();
      });

      it('asks for confirmation first', () => {
        expect(findModal().props('visible')).toBe(true);
        expect(deleteHandler).not.toHaveBeenCalled();
      });

      it('removes the integration once confirmed', async () => {
        findModal().vm.$emit('primary', { preventDefault: jest.fn() });

        expect(deleteHandler).toHaveBeenCalledWith({ groupPath: GROUP_PATH });

        await settleMutation(deleteIntegrationMutation, null);

        expect(findModal().props('visible')).toBe(false);
        expect(findEnableButton().props('href')).toBe(KEY_PAGE_PATH);
      });

      it('closes the modal and shows the error when removing fails', async () => {
        findModal().vm.$emit('primary', { preventDefault: jest.fn() });
        await apollo.rejectMutation(deleteIntegrationMutation, new Error('Network error'));

        expect(findModal().props('visible')).toBe(false);
        expect(findActionError().text()).toBe('Something went wrong. Please try again.');
        expect(findLastSync().exists()).toBe(true);
      });
    });
  });

  it('moves focus to the Enable button after the integration is removed', async () => {
    await loadComponent({}, { attachTo: document.body });
    findAction('Remove Compliance API').action();
    await Vue.nextTick();

    findModal().vm.$emit('primary', { preventDefault: jest.fn() });
    await settleMutation(deleteIntegrationMutation, null);

    expect(document.activeElement).toBe(findEnableButton().element);
  });

  it('links to the audit log and says an enabled integration has not synced yet', async () => {
    await loadComponent({ lastSuccessfulSyncAt: null });

    expect(findAuditEventsLink().attributes('href')).toBe(AUDIT_EVENTS_PATH);
    expect(findLastSync().text()).toBe('Waiting for the first sync.');
  });

  describe('when an owner disabled the integration', () => {
    beforeEach(async () => {
      await loadComponent({ enabled: false });
    });

    it('shows that it is inactive, links to the log, and says when the audit log was updated', () => {
      expect(findStateBadge().text()).toBe('Inactive');
      expect(findStateBadge().props('variant')).toBe('neutral');
      expect(findAuditEventsLink().attributes('href')).toBe(AUDIT_EVENTS_PATH);
      expect(findLastSync().text()).toContain('Audit log updated');
      expect(findDisabledReason().exists()).toBe(false);
    });

    it('enables it again with the saved key', async () => {
      expect(findEnableButton().props('href')).toBeUndefined();

      findEnableButton().vm.$emit('click');
      await Vue.nextTick();

      expect(updateHandler).toHaveBeenCalledWith({ groupPath: GROUP_PATH, enabled: true });
      expect(findEnableButton().props('loading')).toBe(true);

      await settleMutation(updateIntegrationMutation, {});

      expect(findStateBadge().text()).toBe('Active');
      expect(findEnableButton().exists()).toBe(false);
    });

    it('offers to edit the key or remove the integration', () => {
      expect(findActionTexts()).toEqual(['Edit Compliance API key', 'Remove Compliance API']);
    });
  });

  it('does not link to the audit log when the user cannot read it', async () => {
    await loadComponent({ enabled: true }, { auditEventsPath: '' });

    expect(findStateBadge().text()).toBe('Active');
    expect(findAuditEventsLink().exists()).toBe(false);
  });

  it('only links to the audit log for a disabled integration that never synced', async () => {
    await loadComponent({ enabled: false, lastSuccessfulSyncAt: null });

    expect(findStateBadge().text()).toBe('Inactive');
    expect(findAuditEventsLink().exists()).toBe(true);
    expect(findLastSync().exists()).toBe(false);
    expect(findDisabledReason().exists()).toBe(false);
  });

  it('explains why GitLab disabled an integration that never synced, without a sync time', async () => {
    await loadComponent({
      enabled: false,
      disabledReason: 'LOCAL_SESSIONS_UNAVAILABLE',
      lastSuccessfulSyncAt: null,
    });

    expect(findDisabledReason().exists()).toBe(true);
    expect(findLastSync().exists()).toBe(false);
  });

  describe.each`
    disabledReason                  | title                                                              | action
    ${'LOCAL_SESSIONS_UNAVAILABLE'} | ${'Local sessions are not available for your Claude organization'} | ${'Check again'}
    ${'REPEATED_FAILURES'}          | ${'GitLab stopped syncing after repeated failures'}                | ${'Turn on again'}
  `(
    'when GitLab disabled the integration with $disabledReason',
    ({ disabledReason, title, action }) => {
      beforeEach(async () => {
        await loadComponent({ enabled: false, disabledReason });
      });

      it('shows that it is inactive, when the audit log was last updated, and why, with the fix', () => {
        expect(findStateBadge().text()).toBe('Inactive');
        expect(findAuditEventsLink().exists()).toBe(true);
        expect(findLastSync().text()).toContain('Audit log updated');
        expect(findLastSync().findComponent(TimeAgoTooltip).props('time')).toBe(LAST_SYNC);
        expect(findDisabledReason().text()).toBe(title);
        expect(findDisabledReasonBody().exists()).toBe(true);
        expect(findDisabledReasonAction().text()).toBe(action);
        expect(findEnableButton().exists()).toBe(false);
      });

      it('checks the saved key again, showing progress', async () => {
        findDisabledReasonAction().vm.$emit('click');
        await Vue.nextTick();

        expect(updateHandler).toHaveBeenCalledWith({ groupPath: GROUP_PATH, enabled: true });
        expect(findDisabledReasonAction().props('loading')).toBe(true);

        await settleMutation(updateIntegrationMutation, {});

        expect(findDisabledReason().exists()).toBe(false);
        expect(wrapper.findByTestId('anthropic-compliance-recheck').exists()).toBe(false);
        expect(findStateBadge().text()).toBe('Active');
      });

      it('says so when the check changes nothing', async () => {
        findDisabledReasonAction().vm.$emit('click');
        await settleMutation(updateIntegrationMutation, { enabled: false, disabledReason });

        expect(wrapper.findByTestId('anthropic-compliance-recheck').text()).toBe(
          'GitLab checked again, but syncing is still off.',
        );
        expect(wrapper.find('[role="status"]').text()).toBe(
          'GitLab checked again, but syncing is still off.',
        );
      });
    },
  );

  describe('when GitLab disabled the integration because Anthropic rejected the key', () => {
    beforeEach(async () => {
      await loadComponent({ enabled: false, disabledReason: 'INVALID_KEY' });
    });

    it('says when the audit log was last updated, explains why, and links Fix to the key page', () => {
      expect(findLastSync().text()).toContain('Audit log updated');
      expect(findDisabledReason().text()).toBe('Anthropic rejected the Compliance Access Key');
      expect(findDisabledReasonAction().text()).toBe('Fix');
      expect(findDisabledReasonAction().attributes('href')).toBe(KEY_PAGE_PATH);
    });

    it('does not check the rejected key again', async () => {
      findDisabledReasonAction().vm.$emit('click');
      await Vue.nextTick();

      expect(updateHandler).not.toHaveBeenCalled();
    });

    it('does not offer to enable or disable it with the rejected key', () => {
      expect(findEnableButton().exists()).toBe(false);
      expect(findActionTexts()).toEqual(['Edit Compliance API key', 'Remove Compliance API']);
    });
  });

  describe('when the user cannot manage the integration', () => {
    it('shows the state without actions', async () => {
      await loadComponent(
        { enabled: false, disabledReason: 'REPEATED_FAILURES' },
        { canManage: false },
      );

      expect(findStateBadge().text()).toBe('Inactive');
      expect(findDisabledReason().exists()).toBe(true);
      expect(findActions().exists()).toBe(false);
      expect(findDisabledReasonAction().exists()).toBe(false);
    });

    it('does not offer to enable it', async () => {
      await loadComponent(null, { canManage: false });

      expect(findEnableButton().exists()).toBe(false);
    });
  });
});
