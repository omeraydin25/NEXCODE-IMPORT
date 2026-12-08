<script>
import {
  GlButton,
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlIcon,
  GlModal,
  GlTooltipDirective,
} from '@gitlab/ui';
import PreScanVerificationConfigurator from 'ee/security_configuration/dast_pre_scan_verification/components/pre_scan_verification_configurator.vue';
import ScanTypeBadge from 'ee/security_configuration/dast_profiles/components/dast_scan_type_badge.vue';
import { visitUrl } from '~/lib/utils/url_utility';
import { __, s__ } from '~/locale';
import glFeatureFlagMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { LEARN_MORE_TEXT, MAX_DAST_PROFILES_COUNT, SAVED_TAB_TABLE_FIELDS } from '../../constants';
import { removeProfile } from '../../graphql/cache_utils';
import dastProfileDelete from '../../graphql/dast_profile_delete.mutation.graphql';
import dastProfileRunMutation from '../../graphql/dast_profile_run.mutation.graphql';
import dastProfilesQuery from '../../graphql/dast_profiles.query.graphql';
import handlesErrors from '../../mixins/handles_errors';
import BaseTab from './base_tab.vue';

export default {
  name: 'TabsSaved',
  query: dastProfilesQuery,
  components: {
    GlButton,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlIcon,
    GlModal,
    BaseTab,
    PreScanVerificationConfigurator,
    ScanTypeBadge,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [handlesErrors, glFeatureFlagMixin()],
  inject: ['canEditOnDemandScans', 'projectPath'],
  maxItemsCount: MAX_DAST_PROFILES_COUNT,
  tableFields: SAVED_TAB_TABLE_FIELDS,
  deleteScanModalId: `delete-scan-modal`,
  i18n: {
    emptyStateText: LEARN_MORE_TEXT,
    moreActions: __('More actions'),
    editProfile: s__('OnDemandScans|Edit profile'),
    editButtonLabel: __('Edit'),
    deleteButtonLabel: __('Delete'),
    deleteProfile: s__('OnDemandScans|Delete profile'),
    verifyConfigurationLabel: s__('OnDemandScans|Verify configuration'),
  },
  data() {
    return {
      runningScanId: null,
      deletingScanId: null,
    };
  },
  methods: {
    async runScan({ id }) {
      this.resetActionError();
      this.runningScanId = id;

      try {
        const {
          data: {
            dastProfileRun: { pipelineUrl, errors },
          },
        } = await this.$apollo.mutate({
          mutation: dastProfileRunMutation,
          variables: {
            input: {
              id,
            },
          },
        });

        if (errors.length) {
          this.handleActionError(errors[0]);
          this.runningScanId = null;
        } else {
          visitUrl(pipelineUrl);
        }
      } catch (exception) {
        this.handleActionError(
          s__('OnDemandScans|Could not run the scan. Please try again.'),
          exception,
        );
        this.runningScanId = null;
      }
    },
    prepareProfileDeletion(profileId) {
      this.deletingScanId = profileId;
      this.$refs[this.$options.deleteScanModalId].show();
    },
    async deleteProfile() {
      this.resetActionError();

      try {
        await this.$apollo.mutate({
          mutation: dastProfileDelete,
          variables: {
            input: {
              id: this.deletingScanId,
            },
          },
          update: (store, { data = {} }) => {
            const errors = data.dastProfileDelete?.errors ?? [];

            if (errors.length) {
              this.handleActionError(errors[0]);
            } else {
              removeProfile({
                profileId: this.deletingScanId,
                store,
                queryBody: {
                  query: dastProfilesQuery,
                  variables: {
                    fullPath: this.projectPath,
                  },
                },
              });
            }
          },
          optimisticResponse: {
            __typename: 'Mutation',
            dastProfileDelete: {
              __typename: 'DastProfileDeletePayload',
              errors: [],
            },
          },
        });
      } catch (exception) {
        this.handleActionError(
          s__(
            'OnDemandScans|Could not delete saved scan. Please refresh the page, or try again later.',
          ),
          exception,
        );
      }
    },
    cancelDeletion() {
      this.deletingScanId = null;
    },
    openSidebar() {
      this.$refs.verification.openSidebar();
    },
    actionDisclosureItemsConfig(item) {
      const actionItems = [];

      if (item.editPath) {
        actionItems.push({
          href: item.editPath,
          text: this.$options.i18n.editButtonLabel,
          extraAttrs: {
            'aria-label': this.$options.i18n.editProfile,
            'data-testid': 'edit-scan-button-desktop',
          },
        });
      }

      if (this.glFeatures.dastPreScanVerification) {
        actionItems.push({
          text: this.$options.i18n.verifyConfigurationLabel,
          action: () => this.openSidebar(),
          extraAttrs: {
            'aria-label': this.$options.i18n.verifyConfigurationLabel,
            'data-testid': 'verify-scan-button-desktop',
          },
        });
      }

      actionItems.push({
        text: this.$options.i18n.deleteButtonLabel,
        action: () => this.prepareProfileDeletion(item.id),
        variant: 'danger',
        extraAttrs: {
          'aria-label': this.$options.i18n.deleteProfile,
          'data-testid': 'delete-scan-button-desktop',
          boundary: 'viewport',
          variant: 'danger',
        },
      });

      return actionItems;
    },
  },
};
</script>

<template>
  <base-tab
    :max-items-count="$options.maxItemsCount"
    :query="$options.query"
    :query-variables="$options.queryVariables"
    :title="s__('OnDemandScans|Scan library')"
    :fields="$options.tableFields"
    :empty-state-title="s__('OnDemandScans|There are no saved scans.')"
    :empty-state-text="$options.i18n.emptyStateText"
    v-bind="$attrs"
  >
    <template v-if="hasActionError" #error>
      {{ actionErrorMessage }}
    </template>

    <template #after-name="item">
      <template v-if="item.branch"> <gl-icon name="branch" /> {{ item.branch.name }} </template>
    </template>

    <template #cell(scanType)="{ value }">
      <scan-type-badge :scan-type="value" />
    </template>

    <template #cell(actions)="{ item }">
      <div
        v-if="canEditOnDemandScans"
        data-testid="saved-scanners-actions"
        class="gl-text-right @md/panel:gl-w-full"
      >
        <gl-button
          size="small"
          data-testid="dast-scan-run-button"
          :loading="runningScanId === item.id"
          :disabled="Boolean(runningScanId)"
          @click="runScan(item)"
        >
          {{ s__('OnDemandScans|Run scan') }}
        </gl-button>

        <!-- More actions for desktop -->
        <gl-disclosure-dropdown
          v-gl-tooltip="{ delay: { show: 700, hide: 200 } }"
          text-sr-only
          no-caret
          right
          category="tertiary"
          size="small"
          icon="ellipsis_v"
          class="gl-hidden @md/panel:!gl-inline-flex"
          toggle-class="!gl-border-0 !gl-shadow-none"
          :toggle-text="$options.i18n.moreActions"
          :title="$options.i18n.moreActions"
        >
          <gl-disclosure-dropdown-item
            v-for="disclosureItem in actionDisclosureItemsConfig(item)"
            :key="disclosureItem.text"
            :item="disclosureItem"
          />
        </gl-disclosure-dropdown>

        <!-- More actions for mobile -->
        <gl-button
          v-if="item.editPath"
          :href="item.editPath"
          :aria-label="$options.i18n.editProfile"
          category="tertiary"
          class="@md/panel:gl-hidden"
          size="small"
          data-testid="edit-scan-button-mobile"
        >
          {{ $options.i18n.editButtonLabel }}
        </gl-button>
        <gl-button
          v-if="glFeatures.dastPreScanVerification"
          :aria-label="$options.i18n.verifyConfigurationLabel"
          category="tertiary"
          class="@md/panel:gl-hidden"
          icon="review-checkmark"
          data-testid="verify-scan-button-mobile"
          size="small"
          @click="openSidebar"
        />
        <gl-button
          category="tertiary"
          icon="remove"
          variant="danger"
          size="small"
          class="@md/panel:gl-hidden"
          data-testid="delete-scan-button-mobile"
          :aria-label="$options.i18n.deleteProfile"
          @click="prepareProfileDeletion(item.id)"
        />
      </div>
    </template>

    <gl-modal
      :ref="$options.deleteScanModalId"
      :modal-id="$options.deleteScanModalId"
      :title="s__('OnDemandScans|Are you sure you want to delete this scan?')"
      :ok-title="$options.i18n.deleteButtonLabel"
      ok-variant="danger"
      body-class="gl-hidden"
      lazy
      @ok="deleteProfile"
      @cancel="cancelDeletion"
    />

    <pre-scan-verification-configurator
      v-if="glFeatures.dastPreScanVerification"
      ref="verification"
      :show-trigger="false"
    />
  </base-tab>
</template>
