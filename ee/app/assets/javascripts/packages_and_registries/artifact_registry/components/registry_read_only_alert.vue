<script>
import { GlAlert, GlLink, GlSprintf } from '@gitlab/ui';
import {
  REGISTRY_READ_ONLY_ALERT_ID,
  REGISTRY_STATUS_LIMIT_BLOCKED,
  REGISTRY_STATUS_SUSPENDED,
} from '../constants';

export default {
  name: 'ArtifactRegistryReadOnlyAlert',
  components: {
    GlAlert,
    GlLink,
    GlSprintf,
  },
  props: {
    registryStatus: {
      type: String,
      required: false,
      default: null,
    },
    gitlabComSubscriptions: {
      type: Boolean,
      required: false,
      default: false,
    },
    subscriptionsUrl: {
      type: String,
      required: true,
    },
    supportUrl: {
      type: String,
      required: true,
    },
  },
  computed: {
    isSuspended() {
      return this.registryStatus === REGISTRY_STATUS_SUSPENDED;
    },
    isLimitBlocked() {
      return this.registryStatus === REGISTRY_STATUS_LIMIT_BLOCKED;
    },
  },
  alertId: REGISTRY_READ_ONLY_ALERT_ID,
};
</script>

<template>
  <gl-alert
    v-if="isSuspended"
    :id="$options.alertId"
    variant="warning"
    :dismissible="false"
    :title="s__('ArtifactRegistry|Artifact Central is now read-only')"
    :primary-button-text="s__('ArtifactRegistry|Renew subscription')"
    :primary-button-link="subscriptionsUrl"
    class="gl-my-5"
    data-testid="registry-read-only-alert"
  >
    {{
      s__(
        'ArtifactRegistry|Your GitLab subscription no longer includes Artifact Central. You can only pull artifacts until you renew your subscription.',
      )
    }}
  </gl-alert>
  <gl-alert
    v-else-if="isLimitBlocked"
    :id="$options.alertId"
    variant="warning"
    :dismissible="false"
    :title="s__('ArtifactRegistry|Artifact Central is now read-only')"
    :primary-button-text="s__('ArtifactRegistry|Go to Customers Portal')"
    :primary-button-link="subscriptionsUrl"
    class="gl-my-5"
    data-testid="registry-read-only-alert"
  >
    <template v-if="gitlabComSubscriptions">
      <p class="gl-mb-2">
        {{
          s__(
            'ArtifactRegistry|You can pull artifacts, but pushes are blocked due to one of the following issues with your GitLab Credits usage:',
          )
        }}
      </p>
      <ul class="gl-mb-2">
        <li>
          {{ s__('ArtifactRegistry|On-demand billing must be accepted in the Customers Portal.') }}
        </li>
        <li>
          {{
            s__(
              'ArtifactRegistry|The Artifact Central spend control must be increased in the Customers Portal.',
            )
          }}
        </li>
        <li>
          <gl-sprintf
            :message="
              s__(
                'ArtifactRegistry|The GitLab Credits usage limit has been reached. If you reached the usage limit, %{linkStart}contact Support%{linkEnd}.',
              )
            "
          >
            <template #link="{ content }">
              <gl-link :href="supportUrl" target="_blank" show-external-icon>{{ content }}</gl-link>
            </template>
          </gl-sprintf>
        </li>
      </ul>
      <p class="gl-mb-0">
        {{
          s__("ArtifactRegistry|If you can't make these changes, contact your subscription owner.")
        }}
      </p>
    </template>
    <gl-sprintf
      v-else
      :message="
        s__(
          'ArtifactRegistry|You can pull artifacts, but pushes are blocked until you accept on-demand billing for your subscription. Accept on-demand billing in the %{boldStart}Customers Portal%{boldEnd}, or contact your subscription owner.',
        )
      "
    >
      <template #bold="{ content }">
        <strong>{{ content }}</strong>
      </template>
    </gl-sprintf>
  </gl-alert>
</template>
