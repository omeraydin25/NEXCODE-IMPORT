<script>
import { GlSprintf, GlButton, GlLoadingIcon, GlModal, GlAlert } from '@gitlab/ui';

import axios from '~/lib/utils/axios_utils';
import { createAlert } from '~/alert';
import InputCopyToggleVisibility from '~/vue_shared/components/input_copy_toggle_visibility/input_copy_toggle_visibility.vue';
import { s__, __ } from '~/locale';

export default {
  name: 'ScimToken',
  components: {
    GlSprintf,
    InputCopyToggleVisibility,
    GlButton,
    GlLoadingIcon,
    GlModal,
    GlAlert,
  },
  i18n: {
    modal: {
      title: __('Are you sure?'),
      body: s__(
        'GroupSAML|Are you sure you want to reset the SCIM token? SCIM provisioning will stop working until the new token is updated.',
      ),
    },
  },
  modal: {
    id: 'reset-scim-token-modal',
    actionPrimary: {
      text: s__('GroupSAML|Reset SCIM token'),
      attributes: {
        variant: 'danger',
      },
    },
    actionSecondary: {
      text: __('Cancel'),
      attributes: {
        variant: 'default',
      },
    },
  },
  tokenInputId: 'scim_token',
  endpointUrlInputId: 'scim_token_endpoint_url',
  inject: ['initialEndpointUrl', 'generateTokenPath', 'samlProviderEnabled'],
  data() {
    return {
      loading: false,
      token: '',
      endpointUrl: this.initialEndpointUrl,
      modalVisible: false,
    };
  },
  computed: {
    tokenHasNotBeenGenerated() {
      return !this.endpointUrl && this.token === '';
    },
    tokenNeedsToBeReset() {
      return this.endpointUrl && this.token === '';
    },
    tokenInputValue() {
      return this.tokenNeedsToBeReset ? '*'.repeat(20) : this.token;
    },
    tokenFormInputGroupProps() {
      return { id: this.$options.tokenInputId, class: 'gl-form-input-xl' };
    },
    tokenEndpointUrlFormInputGroupProps() {
      return { id: this.$options.endpointUrlInputId, class: 'gl-form-input-xl' };
    },
    contentContainerClasses() {
      return { 'gl-invisible': this.loading };
    },
  },
  methods: {
    async callApi(errorMessage) {
      this.loading = true;

      try {
        const {
          data: { scim_api_url: endpointUrl, scim_token: token },
        } = await axios.post(this.generateTokenPath);

        this.token = token;
        this.endpointUrl = endpointUrl;
      } catch (error) {
        createAlert({
          message: errorMessage,
          captureError: true,
          error,
        });
      } finally {
        this.loading = false;
      }
    },
    handleGenerateTokenButtonClick() {
      this.callApi(
        s__('GroupSAML|An error occurred generating your SCIM token. Please try again.'),
      );
    },
    handleModalPrimary() {
      this.callApi(s__('GroupSAML|An error occurred resetting your SCIM token. Please try again.'));
    },
    handleResetButtonClick() {
      this.modalVisible = true;
    },
  },
};
</script>

<template>
  <div
    v-if="!samlProviderEnabled && tokenHasNotBeenGenerated"
    class="gl-mt-5"
    data-testid="saml-provider-disabled-no-token-message"
  >
    {{
      s__(
        'GroupSAML|SCIM provisioning requires SAML to be enabled. Enable SAML to generate a SCIM token.',
      )
    }}
  </div>
  <div v-else class="gl-relative gl-mt-5">
    <gl-alert
      v-if="!samlProviderEnabled"
      :dismissible="false"
      variant="warning"
      class="gl-mb-3"
      data-testid="saml-provider-disabled-with-token-alert"
    >
      {{
        s__(
          'GroupSAML|SAML is disabled. The SCIM token below is still active, and you can reset it without re-enabling SAML.',
        )
      }}
    </gl-alert>
    <gl-modal
      v-model="modalVisible"
      :modal-id="$options.modal.id"
      :title="$options.i18n.modal.title"
      :action-primary="$options.modal.actionPrimary"
      :action-secondary="$options.modal.actionSecondary"
      size="sm"
      @primary="handleModalPrimary"
    >
      {{ $options.i18n.modal.body }}
    </gl-modal>
    <div v-if="loading" class="gl-absolute gl-left-0 gl-right-0 gl-top-5 gl-flex gl-justify-center">
      <gl-loading-icon size="lg" />
    </div>
    <div
      v-if="tokenHasNotBeenGenerated"
      :class="contentContainerClasses"
      data-testid="content-container"
    >
      <p>
        {{
          s__(
            'GroupSAML|Generate a SCIM token to set up your System for Cross-Domain Identity Management.',
          )
        }}
      </p>
      <gl-button @click="handleGenerateTokenButtonClick">{{
        s__('GroupSAML|Generate a SCIM token')
      }}</gl-button>
    </div>
    <div v-else :class="contentContainerClasses" data-testid="content-container">
      <input-copy-toggle-visibility
        :label="s__('GroupSaml|Your SCIM token')"
        :label-for="$options.tokenInputId"
        :form-input-group-props="tokenFormInputGroupProps"
        :value="tokenInputValue"
        :copy-button-title="s__('GroupSaml|Copy SCIM token')"
        :show-toggle-visibility-button="!tokenNeedsToBeReset"
        :show-copy-button="!tokenNeedsToBeReset"
        readonly
      >
        <template #description>
          <gl-sprintf
            v-if="tokenNeedsToBeReset"
            :message="
              s__(
                'GroupSAML|The SCIM token is now hidden. To see the value of the token again, you need to %{linkStart}reset it%{linkEnd}.',
              )
            "
          >
            <template #link="{ content }">
              <gl-button variant="link" @click="handleResetButtonClick">{{ content }}</gl-button>
            </template>
          </gl-sprintf>
          <template v-else>
            {{
              s__("GroupSAML|Make sure you save this token — you won't be able to access it again.")
            }}
          </template>
        </template>
      </input-copy-toggle-visibility>
      <input-copy-toggle-visibility
        :label="s__('GroupSaml|SCIM API endpoint URL')"
        :label-for="$options.endpointUrlInputId"
        :form-input-group-props="tokenEndpointUrlFormInputGroupProps"
        :value="endpointUrl"
        :copy-button-title="s__('GroupSaml|Copy SCIM API endpoint URL')"
        :show-toggle-visibility-button="false"
        readonly
      />
    </div>
  </div>
</template>
