<script>
import { GlButton, GlDisclosureDropdownItem, GlTooltipDirective } from '@gitlab/ui';
import { s__ } from '~/locale';
import { eventHub, SHOW_SESSION, TOGGLE_SESSION } from 'ee/ai/events/panel';
import { duoChatGlobalState } from 'ee/ai/state';
import { duoChatAvailableApolloOptions } from 'ee/ai/graphql/duo_chat_available_options';

export default {
  name: 'ViewSessionButton',
  components: {
    GlButton,
    GlDisclosureDropdownItem,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    sessionId: {
      type: Number,
      required: true,
    },
    size: {
      type: String,
      required: false,
      default: 'medium',
    },
    /**
     * Render as an item for a parent `GlDisclosureDropdown` (e.g. an overflow menu)
     * instead of as a standalone button.
     */
    asDropdownItem: {
      type: Boolean,
      required: false,
      default: false,
    },
    /**
     * Render only the icon, with the label as its tooltip and accessible name.
     */
    iconOnly: {
      type: Boolean,
      required: false,
      default: false,
    },
    toggle: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  apollo: {
    duoChatAvailable: duoChatAvailableApolloOptions,
  },
  data() {
    return {
      duoChatAvailable: false,
      duoChatGlobalState,
    };
  },
  computed: {
    label() {
      return s__('DuoAgentsPlatform|View session');
    },
    isSessionOpen() {
      return this.duoChatGlobalState.openSessionId === this.sessionId;
    },
  },
  methods: {
    openSession() {
      eventHub.$emit(this.toggle ? TOGGLE_SESSION : SHOW_SESSION, { id: this.sessionId });
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown-item v-if="duoChatAvailable && asDropdownItem" @action="openSession">
    <template #list-item>
      {{ label }}
    </template>
  </gl-disclosure-dropdown-item>
  <gl-button
    v-else-if="duoChatAvailable"
    v-gl-tooltip
    category="tertiary"
    icon="session-ai"
    :size="size"
    :class="{ '!gl-text-subtle': !iconOnly }"
    :title="iconOnly ? label : null"
    :aria-label="iconOnly ? label : null"
    :aria-pressed="toggle ? String(isSessionOpen) : null"
    @click="openSession"
  >
    <template v-if="!iconOnly">{{ label }}</template>
  </gl-button>
</template>
