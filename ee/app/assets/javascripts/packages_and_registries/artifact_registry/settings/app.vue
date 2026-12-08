<script>
import { GlAlert, GlSprintf } from '@gitlab/ui';
import { s__ } from '~/locale';
import InputCopyToggleVisibility from '~/vue_shared/components/input_copy_toggle_visibility/input_copy_toggle_visibility.vue';
import SettingsBlock from '~/vue_shared/components/settings/settings_block.vue';
import getArtifactRegistryQuery from '../graphql/queries/get_artifact_registry.query.graphql';
import RegistryReadOnlyAlert from '../components/registry_read_only_alert.vue';
import ActivationSection from './activation_section.vue';

const ORGANIZATION_ID_INPUT_ID = 'artifact-registry-organization-id-input';

export default {
  name: 'ArtifactRegistrySettingsApp',
  components: {
    ActivationSection,
    GlAlert,
    GlSprintf,
    InputCopyToggleVisibility,
    RegistryReadOnlyAlert,
    SettingsBlock,
  },
  inject: ['organizationGid', 'organizationId'],
  props: {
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
  organizationIdInputId: ORGANIZATION_ID_INPUT_ID,
  organizationIdInputProps: { id: ORGANIZATION_ID_INPUT_ID },
  data() {
    return {
      announcement: null,
      registry: null,
    };
  },
  apollo: {
    registry: {
      query: getArtifactRegistryQuery,
      variables() {
        return { organizationId: this.organizationGid };
      },
      update: ({ organization }) => organization?.artifactRegistry ?? null,
      // The Activation section runs the same query and reports the failure; the alert stays hidden.
      error() {},
    },
  },
  computed: {
    registryStatus() {
      return this.registry?.status ?? null;
    },
  },
  methods: {
    announce(variant, message) {
      this.announcement = { variant, message };
    },
  },
  i18n: {
    organizationIdTitle: s__('ArtifactRegistry|Organization ID'),
  },
};
</script>

<template>
  <div>
    <registry-read-only-alert
      :registry-status="registryStatus"
      :gitlab-com-subscriptions="gitlabComSubscriptions"
      :subscriptions-url="subscriptionsUrl"
      :support-url="supportUrl"
    />

    <settings-block
      :title="s__('ArtifactRegistry|Activation')"
      expanded
      data-testid="artifact-registry-settings"
    >
      <template #description>{{
        s__(
          'ArtifactRegistry|Control Artifact Central access for this organization. When enabled, all projects and groups have access to a unified registry.',
        )
      }}</template>
      <template #default>
        <gl-alert
          v-if="announcement"
          :variant="announcement.variant"
          class="gl-mb-5"
          data-testid="settings-alert-region"
          @dismiss="announcement = null"
        >
          {{ announcement.message }}
        </gl-alert>

        <activation-section
          @success="announce('success', $event)"
          @error="announce('danger', $event)"
        />
      </template>
    </settings-block>

    <settings-block
      :title="$options.i18n.organizationIdTitle"
      expanded
      data-testid="artifact-registry-organization-id"
    >
      <template #description>
        <gl-sprintf
          :message="
            s__(
              'ArtifactRegistry|Use this ID in the %{codeStart}X-GitLab-Organization-ID%{codeEnd} header when you call the Artifact Central API.',
            )
          "
        >
          <template #code="{ content }">
            <code>{{ content }}</code>
          </template>
        </gl-sprintf>
      </template>
      <template #default>
        <input-copy-toggle-visibility
          :value="organizationId"
          :label="$options.i18n.organizationIdTitle"
          :label-for="$options.organizationIdInputId"
          label-sr-only
          :form-input-group-props="$options.organizationIdInputProps"
          :copy-button-title="s__('ArtifactRegistry|Copy organization ID')"
          :show-toggle-visibility-button="false"
          readonly
          size="md"
          class="gl-mb-0"
        />
      </template>
    </settings-block>
  </div>
</template>
