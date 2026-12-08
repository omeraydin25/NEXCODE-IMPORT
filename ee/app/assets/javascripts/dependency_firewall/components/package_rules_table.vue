<script>
import {
  GlBadge,
  GlCard,
  GlEmptyState,
  GlIcon,
  GlLink,
  GlSkeletonLoader,
  GlTable,
} from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { externalRedirectPath } from '~/lib/utils/path_helpers/routes';
import { NAMESPACE_GROUP } from '../constants';
import { isDefinedHere, sourcePath } from '../package_rules_utils';

export default {
  name: 'DependencyFirewallPackageRulesTable',
  components: {
    GlBadge,
    GlCard,
    GlEmptyState,
    GlIcon,
    GlLink,
    GlSkeletonLoader,
    GlTable,
  },
  inject: ['namespaceType'],
  props: {
    items: {
      type: Array,
      required: true,
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    canEditPolicies: {
      type: Boolean,
      required: false,
      default: false,
    },
    newPolicyPath: {
      type: String,
      required: false,
      default: '',
    },
  },
  fields: [
    { key: 'name', label: s__('DependencyFirewall|Package'), isRowHeader: true },
    { key: 'version', label: s__('DependencyFirewall|Version') },
    { key: 'rule', label: s__('DependencyFirewall|Rule') },
    { key: 'reason', label: s__('DependencyFirewall|Reason') },
    { key: 'policyName', label: s__('DependencyFirewall|Policy') },
    { key: 'setAt', label: s__('DependencyFirewall|Set at') },
  ],
  computed: {
    isEmpty() {
      return !this.loading && this.items.length === 0;
    },
    definedHereLabel() {
      return this.namespaceType === NAMESPACE_GROUP
        ? s__('SecurityOrchestration|This group')
        : s__('SecurityOrchestration|This project');
    },
    emptyStateDescription() {
      return this.canEditPolicies
        ? s__(
            'DependencyFirewall|Deny a package version everywhere a policy applies. Add entries in a policy; each change is a merge request.',
          )
        : s__(
            'DependencyFirewall|Package rules deny a package version everywhere a policy applies. Only users who can manage security policies can add them.',
          );
    },
  },
  methods: {
    setAtLabel(item) {
      return isDefinedHere(item) ? this.definedHereLabel : sourcePath(item.source);
    },
    referenceLinkLabel(item) {
      return sprintf(
        s__('DependencyFirewall|Reference link for %{name} %{version}'),
        { name: item.name, version: item.version },
        false,
      );
    },
    referenceLinkHref(item) {
      return externalRedirectPath({ url: item.referenceLink });
    },
  },
};
</script>

<template>
  <gl-card body-class="gl-p-0">
    <gl-empty-state
      v-if="isEmpty"
      :title="s__('DependencyFirewall|Deny a package version')"
      :description="emptyStateDescription"
      :primary-button-text="canEditPolicies ? s__('DependencyFirewall|New policy') : ''"
      :primary-button-link="canEditPolicies ? newPolicyPath : ''"
      compact
      data-testid="package-rules-empty-state"
    />

    <gl-table
      v-else
      :items="items"
      :fields="$options.fields"
      :busy="loading"
      primary-key="id"
      stacked="md"
      borderless
      class="[&>caption]:gl-sr-only"
      data-testid="dependency-firewall-package-rules-table"
    >
      <template #table-caption>{{ s__('DependencyFirewall|Package rules') }}</template>

      <template #table-busy>
        <gl-skeleton-loader />
      </template>

      <template #cell(name)="{ item }">
        <span class="gl-font-monospace">{{ item.name }}</span>
      </template>

      <template #cell(version)="{ item }">
        <span class="gl-font-monospace">{{ item.version }}</span>
      </template>

      <template #cell(rule)>
        <gl-badge variant="danger">{{ s__('DependencyFirewall|Deny') }}</gl-badge>
      </template>

      <template #cell(reason)="{ item }">
        <span class="gl-inline-flex gl-items-center gl-gap-2">
          <span v-if="item.reason">{{ item.reason }}</span>
          <span v-else class="gl-text-subtle">{{ __('None') }}</span>
          <gl-link
            v-if="item.referenceLink"
            :href="referenceLinkHref(item)"
            :aria-label="referenceLinkLabel(item)"
            target="_blank"
            rel="noopener noreferrer"
            data-testid="package-rule-reference-link"
          >
            <gl-icon name="external-link" :size="14" />
          </gl-link>
        </span>
      </template>

      <template #cell(policyName)="{ item }">
        {{ item.policyName }}
      </template>

      <template #cell(setAt)="{ item }">
        {{ setAtLabel(item) }}
      </template>
    </gl-table>
  </gl-card>
</template>
