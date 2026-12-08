<script>
import { GlLink, GlSprintf } from '@gitlab/ui';
import { n__, sprintf } from '~/locale';
import { CHILD_ITEMS_ANCHOR } from '~/work_items/constants';
import {
  STAGE_LABELS,
  STAGE_PLAN,
  STAGE_TRIAGE,
} from 'ee/ai/duo_agents_platform/pages/software_factory/constants';
import SoftwareFactoryStage from './software_factory_stage.vue';
import { STAGE_STATUS_ACTIVE } from './constants';

const NO_SESSIONS = [];
const STAGES_BEFORE_CHILD_ITEMS = [STAGE_TRIAGE, STAGE_PLAN];

export default {
  name: 'SoftwareFactoryWorkPlan',
  components: {
    GlLink,
    GlSprintf,
    SoftwareFactoryStage,
  },
  props: {
    stages: {
      type: Array,
      required: true,
    },
    sessionsByStage: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    hasChildItems: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    visibleStages() {
      if (!this.hasChildItems) return this.stages;

      return this.stages.filter(({ key }) => STAGES_BEFORE_CHILD_ITEMS.includes(key));
    },
    activeStage() {
      return this.visibleStages.find(({ status }) => status === STAGE_STATUS_ACTIVE);
    },
    summary() {
      if (!this.activeStage?.steps?.length) return '';

      const { steps } = this.activeStage;
      return sprintf(
        n__(
          'DapSoftwareFactory|%{stage} · %{done} of %{count} step done',
          'DapSoftwareFactory|%{stage} · %{done} of %{count} steps done',
          steps.length,
        ),
        {
          stage: STAGE_LABELS[this.activeStage.key],
          done: steps.filter(({ done }) => done).length,
          count: steps.length,
        },
      );
    },
  },
  methods: {
    sessionsFor({ key }) {
      return this.sessionsByStage[key] ?? NO_SESSIONS;
    },
  },
  CHILD_ITEMS_ANCHOR,
};
</script>

<template>
  <section data-testid="software-factory-work-plan">
    <div class="gl-mb-3 gl-flex gl-items-baseline gl-gap-3">
      <h3 class="gl-m-0 gl-text-base gl-font-bold gl-text-heading">
        {{ s__('DapSoftwareFactory|Progress') }}
      </h3>
      <span v-if="summary" class="gl-text-sm gl-text-subtle" data-testid="work-plan-summary">
        {{ summary }}
      </span>
    </div>
    <ul
      class="gl-m-0 gl-overflow-hidden gl-rounded-lg gl-border-1 gl-border-solid gl-border-default gl-p-0"
    >
      <software-factory-stage
        v-for="stage in visibleStages"
        :key="stage.key"
        :stage="stage"
        :sessions="sessionsFor(stage)"
      />
      <li
        v-if="hasChildItems"
        class="gl-list-none gl-px-4 gl-py-3 gl-text-subtle"
        data-testid="work-plan-child-items"
      >
        <gl-sprintf
          :message="
            s__(
              'DapSoftwareFactory|%{boldStart}Split into tasks%{boldEnd} · Follow each task\'s progress in %{linkStart}Child items%{linkEnd}.',
            )
          "
        >
          <template #bold="{ content }">
            <span class="gl-font-bold gl-text-heading">{{ content }}</span>
          </template>
          <template #link="{ content }">
            <gl-link :href="`#${$options.CHILD_ITEMS_ANCHOR}`" variant="inline">{{
              content
            }}</gl-link>
          </template>
        </gl-sprintf>
      </li>
    </ul>
  </section>
</template>
