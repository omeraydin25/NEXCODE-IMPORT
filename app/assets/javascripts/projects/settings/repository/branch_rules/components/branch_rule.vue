<script>
import { GlBadge, GlButton } from '@gitlab/ui';
import { createAlert } from '~/alert';
import ProtectedBadge from '~/vue_shared/components/badges/protected_badge.vue';
import { s__, sprintf, n__ } from '~/locale';
import squashOptionQuery from '~/projects/settings/branch_rules/queries/squash_option.query.graphql';
import GroupInheritancePopover from '~/vue_shared/components/settings/group_inheritance_popover.vue';
import DisabledByPolicyPopover from '~/projects/settings/branch_rules/components/disabled_by_policy_popover.vue';
import {
  getAccessLevels,
  getAccessLevelsRolesText,
  getAccessLevelsDeployKeysText,
} from '../../../utils';
import GroupBadge from './group_badge.vue';
import PolicyBadge from './policy_badge.vue';

export default {
  name: 'BranchRule',
  components: {
    GlBadge,
    GlButton,
    ProtectedBadge,
    GroupInheritancePopover,
    GroupBadge,
    PolicyBadge,
    DisabledByPolicyPopover,
  },
  apollo: {
    squashOption: {
      query: squashOptionQuery,
      variables() {
        return {
          projectPath: this.projectPath,
        };
      },
      update({ project }) {
        const squashOptions = project?.branchRules?.nodes || [];
        return squashOptions.find((option) => option.id === this.ruleId)?.squashOption;
      },
      error(error) {
        createAlert({ message: error });
      },
    },
  },
  inject: {
    branchRulesPath: {
      default: '',
    },
    showCodeOwners: { default: false },
    showStatusChecks: { default: false },
    showApprovers: { default: false },
    canAdminGroupProtectedBranches: { default: false },
    groupSettingsRepositoryPath: { default: '' },
  },
  props: {
    ruleId: {
      type: String,
      required: true,
    },
    name: {
      type: String,
      required: true,
    },
    projectPath: {
      type: String,
      required: true,
    },
    isDefault: {
      type: Boolean,
      required: false,
      default: false,
    },
    branchProtection: {
      type: Object,
      required: false,
      default: () => {},
    },
    statusChecksTotal: {
      type: Number,
      required: false,
      default: 0,
    },
    approvalRulesTotal: {
      type: Number,
      required: false,
      default: 0,
    },
    matchingBranchesCount: {
      type: Number,
      required: false,
      default: 0,
    },
  },
  data() {
    return {
      squashOption: null,
    };
  },
  computed: {
    // eslint-disable-next-line vue/no-unused-properties -- Used in EE override
    protectedFromPushBySecurityPolicy() {
      return false;
    },
    // Overridden in EE
    isEnforcedByAnyPolicy() {
      return false;
    },
    // Overridden in EE
    showPolicyBadge() {
      return false;
    },
    isWildcard() {
      return this.name.includes('*');
    },
    isProtected() {
      return Boolean(this.branchProtection);
    },
    isGroupLevel() {
      return Boolean(this.branchProtection?.isGroupLevel);
    },
    hasApprovalDetails() {
      return this.approvalDetails.length;
    },
    detailsPath() {
      return `${this.branchRulesPath}?branch=${encodeURIComponent(this.name)}`;
    },
    statusChecksText() {
      return sprintf(s__('BranchRules|%{total} status %{subject}'), {
        total: this.statusChecksTotal,
        subject: n__('check', 'checks', this.statusChecksTotal),
      });
    },
    approvalRulesText() {
      return sprintf(s__('BranchRules|%{total} approval %{subject}'), {
        total: this.approvalRulesTotal,
        subject: n__('rule', 'rules', this.approvalRulesTotal),
      });
    },
    matchingBranchesText() {
      return sprintf(s__('BranchRules|%{total} matching %{subject}'), {
        total: this.matchingBranchesCount,
        subject: n__('branch', 'branches', this.matchingBranchesCount),
      });
    },
    squashSettingText() {
      return sprintf(s__('BranchRules|Squash commits: %{setting}'), {
        setting: this.squashOption?.option,
      });
    },
    mergeAccessLevels() {
      const { mergeAccessLevels } = this.branchProtection || {};
      return this.getAccessLevels(mergeAccessLevels);
    },
    pushAccessLevels() {
      const { pushAccessLevels } = this.branchProtection || {};
      return this.getAccessLevels(pushAccessLevels);
    },
    pushAccessLevelsText() {
      return this.getAccessLevelsText(
        s__('BranchRules|Allowed to push and merge'),
        this.pushAccessLevels,
      );
    },
    mergeAccessLevelsText() {
      return this.getAccessLevelsText(s__('BranchRules|Allowed to merge'), this.mergeAccessLevels);
    },
    approvalDetails() {
      const approvalDetails = [];
      if (this.isWildcard || this.matchingBranchesCount > 1) {
        approvalDetails.push(this.matchingBranchesText);
      }
      if (this.branchProtection?.allowForcePush) {
        approvalDetails.push(s__('BranchRules|Allowed to force push'));
      }
      if (this.showCodeOwners && this.branchProtection?.codeOwnerApprovalRequired) {
        approvalDetails.push(s__('BranchRules|Requires CODEOWNERS approval'));
      }
      if (this.showStatusChecks && this.statusChecksTotal) {
        approvalDetails.push(this.statusChecksText);
      }
      if (this.showApprovers && this.approvalRulesTotal) {
        approvalDetails.push(this.approvalRulesText);
      }
      if (this.mergeAccessLevels.total > 0) {
        approvalDetails.push(this.mergeAccessLevelsText);
      }
      if (this.pushAccessLevels.total > 0) {
        approvalDetails.push(this.pushAccessLevelsText);
      }
      if (this.squashOption) {
        approvalDetails.push(this.squashSettingText);
      }
      return approvalDetails;
    },
  },
  methods: {
    getAccessLevels,
    // eslint-disable-next-line vue/no-unused-properties -- Used in EE override
    hasPushAccessLevelsText() {
      return false;
    },
    // Overridden in EE
    isAffectedByPolicy() {
      return false;
    },
    // Overridden in EE
    isEnforcedForRow() {
      return false;
    },
    // Overridden in EE
    disabledText() {
      return false;
    },
    getAccessLevelsText(beginString = '', accessLevels) {
      const textParts = [
        ...getAccessLevelsRolesText(accessLevels),
        ...getAccessLevelsDeployKeysText(accessLevels),
      ];

      return textParts.length ? `${beginString}: ${textParts.join(', ')}` : '';
    },
  },
};
</script>

<template>
  <li>
    <div
      class="gl-flex gl-justify-between"
      data-testid="branch-content"
      :data-qa-branch-name="name"
    >
      <div class="gl-flex gl-flex-wrap gl-gap-2 @sm/panel:gl-flex-nowrap">
        <strong class="gl-w-full gl-font-monospace">{{ name }}</strong>

        <gl-badge v-if="isDefault" variant="info">{{ s__('BranchRules|default') }}</gl-badge>

        <protected-badge v-if="isProtected" />

        <group-badge v-if="isGroupLevel" />

        <policy-badge v-if="showPolicyBadge" :is-protected-by-policy="isEnforcedByAnyPolicy" />
      </div>

      <div class="gl-flex gl-items-start gl-gap-2">
        <group-inheritance-popover
          v-if="isGroupLevel"
          :has-group-permissions="canAdminGroupProtectedBranches"
          :group-settings-repository-path="groupSettingsRepositoryPath"
        />
        <gl-button
          class="gl-self-start"
          category="tertiary"
          size="small"
          data-testid="details-button"
          :href="detailsPath"
          :disabled="isGroupLevel"
        >
          {{ s__('BranchRules|View details') }}</gl-button
        >
      </div>
    </div>
    <ul v-if="hasApprovalDetails" class="gl-mb-0 gl-mt-2 gl-pl-6 gl-text-subtle">
      <li v-for="(detail, index) in approvalDetails" :key="index">
        <div class="gl-flex gl-items-center">
          <span :class="{ 'gl-text-disabled': disabledText(detail) }">{{ detail }}</span>
          <disabled-by-policy-popover
            v-if="isAffectedByPolicy(detail)"
            :is-protected-by-policy="isEnforcedForRow(detail)"
          />
        </div>
      </li>
    </ul>
  </li>
</template>
