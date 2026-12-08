<script>
import { buildClient } from '~/observability/client';
import ObservabilityUsage from './observability_usage.vue';

export default {
  name: 'ObservabilityUsageApp',
  components: {
    ObservabilityUsage,
  },
  inject: {
    apiConfig: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      observabilityClient: buildClient(this.apiConfig),
    };
  },
};
</script>

<template>
  <section>
    <observability-usage :observability-client="observabilityClient" />
  </section>
</template>
