<script>
import {
  GlCard,
  GlIcon,
  GlLink,
  GlPopover,
  GlToggle,
  GlAlert,
  GlButton,
  GlTooltipDirective,
  GlToastMixin,
} from '@gitlab/ui';
import ProjectSetSecretPushProtection from '~/security_configuration/graphql/set_secret_push_protection.graphql';
import { VARIANT_DANGER, VARIANT_WARNING } from '~/alert';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import { s__ } from '~/locale';

export default {
  name: 'SecretPushProtectionFeatureCard',
  components: {
    GlCard,
    GlIcon,
    GlLink,
    GlPopover,
    GlToggle,
    GlAlert,
    GlButton,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [GlToastMixin],
  inject: [
    'secretPushProtectionAvailable',
    'secretPushProtectionEnforced',
    'secretPushProtectionEnabled',
    'userIsProjectAdmin',
    'projectFullPath',
    'secretDetectionConfigurationPath',
  ],
  props: {
    feature: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      projectToggleValue: this.secretPushProtectionEnabled,
      alert: { message: '', variant: VARIANT_DANGER },
      isAlertDismissed: false,
    };
  },
  computed: {
    shouldShowAlert() {
      return this.alert.message && !this.isAlertDismissed;
    },
    available() {
      return this.feature.available;
    },
    isEnforced() {
      return this.secretPushProtectionAvailable && this.secretPushProtectionEnforced;
    },
    enabled() {
      if (this.isEnforced) {
        return true;
      }

      if (!this.secretPushProtectionAvailable) {
        return false;
      }

      return this.available && this.projectToggleValue;
    },
    cardClasses() {
      return { 'gl-bg-strong': !this.available };
    },
    textClasses() {
      return { 'gl-text-subtle': !this.available };
    },
    statusClasses() {
      const { enabled } = this;

      return {
        'gl-ml-auto': true,
        'gl-shrink-0': true,
        'gl-text-disabled': !enabled,
        'gl-text-success': enabled,
      };
    },
    isToggleDisabled() {
      const toggleable = this.userIsProjectAdmin || this.feature.canUserConfigure;
      return this.isEnforced || !this.secretPushProtectionAvailable || !toggleable;
    },
    showLock() {
      return this.isToggleDisabled && this.available;
    },
    featureLockDescription() {
      if (this.isEnforced) {
        return s__(
          'SecretDetection|This feature has been enforced for all projects in the instance by an administrator.',
        );
      }
      if (!this.secretPushProtectionAvailable) {
        return s__(
          'SecretDetection|This feature has been restricted for all projects in the instance. Contact an administrator to request activation.',
        );
      }
      if (!this.userIsProjectAdmin && !this.feature.canUserConfigure) {
        return s__(
          'SecretDetection|Only security managers, maintainers, and owners can toggle this feature.',
        );
      }
      return '';
    },
    availabilityText() {
      return s__('SecurityConfiguration|Available with Ultimate');
    },
    statusText() {
      if (this.isEnforced) {
        return s__('SecurityConfiguration|Enforced by administrator');
      }
      if (this.enabled) {
        return s__('SecurityConfiguration|Enabled');
      }
      if (!this.secretPushProtectionAvailable) {
        return s__('SecurityConfiguration|Restricted by administrator');
      }
      if (this.available) {
        return s__('SecurityConfiguration|Not enabled');
      }
      return this.availabilityText;
    },
    showLicenseUpgradeHint() {
      return !this.available && this.secretPushProtectionAvailable;
    },
  },
  watch: {
    secretPushProtectionEnabled(value) {
      if (!this.isEnforced) {
        this.projectToggleValue = value;
      }
    },
    secretPushProtectionEnforced(value) {
      if (value) {
        this.projectToggleValue = true;
      }
    },
  },
  methods: {
    reportError(error) {
      this.alert = { message: error, variant: VARIANT_DANGER };
      this.isAlertDismissed = false;
    },
    reportWarning(warning) {
      this.alert = { message: warning, variant: VARIANT_WARNING };
      this.isAlertDismissed = false;
    },
    async toggleSecretPushProtection(checked) {
      if (this.isToggleDisabled) {
        return;
      }

      this.alert = { message: '', variant: VARIANT_DANGER };

      try {
        const { data } = await this.$apollo.mutate({
          mutation: ProjectSetSecretPushProtection,
          variables: {
            input: {
              namespacePath: this.projectFullPath,
              enable: checked,
            },
          },
        });

        const { errors, warnings, secretPushProtectionEnabled } = data.setSecretPushProtection;

        if (errors.length > 0) {
          this.reportError(errors[0]);
        } else if (warnings?.length) {
          this.reportWarning(warnings.join(' '));
        }
        if (secretPushProtectionEnabled !== null) {
          this.projectToggleValue = secretPushProtectionEnabled;
          this.$toast.show(
            secretPushProtectionEnabled
              ? s__('SecretDetection|Secret push protection is enabled')
              : s__('SecretDetection|Secret push protection is disabled'),
          );
        }
      } catch (error) {
        captureException(error);
        this.reportError(
          s__(
            'SecretDetection|An error occurred while updating secret push protection. Try again.',
          ),
        );
      }
    },
  },
};
</script>

<template>
  <gl-card :class="cardClasses" body-class="gl-flex gl-flex-col gl-grow">
    <template #header>
      <div class="gl-flex gl-items-baseline">
        <h3 class="gl-m-0 gl-mr-3 gl-text-base" :class="textClasses">
          {{ feature.name }}
          <gl-icon v-if="showLock" id="lockIcon" name="lock" />
        </h3>
        <gl-popover target="lockIcon" placement="right">
          <template #title> {{ s__('SecretDetection|Action unavailable') }} </template>
          <slot>
            {{ featureLockDescription }}
          </slot>
        </gl-popover>

        <div
          :class="statusClasses"
          data-testid="feature-status"
          :data-qa-feature="`${feature.type}_${enabled}_status`"
        >
          <template v-if="enabled">
            <span>
              <gl-icon name="check-circle-filled" />
              <span class="gl-text-success">{{ statusText }}</span>
            </span>
          </template>

          <template v-else>
            <span>{{ statusText }}</span>
          </template>
        </div>
      </div>
    </template>

    <p class="gl-mb-0 gl-grow" :class="textClasses">
      {{ feature.description }}
      <gl-link :href="feature.helpPath" target="_blank">{{ __('Learn more') }}.</gl-link>
    </p>

    <template v-if="available">
      <gl-alert
        v-if="shouldShowAlert"
        class="gl-mb-5 gl-mt-2"
        :variant="alert.variant"
        @dismiss="isAlertDismissed = true"
        >{{ alert.message }}</gl-alert
      >
      <div class="gl-mt-5 gl-flex gl-justify-between">
        <gl-toggle
          class="gl-mt-2"
          :disabled="isToggleDisabled"
          :value="enabled"
          :label="s__('SecurityConfiguration|Toggle secret push protection')"
          label-position="hidden"
          @change="toggleSecretPushProtection"
        />
        <gl-button
          v-if="secretPushProtectionAvailable"
          v-gl-tooltip.left="s__('SecretDetection|Configure Secret Detection')"
          icon="settings"
          category="secondary"
          :href="secretDetectionConfigurationPath"
        />
      </div>
    </template>

    <template v-else-if="showLicenseUpgradeHint">
      <div class="gl-mt-5">
        <span :class="textClasses">{{ availabilityText }}</span>
      </div>
    </template>
  </gl-card>
</template>
