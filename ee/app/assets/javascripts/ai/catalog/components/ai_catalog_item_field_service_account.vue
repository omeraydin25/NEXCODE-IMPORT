<script>
import { GlAvatarLabeled, GlLink, GlSprintf, GlButton } from '@gitlab/ui';
import { s__ } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { helpPagePath } from '~/helpers/help_page_helper';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import { FOUNDATIONAL_FLOW_REFERENCE_CODE_REVIEW } from '../constants';
import { getRegistryItem } from '../item_type_registry';
import AiCatalogItemField from './ai_catalog_item_field.vue';
import ServiceAccountProjectMemberships from './service_account_project_memberships.vue';

export default {
  name: 'AiCatalogItemFieldServiceAccount',
  components: {
    GlAvatarLabeled,
    GlLink,
    GlSprintf,
    GlButton,
    AiCatalogItemField,
    ClipboardButton,
    ServiceAccountProjectMemberships,
  },
  props: {
    serviceAccount: {
      type: Object,
      required: true,
    },
    itemType: {
      type: String,
      required: true,
    },
    foundationalFlowReference: {
      type: String,
      required: false,
      default: null,
    },
  },
  data() {
    return {
      isDrawerOpen: false,
    };
  },
  computed: {
    itemRegistry() {
      return getRegistryItem(this.itemType);
    },
    itemTypeLabel() {
      return this.itemRegistry.label;
    },
    isCodeReviewFoundational() {
      return this.foundationalFlowReference === FOUNDATIONAL_FLOW_REFERENCE_CODE_REVIEW;
    },
    helpMessage() {
      if (this.isCodeReviewFoundational) {
        return s__(
          'AICatalog|This %{linkStart}service account%{linkEnd} is created automatically and used internally by the Code Review flow. To trigger the flow, assign %{boldStart}@GitLabDuo%{boldEnd} as a reviewer on a merge request — do not assign or mention this account.',
        );
      }
      return s__('AICatalog|This %{linkStart}service account%{linkEnd} runs the %{itemType}.');
    },
    username() {
      return `@${this.serviceAccount.username}`;
    },
    userLinkAttrs() {
      return {
        class: 'js-user-link',
        'data-user-id': getIdFromGraphQLId(this.serviceAccount.id),
        'data-username': this.serviceAccount.username,
      };
    },
  },
  methods: {
    openDrawer() {
      this.isDrawerOpen = true;
    },
    closeDrawer() {
      this.isDrawerOpen = false;
      this.$refs.viewPermissionsButton.$el.focus();
    },
  },
  serviceAccountsDocsLink: helpPagePath('user/profile/service_accounts'),
};
</script>

<template>
  <ai-catalog-item-field :title="s__('AICatalog|Service account')">
    <p class="gl-mb-0 gl-mt-1 gl-text-subtle">
      <gl-sprintf :message="helpMessage">
        <template #link="{ content }">
          <gl-link :href="$options.serviceAccountsDocsLink">{{ content }}</gl-link>
        </template>
        <template #itemType>{{ itemTypeLabel }}</template>
        <template #bold="{ content }">
          <strong>{{ content }}</strong>
        </template>
      </gl-sprintf>
    </p>
    <div
      class="gl-border gl-mt-3 gl-flex gl-flex-wrap gl-items-center gl-justify-between gl-gap-3 gl-rounded-lg gl-border-default gl-p-5"
    >
      <div class="gl-flex gl-min-w-0 gl-items-center gl-gap-2">
        <gl-avatar-labeled
          :size="32"
          :src="serviceAccount.avatarUrl"
          :label="serviceAccount.name"
          :sub-label="username"
          :label-link="serviceAccount.webPath"
          :label-link-attrs="userLinkAttrs"
          :sub-label-link="serviceAccount.webPath"
        />
        <clipboard-button
          :text="username"
          :title="s__('AICatalog|Copy username')"
          category="tertiary"
          size="small"
        />
      </div>
      <gl-button ref="viewPermissionsButton" size="small" @click="openDrawer">
        {{ s__('AICatalog|View projects and permissions') }}
      </gl-button>
    </div>
    <service-account-project-memberships
      :service-account="serviceAccount"
      :is-open="isDrawerOpen"
      @close="closeDrawer"
    />
  </ai-catalog-item-field>
</template>
