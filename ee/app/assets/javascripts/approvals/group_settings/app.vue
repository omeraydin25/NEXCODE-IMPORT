<script>
import { GlSprintf, GlLink } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';

import SettingsBlock from '~/vue_shared/components/settings/settings_block.vue';
import { GROUP_APPROVAL_SETTINGS_LABELS_I18N } from 'ee/approvals/constants';
import ApprovalSettings from 'ee/approvals/components/approval_settings/approval_settings.vue';

export default {
  name: 'GroupApprovalSettingsApp',
  components: {
    ApprovalSettings,
    GlSprintf,
    GlLink,
    SettingsBlock,
  },
  props: {
    defaultExpanded: {
      type: Boolean,
      required: true,
    },
    approvalSettingsPath: {
      type: String,
      required: true,
    },
  },
  links: {
    groupSettingsDocsPath: helpPagePath('user/project/merge_requests/approvals/_index.md'),
    separationOfDutiesDocsPath: helpPagePath(
      'user/compliance/compliance_center/compliance_violations_report',
      {
        anchor: 'separation-of-duties',
      },
    ),
  },
  labels: GROUP_APPROVAL_SETTINGS_LABELS_I18N,
};
</script>

<template>
  <settings-block
    id="js-merge-request-approval-settings"
    :title="__('Merge request approvals')"
    :expanded="defaultExpanded"
    data-testid="merge-request-approval-settings"
  >
    <template #description>
      <gl-sprintf
        :message="
          s__(
            'MergeRequestApprovals|Enforce %{separationLinkStart}separation of duties%{separationLinkEnd} for all projects. %{learnLinkStart}Learn more%{learnLinkEnd}.',
          )
        "
      >
        <template #separationLink="{ content }">
          <gl-link
            data-testid="group-settings-description"
            :href="$options.links.separationOfDutiesDocsPath"
            target="_blank"
            >{{ content }}</gl-link
          >
        </template>
        <template #learnLink="{ content }">
          <gl-link
            data-testid="group-settings-learn-more"
            :href="$options.links.groupSettingsDocsPath"
            target="_blank"
            >{{ content }}</gl-link
          >
        </template>
      </gl-sprintf>
    </template>
    <template #default>
      <approval-settings
        :approval-settings-path="approvalSettingsPath"
        :settings-labels="$options.labels"
      />
    </template>
  </settings-block>
</template>
