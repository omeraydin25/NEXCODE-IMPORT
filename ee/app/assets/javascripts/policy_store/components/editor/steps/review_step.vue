<script>
import { GlAlert } from '@gitlab/ui';
import { s__, n__, sprintf } from '~/locale';
import { EMPTY_CATALOGS } from '../../../utils';
import { ENFORCEMENT_DEFAULT, ENFORCEMENT_MODES } from '../constants';

export default {
  name: 'ReviewStep',
  components: { GlAlert },
  props: {
    policy: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    catalogs: {
      type: Object,
      required: false,
      default: () => EMPTY_CATALOGS,
    },
    saveBlockers: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  computed: {
    // A mode the catalog does not know still has to render as something; the
    // default is the honest choice, since it is what an unset mode saves as.
    selectedMode() {
      return (
        ENFORCEMENT_MODES.find(({ value }) => value === this.policy.mode) ||
        ENFORCEMENT_MODES.find(({ value }) => value === ENFORCEMENT_DEFAULT)
      );
    },
    policyScope() {
      return this.policy.scope || { mode: 'all', projects: [] };
    },
    displayName() {
      return this.policy.name || '—';
    },
    modeLabel() {
      return this.selectedMode.text;
    },
    isTargeted() {
      return this.policyScope.mode === 'specific';
    },
    scopeLabel() {
      return this.isTargeted
        ? s__('PolicyStore|Targeted')
        : s__('PolicyStore|Default (all projects)');
    },
    projectCount() {
      return n__('%d project', '%d projects', this.policyScope.projects.length);
    },
    projectsAffected() {
      return this.isTargeted ? this.projectCount : s__('PolicyStore|All projects in the group');
    },
    alertScope() {
      return this.isTargeted ? this.projectCount : s__('PolicyStore|all projects in the group');
    },
    // GlAlert has no neutral variant, so Audit's badge variant reads as info here.
    alertVariant() {
      const { variant } = this.selectedMode;
      return variant === 'neutral' ? 'info' : variant;
    },
    alertMessage() {
      return sprintf(s__('PolicyStore|This policy will be enabled for %{scope} in %{mode} mode.'), {
        scope: this.alertScope,
        mode: this.selectedMode.text,
      });
    },
    detailRows() {
      return [
        { label: s__('PolicyStore|Name'), value: this.displayName, testid: 'detail-name' },
        { label: s__('PolicyStore|Mode'), value: this.modeLabel, testid: 'detail-mode' },
        { label: s__('PolicyStore|Scope'), value: this.scopeLabel, testid: 'detail-scope' },
        {
          label: s__('PolicyStore|Projects affected'),
          value: this.projectsAffected,
          testid: 'detail-projects',
        },
        {
          label: s__('PolicyStore|Owner'),
          value: s__('PolicyStore|You'),
          testid: 'detail-owner',
        },
      ];
    },
    configRows() {
      return [
        {
          label: s__('PolicyStore|Triggers'),
          value: this.summaryFor(
            this.policy.trigger ? [this.policy.trigger] : [],
            this.catalogs.triggers,
          ),
          testid: 'config-triggers',
        },
        {
          label: s__('PolicyStore|Rules'),
          value: this.summaryFor(this.policy.rules, this.catalogs.rules),
          testid: 'config-rules',
        },
        {
          label: s__('PolicyStore|Actions'),
          value: this.summaryFor(this.policy.actions, this.catalogs.actions),
          testid: 'config-actions',
        },
      ];
    },
  },
  methods: {
    summaryFor(ids, catalog) {
      if (!ids?.length) return s__('PolicyStore|None added');

      return ids.map((id) => catalog.find((entry) => entry.id === id)?.label || id).join(', ');
    },
  },
};
</script>

<template>
  <div class="gl-mx-auto gl-flex gl-max-w-3xl gl-flex-col gl-gap-5">
    <div>
      <h3 class="gl-heading-3 gl-mb-1">{{ s__('PolicyStore|Policy configuration') }}</h3>
      <p class="gl-mb-0 gl-text-subtle">
        {{
          s__(
            'PolicyStore|Review your settings before enabling. Use Back or the steps above to make changes.',
          )
        }}
      </p>
    </div>

    <div class="gl-overflow-hidden gl-rounded-base gl-border-1 gl-border-solid gl-border-default">
      <section class="gl-p-5">
        <h4 class="gl-mb-4 gl-text-sm gl-font-bold gl-uppercase gl-text-subtle">
          {{ s__('PolicyStore|Details') }}
        </h4>
        <dl class="gl-m-0 gl-flex gl-flex-col gl-gap-3">
          <div
            v-for="row in detailRows"
            :key="row.label"
            class="gl-flex gl-gap-4"
            :data-testid="row.testid"
          >
            <dt class="gl-w-32 gl-shrink-0 gl-text-sm gl-font-normal gl-text-subtle">
              {{ row.label }}
            </dt>
            <dd class="gl-m-0 gl-text-sm gl-font-bold">{{ row.value }}</dd>
          </div>
        </dl>
      </section>

      <div class="gl-border-t-1 gl-border-t-default gl-p-5 gl-border-t-solid">
        <dl class="gl-m-0 gl-flex gl-flex-col gl-gap-3">
          <div
            v-for="row in configRows"
            :key="row.label"
            class="gl-flex gl-gap-4"
            :data-testid="row.testid"
          >
            <dt class="gl-w-32 gl-shrink-0 gl-text-sm gl-font-normal gl-text-subtle">
              {{ row.label }}
            </dt>
            <dd class="gl-m-0 gl-text-sm">{{ row.value }}</dd>
          </div>
        </dl>
      </div>
    </div>

    <gl-alert
      v-if="saveBlockers.length"
      variant="warning"
      :title="s__('PolicyStore|Complete the policy before saving')"
      :dismissible="false"
      data-testid="save-blockers"
    >
      <ul class="gl-mb-0 gl-pl-5">
        <li v-for="blocker in saveBlockers" :key="blocker">{{ blocker }}</li>
      </ul>
    </gl-alert>

    <gl-alert :variant="alertVariant" :dismissible="false" data-testid="impact-alert">
      <span>{{ alertMessage }}</span>
      <span>{{ selectedMode.description }}</span>
    </gl-alert>
  </div>
</template>
