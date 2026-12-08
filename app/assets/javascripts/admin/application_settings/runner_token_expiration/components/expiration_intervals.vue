<script>
import { GlFormGroup } from '@gitlab/ui';
import ChronicDurationInput from '~/admin/application_settings/runner_token_expiration/components/chronic_duration_input.vue';
import ExpirationIntervalDescription from './expiration_interval_description.vue';

export default {
  name: 'ExpirationIntervals',
  components: {
    ChronicDurationInput,
    ExpirationIntervalDescription,
    GlFormGroup,
  },
  props: {
    instanceRunnerExpirationInterval: {
      type: Number,
      required: false,
      default: null,
    },
    groupRunnerExpirationInterval: {
      type: Number,
      required: false,
      default: null,
    },
    projectRunnerExpirationInterval: {
      type: Number,
      required: false,
      default: null,
    },
  },
  data() {
    return {
      perInput: {
        instance: {
          value: this.instanceRunnerExpirationInterval,
          valid: null,
          feedback: '',
        },
        group: {
          value: this.groupRunnerExpirationInterval,
          valid: null,
          feedback: '',
        },
        project: {
          value: this.projectRunnerExpirationInterval,
          valid: null,
          feedback: '',
        },
      },
    };
  },
  methods: {
    updateValidity(obj, event) {
      Object.assign(obj, { valid: event.valid, feedback: event.feedback });
    },
  },
};
</script>
<template>
  <div>
    <gl-form-group
      :label="s__('AdminSettings|Instance runners expiration')"
      label-for="group_runner_token_expiration_interval"
      :invalid-feedback="perInput.instance.feedback"
      :state="perInput.instance.valid"
    >
      <template #description>
        <expiration-interval-description
          :message="
            s__(
              'AdminSettings|Set the expiration time of authentication tokens of newly registered instance runners. Authentication tokens are automatically reset at these intervals.',
            )
          "
        />
      </template>
      <chronic-duration-input
        id="group_runner_token_expiration_interval"
        v-model="perInput.instance.value"
        name="application_setting[runner_token_expiration_interval]"
        :state="perInput.instance.valid"
        @valid="updateValidity(perInput.instance, $event)"
      />
    </gl-form-group>
    <gl-form-group
      :label="s__('AdminSettings|Group runners expiration')"
      label-for="group_runners_expiration"
      :invalid-feedback="perInput.group.feedback"
      :state="perInput.group.valid"
    >
      <template #description>
        <expiration-interval-description
          :message="
            s__(
              'AdminSettings|Set the expiration time of authentication tokens of newly registered group runners.',
            )
          "
        />
      </template>
      <chronic-duration-input
        id="group_runners_expiration"
        v-model="perInput.group.value"
        name="application_setting[group_runner_token_expiration_interval]"
        :state="perInput.group.valid"
        @valid="updateValidity(perInput.group, $event)"
      />
    </gl-form-group>
    <gl-form-group
      :label="s__('AdminSettings|Project runners expiration')"
      label-for="project_runners_expiration"
      :invalid-feedback="perInput.project.feedback"
      :state="perInput.project.valid"
    >
      <template #description>
        <expiration-interval-description
          :message="
            s__(
              'AdminSettings|Set the expiration time of authentication tokens of newly registered project runners.',
            )
          "
        />
      </template>
      <chronic-duration-input
        id="project_runners_expiration"
        v-model="perInput.project.value"
        name="application_setting[project_runner_token_expiration_interval]"
        :state="perInput.project.valid"
        @valid="updateValidity(perInput.project, $event)"
      />
    </gl-form-group>
  </div>
</template>
