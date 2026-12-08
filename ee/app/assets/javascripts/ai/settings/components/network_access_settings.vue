<script>
import DomainListCard from './domain_list_card.vue';
import NetworkAccessSettingsForm from './network_access_settings_form.vue';

export default {
  name: 'NetworkAccessSettings',

  components: {
    DomainListCard,
    NetworkAccessSettingsForm,
  },

  props: {
    groupFullPath: {
      type: String,
      required: false,
      default: null,
    },
    includeRecommendedAllowedDomains: {
      type: Boolean,
      required: true,
    },
    allowAllUnixSockets: {
      type: Boolean,
      required: true,
    },
    allowProjectExtension: {
      type: Boolean,
      required: true,
    },
    disabledCheckbox: {
      type: Boolean,
      required: false,
      default: false,
    },
  },

  emits: [
    'include-recommended-allowed-domains-changed',
    'allow-all-unix-sockets-changed',
    'allow-project-extension-changed',
  ],
};
</script>

<template>
  <div class="gl-my-4">
    <h3 class="gl-heading-4 gl-mb-5 gl-mt-6">{{ s__('AiPowered|Network access') }}</h3>

    <network-access-settings-form
      :include-recommended-allowed-domains="includeRecommendedAllowedDomains"
      :allow-all-unix-sockets="allowAllUnixSockets"
      :allow-project-extension="allowProjectExtension"
      :disabled-checkbox="disabledCheckbox"
      @include-recommended-allowed-domains-changed="
        $emit('include-recommended-allowed-domains-changed', $event)
      "
      @allow-all-unix-sockets-changed="$emit('allow-all-unix-sockets-changed', $event)"
      @allow-project-extension-changed="$emit('allow-project-extension-changed', $event)"
    />

    <h4 class="gl-heading-5 gl-mb-5">{{ s__('AiPowered|Allowed domains') }}</h4>

    <domain-list-card
      domain-type="ALLOWED"
      :title="s__('AiPowered|Allowlist')"
      :empty-state-text="s__('AiPowered|No allowlist entries.')"
      :error-text="s__('AiPowered|Failed to load allowlist domains.')"
      :group-full-path="groupFullPath"
      data-testid="allowlist-card"
    />

    <h4 class="gl-heading-5 gl-mb-2 gl-mt-5">{{ s__('AiPowered|Blocked domains') }}</h4>
    <p class="gl-text-subtle">
      {{
        s__(
          'AiPowered|Domains in the denylist are always blocked, even if they appear in the allowlist.',
        )
      }}
    </p>
    <domain-list-card
      domain-type="DENIED"
      :title="s__('AiPowered|Denylist')"
      :empty-state-text="s__('AiPowered|No denylist entries.')"
      :error-text="s__('AiPowered|Failed to load denylist domains.')"
      :group-full-path="groupFullPath"
      data-testid="denylist-card"
    />
  </div>
</template>
