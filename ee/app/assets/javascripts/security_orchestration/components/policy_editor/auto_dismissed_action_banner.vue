<script>
import { GlAlert, GlSprintf } from '@gitlab/ui';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import { AUTO_DISMISSED_ACTION_STORAGE_KEY } from './constants';

export default {
  BANNER_STORAGE_KEY: AUTO_DISMISSED_ACTION_STORAGE_KEY,
  name: 'AutoDismissedActionBanner',
  components: {
    LocalStorageSync,
    GlAlert,
    GlSprintf,
  },
  data() {
    return {
      alertDismissed: false,
    };
  },
  methods: {
    dismissBanner() {
      this.alertDismissed = true;
    },
  },
};
</script>

<template>
  <local-storage-sync v-model="alertDismissed" :storage-key="$options.BANNER_STORAGE_KEY">
    <gl-alert
      v-if="!alertDismissed"
      :secondary-button-text="__('Don\'t show again')"
      variant="tip"
      @dismiss="dismissBanner"
      @secondary-action="dismissBanner"
    >
      <gl-sprintf
        :message="
          s__(
            'SecurityOrchestration|%{boldStart}Experimental feature:%{boldEnd} Try out auto-dismissed actions for vulnerability policy. This feature is expected to be fully available in %{boldStart}18.8.%{boldEnd}',
          )
        "
      >
        <template #bold="{ content }">
          <strong>{{ content }}</strong>
        </template>
      </gl-sprintf>
    </gl-alert>
  </local-storage-sync>
</template>
