<script>
import { GlCollapsibleListbox } from '@gitlab/ui';
import { n__, s__ } from '~/locale';
import { fieldProps } from './field_props';
import FieldWrapper from './field_wrapper.vue';

const TARGET_GROUPS = [
  { target: 'command', text: s__('PolicyStore|Commands') },
  { target: 'file', text: s__('PolicyStore|Files') },
  { target: 'mcp', text: s__('PolicyStore|MCP servers') },
];

export default {
  name: 'ToolCallPresetsField',
  components: { FieldWrapper, GlCollapsibleListbox },
  props: {
    ...fieldProps,
    value: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  emits: ['input'],
  data() {
    return { search: '' };
  },
  computed: {
    options() {
      return this.field.options ?? [];
    },
    items() {
      const query = this.search.trim().toLowerCase();

      return TARGET_GROUPS.map(({ target, text }) => ({
        text,
        options: this.options
          .filter((option) => option.target === target)
          .filter((option) => !query || option.label.toLowerCase().includes(query))
          .map(({ id, label }) => ({ value: id, text: label })),
      })).filter(({ options }) => options.length);
    },
    selectedOptions() {
      return this.value.map(
        (id) => this.options.find((option) => option.id === id) ?? { id, label: id },
      );
    },
    toggleText() {
      return this.value.length
        ? n__('PolicyStore|%d built-in rule', 'PolicyStore|%d built-in rules', this.value.length)
        : s__('PolicyStore|Select built-in rules');
    },
  },
};
</script>

<template>
  <field-wrapper :field="field" :invalid-feedback="error">
    <template #default="{ inputId }">
      <gl-collapsible-listbox
        :toggle-id="inputId"
        :items="items"
        :selected="value"
        :toggle-text="toggleText"
        :no-results-text="s__('PolicyStore|No built-in rules match your search.')"
        multiple
        searchable
        block
        data-testid="tool-call-presets-listbox"
        @search="search = $event"
        @select="$emit('input', $event)"
      />
      <ul
        v-if="selectedOptions.length"
        class="gl-mb-0 gl-mt-3 gl-pl-5"
        data-testid="selected-presets"
      >
        <li v-for="option in selectedOptions" :key="option.id">
          <span class="gl-font-bold">{{ option.label }}</span>
          <span v-if="option.description" class="gl-text-subtle">{{ option.description }}</span>
        </li>
      </ul>
    </template>
  </field-wrapper>
</template>
