<script>
import { GlCollapsibleListbox, GlDropdownDivider, GlDropdownItem, GlFormInput } from '@gitlab/ui';
import { s__ } from '~/locale';
import SectionLayout from 'ee/security_orchestration/components/policy_editor/section_layout.vue';
import { RULE_MODE_SCANNERS } from 'ee/security_orchestration/components/policy_editor/constants';
import { OPTIONS } from './ci_variable_constants';

export default {
  name: 'CiVariableSelector',
  i18n: {
    keyLabel: s__('ScanExecutionPolicy|Key'),
    valueLabel: s__('ScanExecutionPolicy|Value'),
  },
  components: {
    GlCollapsibleListbox,
    GlDropdownDivider,
    GlDropdownItem,
    GlFormInput,
    SectionLayout,
  },
  props: {
    isErrorSource: {
      type: Boolean,
      required: false,
      default: false,
    },
    scanType: {
      type: String,
      required: true,
    },
    selected: {
      type: Object,
      required: true,
    },
    variable: {
      type: String,
      required: true,
    },
    value: {
      type: String,
      required: true,
    },
    disableRemoveButton: {
      type: Boolean,
      required: false,
      default: false,
    },
    disableRemoveButtonTitle: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['input', 'remove'],
  data() {
    let customVariable = '';
    let isCustomVariable = false;
    if (this.variable && !OPTIONS[RULE_MODE_SCANNERS[this.scanType]].includes(this.variable)) {
      customVariable = this.variable;
      isCustomVariable = true;
    }

    return {
      customVariable,
      isCustomVariable,
      searchTerm: '',
    };
  },
  computed: {
    availableScanOptions() {
      const currentlySelectedVariables = Object.keys(this.selected);
      return this.scanOptions.filter(({ value }) => {
        return (
          value.toLowerCase().includes(this.searchTerm.toLowerCase()) &&
          !currentlySelectedVariables.includes(value)
        );
      });
    },
    isKeyInvalid() {
      return this.isErrorSource && !this.variable;
    },
    scanOptions() {
      return OPTIONS[RULE_MODE_SCANNERS[this.scanType]]?.map((s) => ({ text: s, value: s })) || [];
    },
    toggleText() {
      return this.variable || s__('ScanExecutionPolicy|Select or Create a Key');
    },
  },
  methods: {
    handleSearch(value) {
      this.searchTerm = value;
    },
    handleFooterClick() {
      this.isCustomVariable = true;
      this.selectVariable('');
    },
    selectVariable(variable, isCustomVariable = false) {
      if (isCustomVariable) {
        this.customVariable = variable;
        this.isCustomVariable = isCustomVariable;
      }
      this.$emit('input', [variable, this.value]);
    },
    removeVariable() {
      this.$emit('remove', this.variable);
    },
    updateValue(value) {
      this.$emit('input', [this.variable, value]);
    },
  },
};
</script>

<template>
  <section-layout
    class="gl-w-full gl-bg-default gl-pb-2 gl-pr-2 gl-pt-0"
    content-classes="gl-justify-between"
    :disable-remove-button="disableRemoveButton"
    :disable-remove-button-title="disableRemoveButtonTitle"
    @remove="removeVariable"
  >
    <template #selector>
      <div class="gl-flex gl-w-3/10 gl-grow-2 gl-items-center">
        <label class="gl-mb-0 gl-mr-3" :title="$options.i18n.keyLabel">
          {{ $options.i18n.keyLabel }}
        </label>
        <gl-collapsible-listbox
          v-if="!isCustomVariable"
          fluid-width
          searchable
          toggle-class="gl-grid"
          :state="!isKeyInvalid"
          :items="availableScanOptions"
          :selected="variable"
          :toggle-text="toggleText"
          @search="handleSearch"
          @select="selectVariable"
        >
          <template #footer>
            <gl-dropdown-divider />
            <gl-dropdown-item class="gl-list-none" @click="handleFooterClick">
              {{ s__('ScanExecutionPolicy|Use a custom key') }}
            </gl-dropdown-item>
          </template>
        </gl-collapsible-listbox>
        <gl-form-input
          v-else
          data-testid="custom-variable-input"
          :state="!isKeyInvalid"
          :value="variable"
          @input="selectVariable($event, true)"
        />
      </div>
    </template>
    <template #content>
      <div class="gl-flex gl-grow gl-items-center">
        <label class="gl-mb-0 gl-mr-3" :title="$options.i18n.valueLabel">
          {{ $options.i18n.valueLabel }}
        </label>
        <gl-form-input :value="value" data-testid="value-input" @input="updateValue" />
      </div>
    </template>
  </section-layout>
</template>
