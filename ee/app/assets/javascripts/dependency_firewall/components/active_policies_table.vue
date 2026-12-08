<script>
import {
  GlCard,
  GlIcon,
  GlTable,
  GlBadge,
  GlLink,
  GlSkeletonLoader,
  GlSprintf,
  GlTooltipDirective,
} from '@gitlab/ui';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import { s__, sprintf } from '~/locale';
import { getSecurityPolicyListUrl } from '~/lib/utils/security_policy_url_utility';
import ListComponentScope from 'ee/security_orchestration/components/policies/list_component_scope.vue';
import { SCOPE_TYPE_CONFIG } from 'ee/security_orchestration/components/scope/scope_type_config';
import {
  isGroup,
  isPolicyInherited,
  policyHasNamespace,
} from 'ee/security_orchestration/components/utils';
import {
  MODE_ENFORCE,
  MODE_WARN,
  NAMESPACE_GROUP,
  NAMESPACE_PROJECT,
  SOURCE_RELATIONSHIP_DESCENDANT,
} from '../constants';

export default {
  name: 'DependencyFirewallActivePoliciesTable',
  components: {
    GlCard,
    GlIcon,
    GlTable,
    GlBadge,
    GlLink,
    GlSkeletonLoader,
    GlSprintf,
    ListComponentScope,
    TimeAgoTooltip,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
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
    namespaceName: {
      type: String,
      required: false,
      default: '',
    },
  },
  fields: [
    { key: 'name', label: s__('DependencyFirewall|Policy Name') },
    { key: 'source', label: s__('DependencyFirewall|Source') },
    { key: 'scope', label: s__('DependencyFirewall|Applies to') },
    { key: 'mode', label: s__('DependencyFirewall|Mode') },
    { key: 'updatedAt', label: s__('DependencyFirewall|Last Updated') },
  ],
  computed: {
    definedHereLabel() {
      return isGroup(this.namespaceType)
        ? s__('SecurityOrchestration|This group')
        : s__('SecurityOrchestration|This project');
    },
  },
  methods: {
    isBlocking(item) {
      return item.mode === MODE_ENFORCE;
    },
    isWarning(item) {
      return item.mode === MODE_WARN;
    },
    modeVariant(item) {
      if (this.isBlocking(item)) return 'danger';
      if (this.isWarning(item)) return 'warning';
      return 'neutral';
    },
    modeLabel(item) {
      if (this.isBlocking(item)) return s__('DependencyFirewall|Blocking');
      if (this.isWarning(item)) return s__('DependencyFirewall|Warning');
      return s__('DependencyFirewall|Unknown mode');
    },
    isDescendant(item) {
      return item.sourceRelationship === SOURCE_RELATIONSHIP_DESCENDANT;
    },
    sourcePath(source) {
      return source?.project?.fullPath ?? source?.namespace?.fullPath;
    },
    policyProjectTooltip(source) {
      const path = (source?.project ?? source?.namespace)?.securityPolicyProject?.fullPath;
      if (!path) return '';
      return sprintf(s__('DependencyFirewall|Security policy project: %{path}'), { path }, false);
    },
    showsDescendantScope(item) {
      // Same test ListComponentScope uses to fall back to its "Default mode" label.
      const isDefaultScope = !SCOPE_TYPE_CONFIG.some(({ predicate }) => predicate(item.scope));
      return this.isDescendant(item) && this.sourcePath(item.source) && isDefaultScope;
    },
    descendantScopeLabel(source) {
      if (source.project) return source.project.name;
      return sprintf(
        s__('DependencyFirewall|All projects in %{namespace}'),
        { namespace: source.namespace.name },
        false,
      );
    },
    descendantScopeTooltip(source) {
      const message = source.project
        ? s__("DependencyFirewall|Only %{path}. It doesn't apply to the rest of %{group}.")
        : s__(
            "DependencyFirewall|Only projects in %{path}. It doesn't apply to the rest of %{group}.",
          );
      return sprintf(message, { path: this.sourcePath(source), group: this.namespaceName }, false);
    },
    policyListUrl(source) {
      return getSecurityPolicyListUrl({
        namespacePath: this.sourcePath(source),
        namespaceType: source.project ? NAMESPACE_PROJECT : NAMESPACE_GROUP,
      });
    },
    isPolicyInherited,
    policyHasNamespace,
  },
};
</script>

<template>
  <gl-card body-class="gl-px-5 gl-pt-5 gl-pb-2">
    <template #header>
      <div class="gl-flex gl-items-center gl-gap-3">
        <gl-badge variant="neutral" pill data-testid="active-policies-count">
          {{ items.length }}
        </gl-badge>
        <h2 class="gl-m-0 gl-text-base gl-font-bold">
          {{ s__('DependencyFirewall|Active Policies') }}
        </h2>
      </div>
    </template>

    <gl-table
      :items="items"
      :fields="$options.fields"
      :empty-text="s__('DependencyFirewall|No active dependency firewall policies.')"
      :busy="loading"
      show-empty
      stacked="md"
      borderless
      class="gl-border-t-1 gl-border-default gl-border-t-solid"
      data-testid="dependency-firewall-policies-table"
    >
      <template #table-busy>
        <gl-skeleton-loader />
      </template>

      <template #cell(name)="{ item }">
        {{ item.name }}
      </template>

      <template #cell(source)="{ item }">
        <gl-sprintf
          v-if="isDescendant(item) && sourcePath(item.source)"
          :message="s__('DependencyFirewall|Defined in %{namespace}')"
        >
          <template #namespace>
            <gl-link :href="policyListUrl(item.source)">{{ sourcePath(item.source) }}</gl-link>
          </template>
        </gl-sprintf>
        <template v-else-if="isDescendant(item)">
          {{ s__('DependencyFirewall|Defined in a subgroup or project') }}
        </template>
        <gl-sprintf
          v-else-if="isPolicyInherited(item.source) && policyHasNamespace(item.source)"
          :message="s__('SecurityOrchestration|Inherited from %{namespace}')"
        >
          <template #namespace>
            <gl-link :href="policyListUrl(item.source)">{{ item.source.namespace.name }}</gl-link>
          </template>
        </gl-sprintf>
        <template v-else-if="isPolicyInherited(item.source)">
          {{ s__('SecurityOrchestration|Inherited') }}
        </template>
        <template v-else>{{ definedHereLabel }}</template>
        <button
          v-if="policyProjectTooltip(item.source)"
          v-gl-tooltip
          type="button"
          class="gl-ml-1 gl-border-0 gl-bg-transparent gl-p-0 gl-leading-0"
          :title="policyProjectTooltip(item.source)"
          :aria-label="policyProjectTooltip(item.source)"
          data-testid="policy-project-help"
        >
          <gl-icon name="information-o" />
        </button>
      </template>

      <template #cell(scope)="{ item }">
        <div
          v-if="showsDescendantScope(item)"
          class="gl-flex gl-items-center gl-gap-3 gl-text-subtle"
        >
          <span>{{ descendantScopeLabel(item.source) }}</span>
          <button
            v-gl-tooltip
            type="button"
            class="gl-border-0 gl-bg-transparent gl-p-0 gl-leading-0 gl-text-subtle"
            :title="descendantScopeTooltip(item.source)"
            :aria-label="descendantScopeTooltip(item.source)"
            data-testid="descendant-scope-help"
          >
            <gl-icon name="status_warning" />
          </button>
        </div>
        <list-component-scope v-else :policy-scope="item.scope" />
      </template>

      <template #cell(mode)="{ item }">
        <gl-badge :variant="modeVariant(item)">
          {{ modeLabel(item) }}
        </gl-badge>
      </template>

      <template #cell(updatedAt)="{ item }">
        <time-ago-tooltip v-if="item.updatedAt" :time="item.updatedAt" />
      </template>
    </gl-table>
  </gl-card>
</template>
