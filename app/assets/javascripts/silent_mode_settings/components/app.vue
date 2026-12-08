<script>
import { GlToggle } from '@gitlab/ui';
import { updateApplicationSettings } from '~/rest_api';
import { createAlert } from '~/alert';
import toast from '~/vue_shared/plugins/global_toast';
import { sprintf, __, s__ } from '~/locale';

export default {
  name: 'SilentModeSettingsApp',
  components: {
    GlToggle,
  },
  props: {
    isSilentModeEnabled: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      isLoading: false,
      silentModeEnabled: this.isSilentModeEnabled,
    };
  },
  methods: {
    updateSilentModeSettings(value) {
      this.silentModeEnabled = value;
      this.isLoading = true;

      updateApplicationSettings({
        silent_mode_enabled: this.silentModeEnabled,
      })
        .then(() => {
          const status = this.silentModeEnabled ? __('enabled') : __('disabled');
          toast(sprintf(s__('SilentMode|Silent mode %{status}'), { status }));
        })
        .catch(() => {
          createAlert({
            message: s__('SilentMode|There was an error updating the Silent Mode Settings.'),
          });
        })
        .finally(() => {
          this.isLoading = false;
        });
    },
  },
};
</script>
<template>
  <gl-toggle
    :value="silentModeEnabled"
    label-id="silent-mode-toggle"
    :label="s__('SilentMode|Enable silent mode')"
    :is-loading="isLoading"
    @change="updateSilentModeSettings"
  />
</template>
