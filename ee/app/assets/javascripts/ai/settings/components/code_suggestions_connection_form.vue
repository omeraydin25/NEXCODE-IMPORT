<script>
import { GlSprintf, GlFormRadioGroup, GlFormRadio } from '@gitlab/ui';

export default {
  name: 'CodeSuggestionsConnectionForm',
  components: {
    GlSprintf,
    GlFormRadioGroup,
    GlFormRadio,
  },
  inject: ['disabledDirectConnectionMethod', 'codeCompletionsSelfHosted'],
  emits: ['change'],
  data() {
    return {
      disabledConnectionMethod: this.disabledDirectConnectionMethod,
    };
  },
  methods: {
    radioChanged(value) {
      this.$emit('change', value);
    },
  },
};
</script>
<template>
  <div>
    <h5>{{ s__('AiPowered|Connection method') }}</h5>
    <p
      v-if="codeCompletionsSelfHosted"
      class="gl-text-subtle"
      data-testid="self-hosted-connection-note"
    >
      {{
        s__(
          'AiPowered|Direct connections are not available because code completion uses a self-hosted model. Requests are sent through the GitLab instance.',
        )
      }}
    </p>
    <gl-form-radio-group v-else v-model="disabledConnectionMethod" @change="radioChanged">
      <gl-form-radio :value="false">
        {{ s__('AiPowered|Direct connections') }}
        <template #help>
          <gl-sprintf
            :message="
              s__(
                'AiPowered|Use this setting to minimize latency. An IDE must connect to https://cloud.gitlab.com:443.',
              )
            "
          />
        </template>
      </gl-form-radio>
      <gl-form-radio :value="true">
        {{ s__('AiPowered|Indirect connections through GitLab Self-Managed') }}
        <template #help>
          <gl-sprintf
            :message="
              s__(
                'AiPowered|Use this setting to disable direct connections for all users. This setting might result in higher latency.',
              )
            "
          />
        </template>
      </gl-form-radio>
    </gl-form-radio-group>
  </div>
</template>
