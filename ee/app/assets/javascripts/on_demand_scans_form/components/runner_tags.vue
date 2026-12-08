<script>
import { GlLink, GlSprintf } from '@gitlab/ui';
import { HELP_PAGE_RUNNER_TAGS_PATH } from 'ee/on_demand_scans/constants';
import RunnerTagsDropdown from 'ee/vue_shared/components/runner_tags_dropdown/runner_tags_dropdown.vue';
import { ERROR_MESSAGES, ERROR_FETCH_RUNNER_TAGS } from '../settings';

export default {
  HELP_PAGE_RUNNER_TAGS_PATH,
  name: 'RunnerTags',
  components: {
    GlLink,
    GlSprintf,
    RunnerTagsDropdown,
  },
  props: {
    projectPath: {
      type: String,
      required: true,
    },
    value: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  emits: ['error', 'input'],
  data() {
    return {
      selected: [],
    };
  },
  methods: {
    emitErrorMessage(error) {
      this.$emit('error', error?.message || ERROR_MESSAGES[ERROR_FETCH_RUNNER_TAGS]);
    },
    setSelection(tags) {
      this.selected = tags;
      this.$emit('input', this.selected);
    },
  },
};
</script>

<template>
  <div>
    <gl-sprintf
      :message="
        s__(
          'OnDemandScans|%{textStart}Tags specify which runners process this scan. Runners must have every tag selected.%{textEnd} %{linkStart}What are runner tags?%{linkEnd}',
        )
      "
      class="form-text gl-mb-5"
    >
      <template #text="{ content }">
        <p class="gl-m-0 gl-text-subtle">{{ content }}</p>
      </template>
      <template #link="{ content }">
        <gl-link :href="$options.HELP_PAGE_RUNNER_TAGS_PATH" target="_blank">{{ content }}</gl-link>
      </template>
    </gl-sprintf>

    <runner-tags-dropdown
      toggle-class="gl-w-full !gl-mb-1 gl-mt-4"
      :block="true"
      :namespace-path="projectPath"
      :value="value"
      @input="setSelection"
      @error="emitErrorMessage"
    />
  </div>
</template>
