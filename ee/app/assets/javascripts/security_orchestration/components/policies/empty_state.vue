<script>
import { GlEmptyState, GlLink, GlSprintf } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import { sprintf } from '~/locale';
import { NEW_POLICY_BUTTON_TEXT } from '../constants';
import { EMPTY_LIST_DESCRIPTION, EMPTY_POLICY_PROJECT_DESCRIPTION } from './constants';

export default {
  name: 'EmptyStateEE',
  link: helpPagePath('user/application_security/policies/_index.md'),
  components: {
    GlEmptyState,
    GlLink,
    GlSprintf,
  },
  i18n: {
    EMPTY_LIST_DESCRIPTION,
    EMPTY_POLICY_PROJECT_DESCRIPTION,
    newPolicyButtonText: NEW_POLICY_BUTTON_TEXT,
  },
  inject: [
    'disableScanPolicyUpdate',
    'emptyFilterSvgPath',
    'emptyListSvgPath',
    'namespaceType',
    'newPolicyPath',
  ],
  props: {
    hasExistingPolicies: {
      type: Boolean,
      required: false,
      default: false,
    },
    hasPolicyProject: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    emptyStatePrimaryButtonText() {
      return this.disableScanPolicyUpdate ? '' : this.$options.i18n.newPolicyButtonText;
    },
    emptyStateDescription() {
      return sprintf(
        this.hasPolicyProject
          ? this.$options.i18n.EMPTY_LIST_DESCRIPTION
          : this.$options.i18n.EMPTY_POLICY_PROJECT_DESCRIPTION,
        {
          namespaceType: this.namespaceType,
        },
      );
    },
  },
};
</script>
<template>
  <gl-empty-state
    v-if="hasExistingPolicies"
    key="empty-filter-state"
    data-testid="empty-filter-state"
    :svg-path="emptyFilterSvgPath"
    :svg-height="150"
    :title="s__('SecurityOrchestration|Sorry, your filter produced no results.')"
    :description="
      s__(
        'SecurityOrchestration|To widen your search, change filters above or select a different security policy project.',
      )
    "
  />
  <gl-empty-state
    v-else
    key="empty-list-state"
    data-testid="empty-list-state"
    :primary-button-link="newPolicyPath"
    :primary-button-text="emptyStatePrimaryButtonText"
    :svg-path="emptyListSvgPath"
    :svg-height="150"
    :title="s__('SecurityOrchestration|No policies found')"
  >
    <template #description>
      <gl-sprintf :message="emptyStateDescription">
        <template #link="{ content }">
          <gl-link variant="inline" :href="$options.link" target="_blank">{{ content }}</gl-link>
        </template>
      </gl-sprintf>
    </template>
  </gl-empty-state>
</template>
