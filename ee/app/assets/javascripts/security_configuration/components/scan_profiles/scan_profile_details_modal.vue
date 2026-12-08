<script>
import {
  GlAlert,
  GlModal,
  GlBadge,
  GlButton,
  GlSkeletonLoader,
  GlIcon,
  GlPopover,
} from '@gitlab/ui';
import { s__, __, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import queryProfile from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile.query.graphql';
import queryVariables from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_variables.query.graphql';
import { SCAN_PROFILE_CATEGORIES } from '~/security_configuration/constants';
import ScanTriggersDetail from './scan_triggers_detail.vue';
import AdvancedConfigurationTable from './advanced_configuration_table.vue';
import {
  classifyConfigurationVariables,
  managedByLabel,
  postReviewThreadsFor,
  resolveTriggers,
} from './utils';
import InsufficientPermissionsPopover from './insufficient_permissions_popover.vue';

const i18n = {
  modalAriaLabel: s__('ScanProfiles|Scan profile details'),
  modalTitleTemplate: s__('ScanProfiles|%{scanTypeName} profile'),
  infoPopoverTitle: s__('ScanProfiles|What are configuration profiles?'),
  infoPopoverDetails: s__(
    'ScanProfiles|Configuration profiles are reusable settings templates for security tools. Create and manage profiles once, then apply them to multiple projects to ensure consistent security coverage.',
  ),
  profileSubtitle: s__('ScanProfiles|View profile settings and associated projects.'),
  applyProfile: s__('ScanProfiles|Apply profile'),
  currentlyActive: s__('ScanProfiles|Currently active'),
  generalDetails: s__('ScanProfiles|General Details'),
  generalDetailsInfo: s__('ScanProfiles|Information about this configuration profile.'),
  scanTriggers: s__('ScanProfiles|Scan triggers'),
  scanTriggersInfo: s__('ScanProfiles|When and how scans are run.'),
  description: __('Description'),
  analyzerType: __('Analyzer type'),
};

export default {
  name: 'ScanProfileDetailsModal',

  components: {
    GlAlert,
    GlModal,
    GlBadge,
    GlButton,
    GlSkeletonLoader,
    GlIcon,
    GlPopover,
    ScanTriggersDetail,
    AdvancedConfigurationTable,
    InsufficientPermissionsPopover,
  },

  inject: { canApplyProfiles: { default: false }, rootGroupName: { default: '' } },

  props: {
    visible: {
      type: Boolean,
      required: true,
    },
    profileId: {
      type: String,
      required: true,
    },
    scanType: {
      type: String,
      required: false,
      default: '',
    },
    isAttached: {
      type: Boolean,
      required: false,
      default: false,
    },
    withApplyAction: {
      type: Boolean,
      required: false,
      default: true,
    },
  },
  emits: ['close', 'apply'],

  data() {
    return {
      modalId: 'scan-profile-details-modal',
      profile: null,
      variableDefinitions: {},
      hasVariablesLoadError: false,
      loading: 0, // Initialized to 0 as this is used by a "loadingKey". See https://apollo.vuejs.org/api/smart-query.html#options
    };
  },

  apollo: {
    profile: {
      query: queryProfile,
      skip() {
        return !this.profileId;
      },
      variables() {
        return { id: this.profileId };
      },
      update(data) {
        return data?.securityScanProfile || null;
      },
      loadingKey: 'loading',
      error() {
        this.profile = null;
      },
    },
    variableDefinitions: {
      query: queryVariables,
      skip() {
        return !this.currentScanType;
      },
      variables() {
        return { scanType: this.currentScanType };
      },
      update(data) {
        return Object.fromEntries(
          (data?.securityScanProfileVariables ?? []).map((variable) => [variable.key, variable]),
        );
      },
      loadingKey: 'loading',
      result({ data }) {
        if (!data) return;

        this.hasVariablesLoadError = false;
      },
      error(error) {
        this.hasVariablesLoadError = true;
        Sentry.captureException(error);
      },
    },
  },

  computed: {
    currentScanType() {
      return this.profile?.scanType || this.scanType;
    },
    scanTypeDisplayName() {
      return SCAN_PROFILE_CATEGORIES[this.currentScanType]?.name || this.currentScanType;
    },
    modalTitle() {
      if (!this.scanTypeDisplayName) return '';
      return sprintf(i18n.modalTitleTemplate, { scanTypeName: this.scanTypeDisplayName });
    },
    profileName() {
      return this.profile?.name;
    },
    profileHelpLink() {
      return SCAN_PROFILE_CATEGORIES[this.scanType]?.helpLink;
    },
    advancedConfiguration() {
      return classifyConfigurationVariables({
        scanType: this.currentScanType,
        triggers: this.profile?.triggers ?? [],
        triggerSettings: this.profile?.triggerSettings ?? [],
        variableDefinitions: this.variableDefinitions,
      });
    },
    managedByName() {
      return managedByLabel(this.profile, this.rootGroupName);
    },
    triggers() {
      const backendTriggers = this.profile?.triggers;

      if (!backendTriggers) return [];

      const scanType = this.profile?.scanType || this.scanType;

      return resolveTriggers(backendTriggers, scanType).map((definition) => ({
        ...definition,
        postReviewThreads: postReviewThreadsFor(
          this.profile.triggerSettings,
          definition.triggerType,
        ),
        variableRows: this.advancedConfiguration.rowsByTrigger.get(definition.triggerType) ?? [],
      }));
    },
  },

  watch: {
    visible(isVisible) {
      if (isVisible) {
        this.profile = null;
        if (this.profileId) {
          this.$apollo.queries.profile.refetch();
        }
        if (this.hasVariablesLoadError && this.currentScanType) {
          this.$apollo.queries.variableDefinitions.refetch();
        }
      }
    },
  },

  methods: {
    close() {
      this.$emit('close');
    },
    applyProfile() {
      this.$emit('apply', this.profile.id);
    },
  },

  i18n,
};
</script>
<template>
  <gl-modal
    :modal-id="modalId"
    :visible="visible"
    :aria-label="modalTitle || $options.i18n.modalAriaLabel"
    size="lg"
    modal-class="scanner-profile-modal"
    @hidden="close"
  >
    <template #modal-title>
      <span>{{ modalTitle }}</span>
      <gl-icon id="header-info" name="question-o" class="gl-link gl-mb-1 gl-ml-1" />
      <gl-popover target="header-info" :title="$options.i18n.infoPopoverTitle">
        {{ $options.i18n.infoPopoverDetails }}
      </gl-popover>
    </template>

    <div v-if="loading > 0" class="gl-py-6">
      <gl-skeleton-loader :lines="3" />
    </div>

    <div v-else-if="profile && !hasVariablesLoadError">
      <div class="gl-border-t gl-border-b gl-mb-5 gl-border-default gl-py-5">
        <div class="gl-align-items-start gl-flex gl-justify-between">
          <div class="gl-display-flex gl-flex-direction-column gl-gap-2">
            <h3 class="gl-font-lg gl-font-weight-bold gl-m-0 gl-mb-1">
              {{ profileName }}
            </h3>
            <span class="gl-font-sm gl-text-subtle">
              {{ $options.i18n.profileSubtitle }}
            </span>
          </div>
          <div class="gl-flex gl-items-center gl-gap-5">
            <gl-badge data-testid="managed-by">{{ managedByName }}</gl-badge>
            <div
              v-if="withApplyAction && !isAttached"
              id="modal-apply-button"
              class="gl-self-center"
            >
              <gl-button variant="confirm" :disabled="!canApplyProfiles" @click="applyProfile">
                {{ $options.i18n.applyProfile }}
                <gl-icon v-if="!canApplyProfiles" name="lock" class="gl-ml-2" />
              </gl-button>
              <insufficient-permissions-popover
                v-if="!canApplyProfiles"
                target="modal-apply-button"
                placement="top"
              />
            </div>
            <span
              v-else-if="withApplyAction"
              class="gl-font-weight-bold gl-self-center gl-text-success"
            >
              {{ $options.i18n.currentlyActive }}
            </span>
          </div>
        </div>
      </div>

      <div class="gl-mb-5">
        <h4 class="gl-font-sm gl-heading-4 gl-mb-2">
          {{ $options.i18n.generalDetails }}
        </h4>
        <p class="gl-font-sm gl-m-0 gl-text-subtle">
          {{ $options.i18n.generalDetailsInfo }}
        </p>
      </div>

      <div class="gl-mb-5">
        <h4 class="gl-font-sm gl-heading-4 gl-mb-2">
          {{ $options.i18n.description }}
        </h4>
        <p class="gl-font-sm gl-m-0 gl-text-subtle">
          {{ profile.description }}
        </p>
      </div>

      <div class="gl-mb-5">
        <h4 class="gl-font-sm gl-heading-4 gl-mb-2">
          {{ $options.i18n.analyzerType }}
        </h4>
        <p class="gl-font-sm gl-m-0 gl-text-subtle">
          {{ scanTypeDisplayName }}
        </p>
      </div>

      <div class="gl-mb-5">
        <h4 class="gl-font-sm gl-heading-4 gl-mb-2">
          {{ $options.i18n.scanTriggers }}
        </h4>
        <p class="gl-font-sm gl-m-0 gl-text-subtle">
          {{ $options.i18n.scanTriggersInfo }}
        </p>
      </div>

      <scan-triggers-detail
        :profile-help-link="profileHelpLink"
        :triggers="triggers"
        :variable-definitions="variableDefinitions"
      />

      <div v-if="advancedConfiguration.profileRows.length" class="gl-mt-5">
        <h4 class="gl-font-sm gl-heading-4 gl-mb-2">
          {{ s__('ScanProfiles|Advanced configuration') }}
        </h4>
        <p class="gl-font-sm gl-mb-3 gl-text-subtle">
          {{
            s__('ScanProfiles|Settings passed to the analyzer that override its default behavior.')
          }}
        </p>
        <advanced-configuration-table
          :caption="s__('ScanProfiles|Settings that apply across this profile')"
          :rows="advancedConfiguration.profileRows"
          :variable-definitions="variableDefinitions"
        />
      </div>
    </div>

    <gl-alert v-else-if="hasVariablesLoadError" variant="danger" :dismissible="false">
      {{ s__('SecurityConfiguration|Failed to load scan profile settings.') }}
    </gl-alert>
    <template #modal-footer>
      <div></div>
    </template>
  </gl-modal>
</template>
