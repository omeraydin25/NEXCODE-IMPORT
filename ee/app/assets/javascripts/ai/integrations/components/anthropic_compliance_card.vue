<script>
import {
  GlAlert,
  GlBadge,
  GlButton,
  GlDisclosureDropdown,
  GlIcon,
  GlLink,
  GlLoadingIcon,
  GlModal,
  GlSprintf,
} from '@gitlab/ui';
import claudeLogo from 'ee_images/agent_logos/claude.svg?url';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { __, s__ } from '~/locale';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import getIntegrationQuery from '../graphql/anthropic_compliance_integration.query.graphql';
import updateIntegrationMutation from '../graphql/update_anthropic_compliance_integration.mutation.graphql';
import deleteIntegrationMutation from '../graphql/delete_anthropic_compliance_integration.mutation.graphql';
import { DISABLED_REASON_INVALID_KEY, DISABLED_REASON_MESSAGES } from '../constants';

export default {
  name: 'AnthropicComplianceCard',
  components: {
    GlAlert,
    GlBadge,
    GlButton,
    GlDisclosureDropdown,
    GlIcon,
    GlLink,
    GlLoadingIcon,
    GlModal,
    GlSprintf,
    TimeAgoTooltip,
  },
  props: {
    groupFullPath: {
      type: String,
      required: true,
    },
    auditEventsPath: {
      type: String,
      required: false,
      default: '',
    },
    keyPagePath: {
      type: String,
      required: true,
    },
    canManage: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      integration: null,
      hasLoaded: false,
      loadError: false,
      actionError: '',
      recheckNotice: '',
      isSubmitting: false,
      isRemoveModalVisible: false,
    };
  },
  apollo: {
    integration: {
      query: getIntegrationQuery,
      variables() {
        return { fullPath: this.groupFullPath };
      },
      update(data) {
        return data.group?.anthropicComplianceIntegration ?? null;
      },
      result({ data, error } = {}) {
        this.hasLoaded = true;
        // Vue 3 also calls result() after error(); only a result with data clears the error.
        if (data && !error) this.loadError = false;
      },
      error(error) {
        // Without the current state, offering to add a key could create a duplicate attempt.
        this.loadError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isInitialLoading() {
      return !this.hasLoaded && !this.loadError;
    },
    isRejectedKey() {
      return (
        !this.integration?.enabled &&
        this.integration?.disabledReason === DISABLED_REASON_INVALID_KEY
      );
    },
    // GitLab turned syncing off. An owner turning it off leaves no reason.
    disabledReasonMessage() {
      if (!this.integration || this.integration.enabled) return null;

      return DISABLED_REASON_MESSAGES[this.integration.disabledReason] ?? null;
    },
    isOwnerDisabled() {
      return Boolean(this.integration && !this.integration.enabled && !this.disabledReasonMessage);
    },
    showSetUpButton() {
      return this.canManage && !this.loadError && !this.integration;
    },
    // Turning back on keeps the saved key, so it needs no key page.
    showTurnOnButton() {
      return this.canManage && this.isOwnerDisabled;
    },
    actionItems() {
      const items = [{ text: s__('AiGovernance|Edit Compliance API key'), href: this.keyPagePath }];

      if (this.integration.enabled) {
        items.push({
          text: s__('AiGovernance|Disable Compliance API'),
          action: () => this.setEnabled(false),
        });
      }

      items.push({
        text: s__('AiGovernance|Remove Compliance API'),
        variant: 'danger',
        action: () => {
          this.isRemoveModalVisible = true;
        },
      });

      return items;
    },
    removeModalPrimaryAction() {
      return {
        text: s__('AiGovernance|Remove'),
        attributes: { variant: 'danger', loading: this.isSubmitting },
      };
    },
  },
  methods: {
    async mutate(mutation, variables, payloadKey) {
      const { data } = await this.$apollo.mutate({
        mutation,
        variables: { groupPath: this.groupFullPath, ...variables },
      });

      // Refetch on errors too: a NOT_FOUND error means another owner already changed it.
      await this.$apollo.queries.integration.refetch();

      return data[payloadKey]?.errors?.[0] ?? '';
    },
    async run(callback) {
      this.isSubmitting = true;

      try {
        return await callback();
      } catch (error) {
        Sentry.captureException(error);
        return this.$options.i18n.genericError;
      } finally {
        this.isSubmitting = false;
      }
    },
    async setEnabled(enabled) {
      // The menu stays enabled while a request runs: disabling it keeps the menu open
      // and drops focus. Ignore a second action instead.
      if (this.isSubmitting) return;

      this.actionError = '';
      this.recheckNotice = '';
      this.actionError = await this.run(() =>
        this.mutate(updateIntegrationMutation, { enabled }, 'anthropicComplianceIntegrationUpdate'),
      );
      await this.$nextTick();
      if (document.activeElement === document.body) this.restoreFocus();
    },
    async recheck() {
      const { disabledReason } = this.integration;

      await this.setEnabled(true);

      // The backend reports success when it saves the same disabled state again.
      if (
        !this.actionError &&
        this.integration &&
        !this.integration.enabled &&
        this.integration.disabledReason === disabledReason
      ) {
        this.recheckNotice = s__('AiGovernance|GitLab checked again, but syncing is still off.');
      }
    },
    async remove() {
      this.actionError = await this.run(() =>
        this.mutate(deleteIntegrationMutation, {}, 'anthropicComplianceIntegrationDelete'),
      );
      this.isRemoveModalVisible = false;
      this.restoreFocus();
    },
    async restoreFocus() {
      await this.$nextTick();

      const el = (this.$refs.actions ?? this.$refs.enableButton)?.$el;
      const target = ['A', 'BUTTON'].includes(el?.tagName) ? el : el?.querySelector('button');

      target?.focus();
    },
  },
  claudeLogo,
  removeModalCancelAction: { text: __('Cancel') },
  i18n: {
    genericError: __('Something went wrong. Please try again.'),
  },
};
</script>

<template>
  <article
    class="gl-border gl-flex gl-flex-col gl-gap-5 gl-rounded-lg gl-border-default gl-bg-default gl-p-6 gl-shadow-sm"
    data-testid="anthropic-compliance-integration"
  >
    <div class="gl-flex gl-items-start gl-gap-4">
      <span
        class="gl-border gl-flex gl-h-9 gl-w-9 gl-shrink-0 gl-items-center gl-justify-center gl-rounded-lg gl-border-default gl-bg-subtle"
      >
        <img :src="$options.claudeLogo" :alt="''" class="gl-h-7 gl-w-7" />
      </span>

      <div class="gl-min-w-0 gl-grow">
        <!-- Only the name row shares a line with the actions, so showing Enable doesn't rewrap the text below. -->
        <div class="gl-flex gl-items-start gl-gap-4">
          <div class="gl-min-w-0 gl-grow">
            <div class="gl-flex gl-flex-wrap gl-items-center gl-gap-3">
              <h2 class="gl-m-0 gl-text-size-h2 gl-font-semibold">
                {{ s__('AiGovernance|Compliance API') }}
              </h2>
              <gl-badge
                v-if="integration"
                :variant="integration.enabled ? 'success' : 'neutral'"
                :icon="integration.enabled ? 'check-circle' : null"
                data-testid="anthropic-compliance-state"
              >
                {{
                  integration.enabled ? s__('AiGovernance|Active') : s__('AiGovernance|Inactive')
                }}
              </gl-badge>
            </div>
            <div class="gl-text-lg gl-text-subtle">{{ s__('AiGovernance|Anthropic') }}</div>
          </div>

          <div class="gl-flex gl-shrink-0 gl-items-center gl-gap-2">
            <gl-loading-icon v-if="isInitialLoading" size="sm" />
            <template v-else>
              <gl-button
                v-if="showSetUpButton"
                ref="enableButton"
                :href="keyPagePath"
                data-testid="anthropic-compliance-enable"
              >
                {{ s__('AiGovernance|Enable') }}
              </gl-button>
              <gl-button
                v-else-if="showTurnOnButton"
                ref="enableButton"
                :loading="isSubmitting"
                data-testid="anthropic-compliance-enable"
                @click="setEnabled(true)"
              >
                {{ s__('AiGovernance|Enable') }}
              </gl-button>
              <gl-disclosure-dropdown
                v-if="canManage && integration"
                ref="actions"
                icon="ellipsis_v"
                category="tertiary"
                no-caret
                text-sr-only
                placement="bottom-end"
                :toggle-text="s__('AiGovernance|More options for the Compliance API')"
                :items="actionItems"
                data-testid="anthropic-compliance-actions"
              />
            </template>
          </div>
        </div>

        <p class="gl-mb-0 gl-mt-3 gl-line-clamp-2">
          {{
            s__(
              "AiGovernance|See your organization's Claude activity in the AI Governance audit log.",
            )
          }}
        </p>

        <template v-if="integration">
          <div class="gl-mt-2 gl-text-sm">
            <gl-link
              v-if="auditEventsPath"
              :href="auditEventsPath"
              data-testid="anthropic-compliance-audit-events-link"
            >
              {{ s__('AiGovernance|View log') }}
            </gl-link>
          </div>

          <!-- The last sync, not when syncing stopped, is how far the audit log is complete. -->
          <p
            v-if="integration.lastSuccessfulSyncAt"
            class="gl-mb-0 gl-mt-2 gl-text-sm"
            data-testid="anthropic-compliance-last-sync"
          >
            <gl-sprintf :message="s__('AiGovernance|Audit log updated %{timeAgo}')">
              <template #timeAgo>
                <time-ago-tooltip :time="integration.lastSuccessfulSyncAt" />
              </template>
            </gl-sprintf>
          </p>
          <p
            v-else-if="integration.enabled"
            class="gl-mb-0 gl-mt-2 gl-text-sm"
            data-testid="anthropic-compliance-last-sync"
          >
            {{ s__('AiGovernance|Waiting for the first sync.') }}
          </p>

          <template v-if="disabledReasonMessage">
            <div class="gl-mt-2 gl-flex gl-flex-wrap gl-items-center gl-gap-3 gl-text-sm">
              <span
                class="gl-inline-flex gl-items-center gl-gap-1 gl-text-danger"
                data-testid="anthropic-compliance-disabled-reason"
              >
                <gl-icon name="warning" :size="16" />
                {{ disabledReasonMessage.title }}
              </span>
              <template v-if="canManage">
                <gl-link
                  v-if="isRejectedKey"
                  :href="keyPagePath"
                  data-testid="anthropic-compliance-disabled-reason-action"
                >
                  {{ disabledReasonMessage.action }}
                </gl-link>
                <gl-button
                  v-else
                  variant="link"
                  :loading="isSubmitting"
                  data-testid="anthropic-compliance-disabled-reason-action"
                  @click="recheck"
                >
                  {{ disabledReasonMessage.action }}
                </gl-button>
              </template>
            </div>
            <p
              class="gl-mb-0 gl-mt-2 gl-text-sm gl-text-subtle"
              data-testid="anthropic-compliance-disabled-reason-body"
            >
              {{ disabledReasonMessage.body }}
            </p>
          </template>
          <p
            v-if="recheckNotice"
            class="gl-mb-0 gl-mt-2 gl-text-sm"
            data-testid="anthropic-compliance-recheck"
          >
            {{ recheckNotice }}
          </p>
          <div class="gl-sr-only" role="status">{{ recheckNotice }}</div>
        </template>
      </div>
    </div>

    <gl-alert
      v-if="loadError"
      variant="danger"
      :dismissible="false"
      data-testid="anthropic-compliance-load-error"
    >
      {{ $options.i18n.genericError }}
    </gl-alert>

    <gl-alert
      v-if="actionError"
      variant="danger"
      data-testid="anthropic-compliance-action-error"
      @dismiss="actionError = ''"
    >
      {{ actionError }}
    </gl-alert>

    <gl-modal
      :visible="isRemoveModalVisible"
      modal-id="anthropic-compliance-remove-modal"
      :title="s__('AiGovernance|Remove the Claude Compliance API?')"
      :action-primary="removeModalPrimaryAction"
      :action-cancel="$options.removeModalCancelAction"
      size="sm"
      data-testid="anthropic-compliance-remove-modal"
      @primary.prevent="remove"
      @change="isRemoveModalVisible = $event"
      @hidden="restoreFocus"
    >
      {{
        s__(
          'AiGovernance|GitLab no longer retrieves Claude activity for your organization, and the saved key is removed. Past activity stays in the audit log. To start again, enable it with a new key.',
        )
      }}
    </gl-modal>
  </article>
</template>
