<script>
import { GlCollapsibleListbox, GlFormInput } from '@gitlab/ui';
import {
  SCAN_EXECUTION_BRANCH_TYPE_OPTIONS,
  SPECIFIC_BRANCHES,
} from 'ee/security_orchestration/components/policy_editor/constants';
import { slugifyToArray } from '../../utils';

export default {
  name: 'BranchTypeSelector',
  components: {
    GlCollapsibleListbox,
    GlFormInput,
  },
  inject: ['namespaceType'],
  props: {
    branchesToAdd: {
      type: String,
      required: false,
      default: null,
    },
    branchTypes: {
      type: Array,
      required: false,
      default: () => [],
    },
    selectedBranchType: {
      type: String,
      required: false,
      default: SPECIFIC_BRANCHES.value,
    },
  },
  emits: ['input', 'set-branch-type'],
  computed: {
    defaultBranchTypeItems() {
      return this.branchTypes.length > 0
        ? this.branchTypes
        : SCAN_EXECUTION_BRANCH_TYPE_OPTIONS({ namespaceType: this.namespaceType });
    },
    isBranchScope() {
      return this.selectedBranchType === SPECIFIC_BRANCHES.value;
    },
  },
  methods: {
    handleSelect(branchType) {
      this.$emit('set-branch-type', branchType);
    },
    handleInput(values) {
      const branches = slugifyToArray(values, ',');
      this.$emit('input', branches);
    },
  },
};
</script>

<template>
  <div class="gl-inline-flex gl-gap-3">
    <gl-collapsible-listbox
      id="branch-type-selector"
      :items="defaultBranchTypeItems"
      :selected="selectedBranchType"
      @select="handleSelect"
    />

    <gl-form-input
      v-if="isBranchScope"
      :value="branchesToAdd"
      class="gl-max-w-34"
      width="lg"
      :placeholder="s__('ScanExecutionPolicy|Select branches')"
      data-testid="rule-branches"
      @input="handleInput"
    />
  </div>
</template>
