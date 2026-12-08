<script>
import { GlBadge, GlFormCheckbox, GlFormCheckboxGroup } from '@gitlab/ui';
import SafeHtml from '~/vue_shared/directives/safe_html';

export default {
  name: 'FoundationalFlowSelector',
  components: {
    GlBadge,
    GlFormCheckbox,
    GlFormCheckboxGroup,
  },
  directives: {
    SafeHtml,
  },
  inject: ['availableFoundationalFlows'],
  props: {
    value: {
      type: Array,
      required: true,
    },
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    describedBy: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['input'],
};
</script>

<template>
  <gl-form-checkbox-group
    :checked="value"
    :disabled="disabled"
    :aria-label="s__('DuoAgentPlatform|Foundational flows')"
    data-testid="foundational-flow-checkbox-group"
    @input="$emit('input', $event)"
  >
    <div v-for="flow in availableFoundationalFlows" :key="flow.reference">
      <gl-form-checkbox
        :value="flow.reference"
        :aria-describedby="describedBy"
        data-testid="foundational-flow-checkbox"
      >
        {{ flow.name }}
        <gl-badge v-if="flow.isNew" variant="info" class="gl-ml-2">{{ __('New') }}</gl-badge>
        <template v-if="flow.descriptionHtml || flow.description" #help>
          <span
            v-if="flow.descriptionHtml"
            v-safe-html="flow.descriptionHtml"
            class="gl-text-sm"
          ></span>
          <span v-else class="gl-text-sm">{{ flow.description }}</span>
        </template>
      </gl-form-checkbox>
      <slot name="after-flow" :reference="flow.reference"></slot>
    </div>
  </gl-form-checkbox-group>
</template>
