<script>
import { GlButton } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { createAlert } from '~/alert';
import toast from '~/vue_shared/plugins/global_toast';
import axios from '~/lib/utils/axios_utils';
import { s__ } from '~/locale';

export default {
  name: 'DuoOtelInfo',
  components: {
    GlButton,
  },
  props: {
    createWorkflowPath: {
      type: String,
      required: true,
      validator: (value) => value.startsWith('/'),
    },
  },
  data() {
    return {
      isLoading: false,
    };
  },
  methods: {
    async startOtelWorkflow() {
      this.isLoading = true;
      try {
        await axios.post(this.createWorkflowPath);
        toast(s__('Observability|OpenTelemetry workflow started'));
      } catch (error) {
        Sentry.captureException(error);
        createAlert({
          message: s__('Observability|Failed to start workflow'),
        });
      } finally {
        this.isLoading = false;
      }
    },
  },
};
</script>

<template>
  <div class="project-page-sidebar-block gl-border-b gl-border-subtle gl-py-4">
    <gl-button icon="tanuki-ai" :loading="isLoading" @click="startOtelWorkflow">
      {{ s__('Observability|Add OpenTelemetry with Duo') }}
    </gl-button>
  </div>
</template>
