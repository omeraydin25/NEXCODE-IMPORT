<script>
import { GlCollapsibleListbox, GlModal, GlSprintf } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { __ } from '~/locale';
import { ENFORCEMENT_MODES } from '../editor/constants';
import { modeLabel } from '../list/utils';
import { MODE_CONFIRMATION } from './constants';

export default {
  name: 'PolicyStoreModeSwitch',
  components: {
    GlCollapsibleListbox,
    GlModal,
    GlSprintf,
  },
  props: {
    mode: {
      type: String,
      required: true,
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change'],
  data() {
    return {
      pendingMode: null,
      labelId: uniqueId('policy-mode-label-'),
    };
  },
  computed: {
    confirmation() {
      return MODE_CONFIRMATION[this.pendingMode] || {};
    },
    actionPrimary() {
      return { text: this.confirmation.primaryText || '', attributes: { variant: 'confirm' } };
    },
  },
  methods: {
    modeLabel,
    onSelect(mode) {
      if (mode === this.mode) return;

      this.pendingMode = mode;
    },
    // Cleared on hidden rather than on change, which fires before the fade-out
    // and would blank the modal while it is still on screen.
    onModalHidden() {
      this.pendingMode = null;
    },
    onConfirm() {
      this.$emit('change', this.pendingMode);
    },
  },
  ENFORCEMENT_MODES,
  actionCancel: { text: __('Cancel') },
};
</script>

<template>
  <div class="gl-flex gl-items-center gl-gap-2">
    <span :id="labelId" class="gl-font-semibold">{{ s__('PolicyStore|Mode') }}</span>
    <gl-collapsible-listbox
      :items="$options.ENFORCEMENT_MODES"
      :selected="mode"
      :loading="loading"
      :header-text="s__('PolicyStore|Mode')"
      :toggle-aria-labelled-by="labelId"
      placement="bottom-end"
      data-testid="mode-switch"
      @select="onSelect"
    >
      <template #list-item="{ item }">
        <span class="gl-flex gl-flex-col">
          <span>{{ item.text }}</span>
          <span class="gl-text-sm gl-text-subtle">{{ item.description }}</span>
        </span>
      </template>
    </gl-collapsible-listbox>
    <gl-modal
      modal-id="policy-mode-switch-modal"
      :visible="Boolean(pendingMode)"
      :title="confirmation.title"
      :action-primary="actionPrimary"
      :action-cancel="$options.actionCancel"
      data-testid="mode-switch-modal"
      @hidden="onModalHidden"
      @primary="onConfirm"
    >
      <p data-testid="mode-switch-change">
        <gl-sprintf :message="s__('PolicyStore|Mode: %{from} → %{to}')">
          <template #from>
            <strong>{{ modeLabel(mode) }}</strong>
          </template>
          <template #to>
            <strong>{{ modeLabel(pendingMode) }}</strong>
          </template>
        </gl-sprintf>
      </p>
      <p :class="{ 'gl-mb-0': !confirmation.demotionNote }" data-testid="mode-switch-body">
        {{ confirmation.body }}
      </p>
      <p v-if="confirmation.demotionNote" class="gl-mb-0" data-testid="mode-switch-demotion">
        {{ confirmation.demotionNote }}
      </p>
    </gl-modal>
  </div>
</template>
