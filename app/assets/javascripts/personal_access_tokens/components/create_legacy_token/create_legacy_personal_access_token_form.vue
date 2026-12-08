<script>
import { mapActions, mapState } from 'pinia';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import AccessTokenForm from '~/vue_shared/access_tokens/components/access_token_form.vue';
import { useAccessTokens } from '~/vue_shared/access_tokens/stores/access_tokens';
import CreatedPersonalAccessToken from '../created_personal_access_token.vue';

export default {
  name: 'CreateLegacyPersonalAccessTokenForm',
  components: {
    PageHeading,
    AccessTokenForm,
    CreatedPersonalAccessToken,
  },
  inject: [
    'accessTokenCreate',
    'accessTokenTableUrl',
    'accessTokenName',
    'accessTokenDescription',
    'accessTokenScopes',
  ],
  computed: {
    ...mapState(useAccessTokens, ['token']),
  },
  mounted() {
    this.setup({
      urlCreate: this.accessTokenCreate,
      showCreateFormInline: false,
    });
  },
  methods: {
    ...mapActions(useAccessTokens, ['setup']),
  },
};
</script>

<template>
  <created-personal-access-token v-if="token" :token="token" :href="accessTokenTableUrl" />

  <div v-else>
    <page-heading :heading="s__('AccessTokens|Generate legacy token')">
      <template #description>
        {{
          s__(
            'AccessTokens|Legacy personal access tokens are scoped to all groups and projects with broad permissions to resources.',
          )
        }}
      </template>
    </page-heading>

    <access-token-form
      :name="accessTokenName"
      :description="accessTokenDescription"
      :scopes="accessTokenScopes"
    />
  </div>
</template>
