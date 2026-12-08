<script>
import {
  GlBadge,
  GlButton,
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlEmptyState,
  GlSearchBoxByType,
  GlTab,
  GlTabs,
  GlToastMixin,
  GlTooltipDirective,
} from '@gitlab/ui';
import EMPTY_STATE_SVG from '@gitlab/svgs/dist/illustrations/empty-state/empty-secure-md.svg?url';
import { escape, isEqual } from 'lodash-es';
import { createAlert } from '~/alert';
import { TYPENAME_GROUP } from '~/graphql_shared/constants';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { confirmAction } from '~/lib/utils/confirm_via_gl_modal/confirm_via_gl_modal';
import { __, n__, s__, sprintf } from '~/locale';
import {
  SCAN_PROFILE_I18N,
  SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION,
} from '~/security_configuration/constants';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { InternalEvents } from '~/tracking';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import glFeatureFlagMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import groupAvailableSecurityScanProfilesQuery from 'ee/security_configuration/graphql/scan_profiles/group_available_security_scan_profiles.query.graphql';
import attachMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_attach.mutation.graphql';
import detachMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_detach.mutation.graphql';
import createMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_create.mutation.graphql';
import updateMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_update.mutation.graphql';
import InsufficientPermissionsPopover from './insufficient_permissions_popover.vue';
import ProfileListDrawer from './profile_list_drawer.vue';
import TriagePresetCapabilities from './triage_preset_capabilities.vue';
import TriageProfileForm from './triage_profile_form.vue';
import {
  buildTriageTriggers,
  duplicateProfileName,
  filterProfilesBySearch,
  getTriagePresets,
  hasTriageSettingErrors,
  scanTypeName,
  managedByLabel,
  selectionLabel,
  triageDefaultConfiguration,
} from './utils';

const FLASH_CONTAINER_CLASS = 'js-triage-profile-drawer-flash-container';
const STANDARD_TRIAGE_PRESET_NAME = 'Triage and Remediation (Standard)';

const i18n = {
  generalDetails: s__('ScanProfiles|General details'),
  description: s__('ScanProfiles|Description'),
  profileType: s__('ScanProfiles|Profile type'),
  managedBy: s__('ScanProfiles|Managed by'),
  searchPlaceholder: s__('ScanProfiles|Search profiles...'),
  noResults: s__('ScanProfiles|No profiles match your search.'),
  createProfile: s__('SecurityConfiguration|Create profile'),
  newProfile: s__('ScanProfiles|Create new profile'),
  createTriageProfile: s__(
    'SecurityConfiguration|Create an Automated Triage and Remediation profile',
  ),
  createError: s__('SecurityConfiguration|Failed to create “%{profileName}”.'),
  createRefetchError: s__(
    'SecurityConfiguration|“%{profileName}” was created, but the list could not be refreshed. Please refresh the page.',
  ),
  createSuccess: s__('ScanProfiles|Profile %{profileName} created'),
  editTriageProfile: s__('SecurityConfiguration|Edit an Automated Triage and Remediation profile'),
  saveChanges: s__('SecurityConfiguration|Save changes'),
  updateError: s__('SecurityConfiguration|Failed to update “%{profileName}”.'),
  updateRefetchError: s__(
    'SecurityConfiguration|“%{profileName}” was updated, but the list could not be refreshed. Please refresh the page.',
  ),
  managedNotEditable: s__(
    "SecurityConfiguration|GitLab-managed profiles can't be edited. Duplicate to make a customized version.",
  ),
};

export default {
  name: 'TriageProfileDrawer',
  components: {
    CrudComponent,
    GlBadge,
    GlButton,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlEmptyState,
    GlSearchBoxByType,
    GlTab,
    GlTabs,
    InsufficientPermissionsPopover,
    ProfileListDrawer,
    TriagePresetCapabilities,
    TriageProfileForm,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [GlToastMixin, InternalEvents.mixin(), glFeatureFlagMixin()],
  inject: {
    groupFullPath: {},
    rootGroupId: { default: '' },
    rootGroupName: { default: '' },
  },
  props: {
    open: {
      type: Boolean,
      required: false,
      default: false,
    },
    project: {
      type: Object,
      required: false,
      default: null,
    },
    presetId: {
      type: String,
      required: false,
      default: '',
    },
    bulkItemIds: {
      type: Array,
      required: false,
      default: () => [],
    },
    detailsOnly: {
      type: Boolean,
      required: false,
      default: false,
    },
    profile: {
      type: Object,
      required: false,
      default: null,
    },
    entryPoint: {
      type: String,
      required: true,
    },
  },
  emits: ['close', 'applied', 'turned-off'],
  data() {
    return {
      allProfiles: [],
      groupId: '',
      userPermissions: {},
      draft: null,
      isSaving: false,
      selectedId: '',
      searchTerm: '',
      hasLoadError: false,
      isConfirming: false,
      isApplying: false,
      isTurningOff: false,
      isHidden: false,
    };
  },
  apollo: {
    allProfiles: {
      query: groupAvailableSecurityScanProfilesQuery,
      skip() {
        return !this.open || this.detailsOnly;
      },
      variables() {
        return {
          fullPath: this.groupFullPath,
          gitlabRecommended: this.glFeatures.triageAndRemediationProfileAuthoring
            ? undefined
            : true,
        };
      },
      update(data) {
        return data?.group?.availableSecurityScanProfiles ?? [];
      },
      result({ data }) {
        if (!data) return;

        this.hasLoadError = false;
        this.groupId = data.group?.id ?? '';
        this.userPermissions = data.group?.userPermissions ?? {};
      },
      error(error) {
        this.hasLoadError = true;
        createAlert({
          message: s__('SecurityConfiguration|Failed to load triage and remediation profiles.'),
          containerSelector: `.${FLASH_CONTAINER_CLASS}`,
        });
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    presets() {
      if (this.detailsOnly) {
        return this.profile ? [this.profile] : [];
      }

      return getTriagePresets(this.allProfiles);
    },
    filteredPresets() {
      return filterProfilesBySearch(this.presets, this.searchTerm);
    },
    showNoResults() {
      return this.searchTerm.trim().length > 0 && this.filteredPresets.length === 0;
    },
    selectedPreset() {
      return (
        this.presets.find(({ id }) => id === this.selectedId) ??
        this.presets.find(({ id }) => id === this.presetId) ??
        this.presets.find(this.isRecommended) ??
        this.presets[0]
      );
    },
    isLoading() {
      return this.$apollo.queries.allProfiles.loading;
    },
    generalDetails() {
      return [
        { label: i18n.description, value: this.selectedPreset.description },
        { label: i18n.profileType, value: scanTypeName(this.selectedPreset.scanType) },
        {
          label: i18n.managedBy,
          value: managedByLabel(this.selectedPreset, this.rootGroupName),
          isBadge: true,
        },
      ];
    },
    isAuthoringEnabled() {
      return Boolean(this.glFeatures.triageAndRemediationProfileAuthoring && !this.detailsOnly);
    },
    canCreate() {
      return Boolean(this.userPermissions.createSecurityScanProfiles);
    },
    isListHidden() {
      return this.detailsOnly || Boolean(this.draft);
    },
    // Profiles belong to the top-level group, which is not the queried one on a subgroup page.
    rootNamespaceId() {
      return this.rootGroupId ? convertToGraphQLId(TYPENAME_GROUP, this.rootGroupId) : this.groupId;
    },
    canUpdate() {
      return Boolean(this.userPermissions.updateSecurityScanProfiles);
    },
    canAuthor() {
      return this.isAuthoringEnabled && (this.canCreate || this.canUpdate);
    },
    isEditing() {
      return Boolean(this.draft?.profileId);
    },
    hasSettingErrors() {
      return (
        this.isEditing && hasTriageSettingErrors(this.draft.triggers, this.draft.triggerSettings)
      );
    },
    submitDisabledReason() {
      return this.hasSettingErrors ? s__('ScanProfiles|Fix the highlighted fields.') : '';
    },
    editItem() {
      return { text: __('Edit') };
    },
    duplicateItem() {
      return { text: __('Duplicate') };
    },
    isSelectedManaged() {
      return Boolean(this.selectedPreset.gitlabRecommended);
    },
    editTooltip() {
      return this.isSelectedManaged ? i18n.managedNotEditable : '';
    },
    formProfileType() {
      return scanTypeName(SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION);
    },
    formManagedBy() {
      return managedByLabel({ gitlabRecommended: false }, this.rootGroupName);
    },
    isSelectedApplied() {
      return this.isApplied(this.selectedPreset);
    },
    canTurnOff() {
      return Boolean(this.project) && this.isAuthoringEnabled && this.isSelectedApplied;
    },
    turnOffItem() {
      return { text: s__('ScanProfiles|Turn off'), variant: 'danger' };
    },
    isBulk() {
      return this.bulkItemIds.length > 0;
    },
    groupIds() {
      return this.bulkItemIds.filter((id) => id.includes('Group'));
    },
    projectIds() {
      return this.project
        ? [this.project.id]
        : this.bulkItemIds.filter((id) => id.includes('Project'));
    },
    selectionLabel() {
      return selectionLabel(this.projectIds.length, this.groupIds.length);
    },
    title() {
      if (this.isEditing) return i18n.editTriageProfile;
      if (this.draft) return i18n.createTriageProfile;

      if (this.detailsOnly) {
        return s__('SecurityConfiguration|Automated Triage and Remediation profile details');
      }

      if (!this.isBulk) {
        return s__('SecurityConfiguration|Select an Automated Triage and Remediation profile');
      }

      return n__(
        'SecurityConfiguration|Select an Automated Triage and Remediation profile for %d item',
        'SecurityConfiguration|Select an Automated Triage and Remediation profile for %d items',
        this.bulkItemIds.length,
      );
    },
    trackingMode() {
      if (this.detailsOnly || !(this.project || this.isBulk)) return 'details';

      return this.isBulk ? 'bulk' : 'single';
    },
    applyProfileTooltip() {
      return this.isSelectedApplied
        ? s__('SecurityConfiguration|This profile is already applied.')
        : '';
    },
  },
  watch: {
    open(isOpen) {
      if (isOpen) {
        this.selectedId = '';
        this.searchTerm = '';
        this.draft = null;
        this.dismissAlert();
        this.isHidden = false;
        this.trackEvent('open_triage_profile_drawer', {
          label: this.entryPoint,
          property: this.trackingMode,
        });
      }
    },
  },
  methods: {
    isSelected(preset) {
      return preset.id === this.selectedPreset?.id;
    },
    isRecommended(preset) {
      return preset.name === STANDARD_TRIAGE_PRESET_NAME;
    },
    isApplied(preset) {
      return Boolean(this.project) && preset.id === this.presetId;
    },
    openCreate() {
      this.draft = {
        source: this.presets.find(this.isRecommended) ?? this.presets[0],
        name: '',
        description: '',
      };
    },
    openDuplicate() {
      const { name, description } = this.selectedPreset;

      this.draft = {
        source: this.selectedPreset,
        name: duplicateProfileName(
          name,
          this.presets.map((preset) => preset.name),
        ),
        description,
      };
    },
    openEdit() {
      if (this.isSelectedManaged) return;

      const { id, name, description, triggers, triggerSettings } = this.selectedPreset;

      this.draft = {
        profileId: id,
        name,
        description,
        triggers: [...triggers],
        triggerSettings,
      };
    },
    cancelForm() {
      if (this.isSaving) return;

      this.dismissAlert();
      this.draft = null;
    },
    toggleTrigger({ triggerType, enabled }) {
      const others = this.draft.triggers.filter((type) => type !== triggerType);

      this.draft.triggers = enabled ? [...others, triggerType] : others;
    },
    updateSetting({ triggerType, key, value }) {
      const { triggerSettings } = this.draft;
      const stored = triggerSettings.find((setting) => setting.triggerType === triggerType);
      const configuration = {
        ...triageDefaultConfiguration(triggerType),
        ...stored?.configuration,
        [key]: value,
      };

      this.draft.triggerSettings = stored
        ? triggerSettings.map((setting) =>
            setting === stored ? { ...setting, configuration } : setting,
          )
        : [...triggerSettings, { triggerType, configuration }];
    },
    buildUpdateInput({ name, description }) {
      const { profileId, triggers, triggerSettings } = this.draft;
      const input = { id: profileId, name, description };
      const sorted = (list) => [...list].sort();

      if (
        !isEqual(sorted(triggers), sorted(this.selectedPreset.triggers)) ||
        !isEqual(triggerSettings, this.selectedPreset.triggerSettings)
      ) {
        input.stripDefaults = false;
        input.triggers = buildTriageTriggers(triggers, triggerSettings);
      }

      return input;
    },
    async updateProfile({ name, description }) {
      if (this.isSaving) return;

      const { projectCount } = this.selectedPreset;
      this.dismissAlert();
      this.isSaving = true;
      try {
        const { data } = await this.$apollo.mutate({
          mutation: updateMutation,
          variables: { input: this.buildUpdateInput({ name, description }) },
        });

        const errors = data?.securityScanProfileUpdate?.errors ?? [];
        if (errors.length) {
          await this.showAlert(errors.join(' '));
          return;
        }

        try {
          await this.$apollo.queries.allProfiles.refetch();
        } catch (refetchError) {
          this.draft = null;
          await this.showAlert(sprintf(i18n.updateRefetchError, { profileName: name }));
          Sentry.captureException(refetchError);
          return;
        }

        this.draft = null;
        this.$toast.show(
          projectCount
            ? n__(
                'ScanProfiles|Changes saved and applied to %d project',
                'ScanProfiles|Changes saved and applied to %d projects',
                projectCount,
              )
            : s__('ScanProfiles|Changes saved'),
        );
      } catch (error) {
        await this.showAlert(
          error?.graphQLErrors?.[0]?.message || sprintf(i18n.updateError, { profileName: name }),
        );
        Sentry.captureException(error);
      } finally {
        this.isSaving = false;
      }
    },
    async saveProfile({ name, description }) {
      if (this.isEditing) {
        await this.updateProfile({ name, description });
        return;
      }

      if (this.isSaving) return;

      this.dismissAlert();
      this.isSaving = true;
      try {
        const { data } = await this.$apollo.mutate({
          mutation: createMutation,
          variables: {
            input: {
              namespaceId: this.rootNamespaceId,
              scanType: SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION,
              name,
              description,
              stripDefaults: false,
              triggers: buildTriageTriggers(
                this.draft.source.triggers,
                this.draft.source.triggerSettings,
              ),
            },
          },
        });

        const { errors = [], scanProfile } = data?.securityScanProfileCreate ?? {};
        if (errors.length) {
          await this.showAlert(errors.join(' '));
          return;
        }

        try {
          await this.$apollo.queries.allProfiles.refetch();
        } catch (refetchError) {
          // The profile exists, so close the form: a retry would hit the duplicate-name error.
          this.draft = null;
          await this.showAlert(sprintf(i18n.createRefetchError, { profileName: name }));
          Sentry.captureException(refetchError);
          return;
        }

        this.selectedId = scanProfile?.id ?? '';
        this.draft = null;
        this.$toast.show(sprintf(i18n.createSuccess, { profileName: name }));
      } catch (error) {
        await this.showAlert(sprintf(i18n.createError, { profileName: name }));
        Sentry.captureException(error);
      } finally {
        this.isSaving = false;
      }
    },
    handleDrawerClose() {
      if (this.isConfirming || this.isApplying || this.isTurningOff) return;
      if (this.draft) {
        this.cancelForm();
        return;
      }

      this.$emit('close');
    },
    confirmSwitch() {
      const appliedPreset = this.presets.find(({ id }) => id === this.presetId);
      if (!appliedPreset) return true;

      return confirmAction(
        sprintf(
          s__(
            'SecurityConfiguration|New vulnerabilities use %{newPreset}. Existing ones keep what %{oldPreset} already did.',
          ),
          { newPreset: this.selectedPreset.name, oldPreset: appliedPreset.name },
        ),
        {
          title: sprintf(s__('SecurityConfiguration|Switch to %{preset}?'), {
            preset: this.selectedPreset.name,
          }),
          primaryBtnText: s__('SecurityConfiguration|Switch profile'),
        },
      );
    },
    confirmBulkApply() {
      const preset = this.selectedPreset.name;

      return confirmAction(
        sprintf(s__('SecurityConfiguration|%{preset} uses GitLab Credits.'), { preset }),
        {
          title: sprintf(s__('SecurityConfiguration|Apply %{preset} to %{selection}?'), {
            preset,
            selection: this.selectionLabel,
          }),
          primaryBtnText: s__('SecurityConfiguration|Apply profile'),
        },
      );
    },
    confirmTurnOff() {
      return confirmAction(null, {
        title: s__('ScanProfiles|Turn off Automated Triage and Remediation?'),
        modalHtmlMessage: sprintf(
          s__(
            'ScanProfiles|%{strongStart}Automated Triage and Remediation%{strongEnd} stops running on %{strongStart}%{projectName}%{strongEnd}. You can turn it back on at any time.',
          ),
          {
            strongStart: '<strong>',
            strongEnd: '</strong>',
            projectName: escape(this.project.name),
          },
          false,
        ),
        primaryBtnText: s__('ScanProfiles|Turn off'),
        primaryBtnVariant: 'danger',
        cancelBtnText: __('Cancel'),
      });
    },
    async turnOff() {
      if (this.isConfirming || this.isTurningOff) return;

      this.isConfirming = true;
      let confirmed;
      try {
        confirmed = await this.confirmTurnOff();
      } finally {
        this.isConfirming = false;
      }
      if (!confirmed) return;

      this.dismissAlert();
      this.isTurningOff = true;
      try {
        const { data } = await this.$apollo.mutate({
          mutation: detachMutation,
          variables: {
            input: { securityScanProfileId: this.selectedPreset.id, projectIds: [this.project.id] },
          },
        });

        const errors = data?.securityScanProfileDetach?.errors ?? [];
        if (errors.length) {
          await this.showAlert(errors.join(', '));
          return;
        }

        this.$toast.show(
          sprintf(
            s__('ScanProfiles|Automated Triage and Remediation turned off for %{projectName}'),
            { projectName: this.project.name },
          ),
        );
        this.$emit('turned-off', this.selectedPreset);
        this.$emit('close');
      } catch (error) {
        await this.showAlert(
          s__('ScanProfiles|Failed to turn off Automated Triage and Remediation.'),
        );
        Sentry.captureException(error);
      } finally {
        this.isTurningOff = false;
      }
    },
    // The drawer is hidden while the bulk confirmation and request run, so the alert
    // container exists only once it is shown again.
    async showAlert(message) {
      this.isHidden = false;
      await this.$nextTick();
      this.alert = createAlert({ message, containerSelector: `.${FLASH_CONTAINER_CLASS}` });
    },
    dismissAlert() {
      this.alert?.dismiss();
      this.alert = null;
    },
    async applyPreset() {
      if (this.isConfirming || this.isApplying) return;

      this.isConfirming = true;
      this.isHidden = this.isBulk;
      let confirmed;
      try {
        confirmed = await (this.isBulk ? this.confirmBulkApply() : this.confirmSwitch());
      } finally {
        this.isConfirming = false;
      }
      if (!confirmed) {
        if (this.isBulk) this.$emit('close');
        return;
      }

      this.isApplying = true;
      try {
        const { data } = await this.$apollo.mutate({
          mutation: attachMutation,
          variables: {
            input: {
              securityScanProfileId: this.selectedPreset.id,
              groupIds: this.groupIds,
              projectIds: this.projectIds,
            },
          },
        });

        const errors = data?.securityScanProfileAttach?.errors ?? [];
        if (errors.length) {
          await this.showAlert(errors.join(', '));
          return;
        }

        this.$toast.show(
          this.isBulk
            ? sprintf(s__('SecurityConfiguration|%{preset} applied to %{selection}.'), {
                preset: this.selectedPreset.name,
                selection: this.selectionLabel,
              })
            : SCAN_PROFILE_I18N.successApplying,
        );
        this.trackEvent('apply_triage_profile_from_drawer', {
          label: this.entryPoint,
          // Custom profile names are user content, so only GitLab-managed names are tracked.
          property: this.selectedPreset.gitlabRecommended ? this.selectedPreset.name : 'custom',
          value: this.projectIds.length + this.groupIds.length,
        });
        this.$emit('applied', this.selectedPreset);
        this.$emit('close');
      } catch (error) {
        await this.showAlert(SCAN_PROFILE_I18N.errorApplying);
        Sentry.captureException(error);
      } finally {
        this.isApplying = false;
      }
    },
  },
  EMPTY_STATE_SVG,
  FLASH_CONTAINER_CLASS,
  SCAN_PROFILE_I18N,
  i18n,
};
</script>

<template>
  <profile-list-drawer
    :open="open && !isHidden"
    :title="title"
    :loading="isLoading"
    :error="hasLoadError"
    :narrow="isListHidden"
    :show-list="!isListHidden"
    :empty="!presets.length"
    data-testid="triage-profile-drawer"
    @close="handleDrawerClose"
  >
    <div :class="$options.FLASH_CONTAINER_CLASS" class="empty:gl-hidden"></div>

    <template #empty>
      <gl-empty-state
        :svg-path="$options.EMPTY_STATE_SVG"
        :title="s__('SecurityConfiguration|No profiles available')"
        :description="
          s__(
            'SecurityConfiguration|No Automated Triage and Remediation profiles are available for this group.',
          )
        "
        data-testid="triage-profile-empty"
      />
    </template>

    <template #list>
      <div class="gl-mb-3 gl-mr-5">
        <gl-search-box-by-type
          v-model="searchTerm"
          :placeholder="$options.i18n.searchPlaceholder"
          data-testid="triage-profile-search"
        />
      </div>
      <p
        v-if="showNoResults"
        class="gl-my-5 gl-mr-5 gl-text-subtle"
        aria-live="polite"
        data-testid="triage-profile-list-no-results"
      >
        {{ $options.i18n.noResults }}
      </p>
      <ul class="gl-m-0 gl-list-none gl-p-0" data-testid="triage-profile-list">
        <li v-for="preset in filteredPresets" :key="preset.id" class="gl-mr-5">
          <button
            type="button"
            class="gl-w-full gl-cursor-pointer gl-rounded-base gl-border-0 gl-bg-transparent gl-px-4 gl-py-3 gl-text-left"
            :class="{ '!gl-bg-feedback-info': isSelected(preset) }"
            :aria-current="isSelected(preset) ? 'true' : null"
            data-testid="triage-profile-list-item"
            @click="selectedId = preset.id"
          >
            <span class="gl-flex gl-flex-wrap gl-items-center gl-gap-2">
              <span class="gl-font-bold gl-text-default">{{ preset.name }}</span>
              <gl-badge v-if="isApplied(preset)" variant="success" data-testid="applied-badge">
                {{ __('Applied') }}
              </gl-badge>
              <gl-badge
                v-else-if="isRecommended(preset)"
                variant="info"
                data-testid="recommended-badge"
              >
                {{ __('Recommended') }}
              </gl-badge>
            </span>
            <span class="gl-mt-1 gl-line-clamp-2 gl-text-sm gl-text-subtle">
              {{ preset.description }}
            </span>
          </button>
        </li>
      </ul>
      <div
        v-if="isAuthoringEnabled"
        ref="newWrapper"
        class="gl-mr-5 gl-mt-3"
        data-testid="triage-profile-new-wrapper"
      >
        <gl-button
          icon="plus"
          variant="confirm"
          category="secondary"
          class="gl-w-full"
          :disabled="!canCreate || Boolean(draft)"
          data-testid="create-triage-profile-button"
          @click="openCreate"
        >
          {{ $options.i18n.newProfile }}
        </gl-button>
        <insufficient-permissions-popover
          v-if="!canCreate"
          :target="() => $refs.newWrapper"
          :description="$options.SCAN_PROFILE_I18N.noCreatePermission"
        />
      </div>
    </template>

    <template #detail>
      <template v-if="draft">
        <triage-profile-form
          :initial-name="draft.name"
          :initial-description="draft.description"
          :profile-type="formProfileType"
          :managed-by="formManagedBy"
          :submit-text="isEditing ? $options.i18n.saveChanges : $options.i18n.createProfile"
          :is-saving="isSaving"
          :is-submit-disabled="isEditing && (!draft.triggers.length || hasSettingErrors)"
          :submit-disabled-reason="submitDisabledReason"
          @save="saveProfile"
          @cancel="cancelForm"
        />
        <triage-preset-capabilities
          v-if="isEditing"
          class="gl-mt-5"
          editable
          :triggers="draft.triggers"
          :trigger-settings="draft.triggerSettings"
          @toggle="toggleTrigger"
          @update-setting="updateSetting"
        />
      </template>
      <div v-else-if="selectedPreset" data-testid="triage-profile-detail">
        <div class="gl-mb-5 gl-flex gl-items-start gl-justify-between gl-gap-3">
          <div class="gl-flex gl-flex-wrap gl-items-center gl-gap-2">
            <h3 class="gl-heading-3 gl-mb-0">{{ selectedPreset.name }}</h3>
            <gl-badge
              v-if="isApplied(selectedPreset)"
              variant="success"
              data-testid="detail-applied-badge"
            >
              {{ __('Applied') }}
            </gl-badge>
            <gl-badge
              v-else-if="isRecommended(selectedPreset)"
              variant="info"
              data-testid="detail-recommended-badge"
            >
              {{ __('Recommended') }}
            </gl-badge>
          </div>
          <div class="gl-flex gl-shrink-0 gl-gap-3">
            <span
              v-if="(project || isBulk) && !detailsOnly"
              v-gl-tooltip
              :title="applyProfileTooltip"
              class="gl-inline-block gl-shrink-0"
              data-testid="apply-profile-button-wrapper"
            >
              <gl-button
                variant="confirm"
                :disabled="isSelectedApplied"
                :loading="isApplying"
                data-testid="apply-profile-button"
                @click="applyPreset"
              >
                {{ s__('SecurityConfiguration|Apply profile') }}
              </gl-button>
            </span>
            <gl-disclosure-dropdown
              v-if="canAuthor || canTurnOff"
              :toggle-text="__('Actions')"
              text-sr-only
              icon="ellipsis_v"
              category="tertiary"
              no-caret
              placement="bottom-end"
              data-testid="triage-profile-actions"
            >
              <gl-disclosure-dropdown-item
                v-if="canAuthor && canUpdate"
                v-gl-tooltip
                :title="editTooltip"
                :item="editItem"
                :disabled="isSelectedManaged"
                data-testid="edit-triage-profile-button"
                @action="openEdit"
              />
              <gl-disclosure-dropdown-item
                v-if="canAuthor && canCreate"
                :item="duplicateItem"
                data-testid="duplicate-triage-profile-button"
                @action="openDuplicate"
              />
              <gl-disclosure-dropdown-item
                v-if="canTurnOff"
                :item="turnOffItem"
                data-testid="turn-off-triage-profile-button"
                @action="turnOff"
              />
            </gl-disclosure-dropdown>
          </div>
        </div>
        <gl-tabs>
          <gl-tab :title="s__('SecurityConfiguration|Configuration')">
            <crud-component
              class="gl-mb-5"
              :title="$options.i18n.generalDetails"
              is-collapsible
              data-testid="general-details-section"
            >
              <dl class="gl-m-0 gl-flex gl-flex-col gl-gap-3">
                <div
                  v-for="{ label, value, isBadge } in generalDetails"
                  :key="label"
                  class="gl-flex gl-gap-3"
                >
                  <dt class="gl-w-1/3 gl-font-normal gl-text-subtle">{{ label }}</dt>
                  <dd class="gl-m-0 gl-flex-1">
                    <gl-badge v-if="isBadge">{{ value }}</gl-badge>
                    <template v-else>{{ value }}</template>
                  </dd>
                </div>
              </dl>
            </crud-component>
            <triage-preset-capabilities
              :triggers="selectedPreset.triggers"
              :trigger-settings="selectedPreset.triggerSettings"
            />
          </gl-tab>
        </gl-tabs>
      </div>
    </template>
  </profile-list-drawer>
</template>
