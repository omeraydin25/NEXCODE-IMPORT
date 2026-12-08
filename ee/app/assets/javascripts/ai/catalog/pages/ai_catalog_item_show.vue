<script>
import { GlAlert, GlToastMixin } from '@gitlab/ui';
import SafeHtml from '~/vue_shared/directives/safe_html';
import { __, s__, sprintf } from '~/locale';
import { InternalEvents } from '~/tracking';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import ErrorsAlert from '~/vue_shared/components/errors_alert.vue';
import DetailLayout from '~/vue_shared/components/detail_layout.vue';
import glAbilitiesMixin from '~/vue_shared/mixins/gl_abilities_mixin';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  AI_CATALOG_CONSUMER_KIND_INHERITANCE,
  AI_CATALOG_CONSUMER_TYPE_GROUP,
  AI_CATALOG_CONSUMER_TYPE_PROJECT,
  AI_CATALOG_CONSUMER_LABELS,
  TRACK_EVENT_VIEW_AI_CATALOG_ITEM,
  VISIBILITY_LEVEL_PUBLIC,
} from 'ee/ai/catalog/constants';
import { buildAiCatalogEventProperties } from 'ee/ai/catalog/event_properties';
import FoundationalIcon from 'ee/ai/components/foundational_icon.vue';
import { isItemTypeEnabledInDuoSettings } from '../permissions';
import {
  prerequisitesError,
  itemTypeDisabledAlertLink,
  getByVersionKey,
  isGitLabMaintainedItem,
} from '../utils';
import AiCatalogItemActions from '../components/ai_catalog_item_actions.vue';
import AiCatalogItemView from '../components/ai_catalog_item_view.vue';
import VersionAlert from '../components/version_alert.vue';
import createAiCatalogItemConsumer from '../graphql/mutations/create_ai_catalog_item_consumer.mutation.graphql';
import createAiCatalogItemConsumerBulk from '../graphql/mutations/create_ai_catalog_item_consumer_bulk.mutation.graphql';
import reportAiCatalogItem from '../graphql/mutations/report_ai_catalog_item.mutation.graphql';
import deleteAiCatalogItemConsumer from '../graphql/mutations/delete_ai_catalog_item_consumer.mutation.graphql';
import aiCatalogProjectConsumerQuery from '../graphql/queries/ai_catalog_project_consumer.query.graphql';
import AiCatalogItemMetadata from '../components/ai_catalog_item_metadata.vue';
import { getRegistryItem } from '../item_type_registry';

export default {
  name: 'AiCatalogItemShow',
  components: {
    AiCatalogItemMetadata,
    GlAlert,
    FoundationalIcon,
    DetailLayout,
    ErrorsAlert,
    AiCatalogItemActions,
    AiCatalogItemView,
    VersionAlert,
  },
  directives: {
    SafeHtml,
  },
  mixins: [InternalEvents.mixin(), glAbilitiesMixin(), glFeatureFlagsMixin(), GlToastMixin],
  inject: {
    isGlobalNamespace: {},
    isProjectNamespace: {},
    isGroupNamespace: {},
    duoSettings: {
      default: {},
    },
    projectId: {
      default: null,
    },
  },
  props: {
    aiCatalogItem: {
      type: Object,
      required: true,
    },
    version: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      errors: [],
      errorTitle: null,
      warnings: [],
    };
  },
  computed: {
    canAdmin() {
      return Boolean(this.glAbilities.adminAiCatalogItem);
    },
    itemType() {
      return this.aiCatalogItem.itemType;
    },
    itemRegistry() {
      return getRegistryItem(this.itemType);
    },
    consumerRefetchQueries() {
      return this.isProjectNamespace && this.glFeatures.aiCatalogGroupInheritedConsumers
        ? [this.itemRegistry.queries.item, aiCatalogProjectConsumerQuery]
        : [this.itemRegistry.queries.item];
    },
    isItemTypeEnabled() {
      if (this.isGlobalNamespace) return true;
      return isItemTypeEnabledInDuoSettings({
        duoSettings: this.duoSettings,
        itemType: this.itemType,
      });
    },
    isGitLabMaintained() {
      return isGitLabMaintainedItem(this.aiCatalogItem);
    },
    disabledItemTypeMessage() {
      const message = this.canAdmin
        ? this.itemRegistry.index.itemTypeDisabledCanAdminAlert
        : this.itemRegistry.index.itemTypeDisabledAlert;
      return itemTypeDisabledAlertLink(message, this.duoSettings.duoSettingsPath);
    },
    showConfig() {
      return this.itemRegistry.show;
    },
    configuration() {
      return this.isProjectNamespace
        ? this.aiCatalogItem.configurationForProject
        : this.aiCatalogItem.configurationForGroup;
    },
    namespaceTypeLabel() {
      return this.isProjectNamespace
        ? AI_CATALOG_CONSUMER_LABELS[AI_CATALOG_CONSUMER_TYPE_PROJECT]
        : AI_CATALOG_CONSUMER_LABELS[AI_CATALOG_CONSUMER_TYPE_GROUP];
    },
    disableConfirmMessage() {
      return this.isProjectNamespace
        ? this.itemRegistry.disable.confirmMessageProject
        : this.itemRegistry.disable.confirmMessageGroup;
    },
    itemRoutes() {
      const { duplicate, edit } = this.itemRegistry.routes;
      return { duplicate, edit };
    },
    activeVersion() {
      return getByVersionKey(this.aiCatalogItem, this.version.activeVersionKey);
    },
    canEnableOnMultipleProjects() {
      return this.aiCatalogItem.visibility === VISIBILITY_LEVEL_PUBLIC && this.isGlobalNamespace;
    },
    hasAlerts() {
      return !this.isItemTypeEnabled || this.version.isUpdateAvailable;
    },
    enableMutation() {
      return this.canEnableOnMultipleProjects
        ? createAiCatalogItemConsumerBulk
        : createAiCatalogItemConsumer;
    },
  },
  mounted() {
    this.trackEvent(TRACK_EVENT_VIEW_AI_CATALOG_ITEM, {
      label: this.itemRegistry.trackLabel,
      ...buildAiCatalogEventProperties(this.aiCatalogItem, { version: this.activeVersion }),
    });
  },
  methods: {
    setErrors({ title = null, errors = [] } = {}) {
      this.errorTitle = title;
      this.errors = errors;
    },
    handleEnableError(error, targetTypeLabel) {
      if (Array.isArray(error)) {
        this.setErrors({
          title: this.showConfig.enableErrorTitle,
          errors: error,
        });
      } else {
        this.setErrors({
          errors: [
            prerequisitesError(this.showConfig.enableErrorTemplate, { target: targetTypeLabel }),
          ],
        });
        Sentry.captureException(error);
      }
    },
    showEnableToast({ name, href }) {
      this.setErrors();
      const message = sprintf(this.showConfig.enableToastTemplate, { name });
      if (href) {
        this.$toast.show(message, { action: { text: __('View'), href } });
      } else {
        this.$toast.show(message);
      }
    },
    async addItemToTarget({ target, triggerTypes, triggerFilter, triggerGoals }) {
      const targetType = this.isGroupNamespace
        ? AI_CATALOG_CONSUMER_TYPE_GROUP
        : AI_CATALOG_CONSUMER_TYPE_PROJECT;
      const targetTypeLabel = AI_CATALOG_CONSUMER_LABELS[targetType];

      this.dismissWarnings();

      const input = {
        itemId: this.aiCatalogItem.id,
      };

      // An existing direct group configuration is replaced by the backend.
      if (this.isGroupNamespace) {
        input.consumerKind = AI_CATALOG_CONSUMER_KIND_INHERITANCE;
        input.replaceExistingDirectConfigurations = true;
      }

      const pinnedVersion = this.activeVersion?.versionName;
      if (pinnedVersion) {
        input.pinnedVersion = pinnedVersion;
      }

      if (this.canEnableOnMultipleProjects) {
        input.projectIds = target;
      } else {
        input.target = target;
      }

      if (triggerTypes) {
        input.triggerTypes = triggerTypes;
        if (triggerFilter && Object.keys(triggerFilter).length > 0) {
          input.triggerFilter = triggerFilter;
        }
        if (triggerGoals && Object.keys(triggerGoals).length > 0) {
          input.triggerGoals = triggerGoals;
        }
      }

      try {
        const { data } = await this.$apollo.mutate({
          mutation: this.enableMutation,
          variables: { input },
          refetchQueries: this.consumerRefetchQueries,
          awaitRefetchQueries: true,
        });

        if (this.canEnableOnMultipleProjects) {
          const { errors } = data.aiCatalogItemConsumerBulkCreate;
          if (errors.length > 0) {
            throw errors;
          }

          this.setErrors();
          this.$toast.show(s__('AICatalog|Enabled in selected project(s).'));
        } else {
          const { errors, warnings } = data.aiCatalogItemConsumerCreate;
          if (errors.length > 0) {
            throw errors;
          }

          if (this.isGroupNamespace) {
            this.setErrors();
            this.$toast.show(s__('AICatalog|Enabled for all projects.'));
            return;
          }

          const { itemConsumer } = data.aiCatalogItemConsumerCreate;
          const targetData = itemConsumer[targetType];
          const isCurrentProject =
            this.isProjectNamespace && getIdFromGraphQLId(targetData.id) === Number(this.projectId);
          const showViewLink = this.isGlobalNamespace || !isCurrentProject;
          this.showEnableToast({
            name: targetData.name,
            href: showViewLink ? itemConsumer.webPath : null,
          });

          this.warnings = warnings ?? [];
        }
      } catch (error) {
        this.handleEnableError(error, targetTypeLabel);
      }
    },
    async deleteItem(forceHardDelete) {
      const { id } = this.aiCatalogItem;
      const config = this.itemRegistry.mutations.delete;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: config.mutation,
          variables: { id, forceHardDelete },
        });

        const deleteResponse = data[config.responseKey];
        if (!deleteResponse.success) {
          this.setErrors({
            errors: [
              sprintf(this.showConfig.deleteErrorTemplate, {
                error: deleteResponse.errors?.[0],
              }),
            ],
          });
          return;
        }

        const toastMessage = forceHardDelete
          ? this.showConfig.hardDeletedToast
          : this.showConfig.softDeletedToast;
        this.$toast.show(toastMessage);
        this.$router.push({ name: this.itemRegistry.routes.list });
      } catch (error) {
        this.setErrors({
          errors: [sprintf(this.showConfig.deleteErrorTemplate, { error })],
        });
        Sentry.captureException(error);
      }
    },
    async disableItem() {
      try {
        const { data } = await this.$apollo.mutate({
          mutation: deleteAiCatalogItemConsumer,
          variables: { id: this.configuration.id },
          refetchQueries: this.consumerRefetchQueries,
          awaitRefetchQueries: true,
        });

        if (!data.aiCatalogItemConsumerDelete.success) {
          this.setErrors({
            errors: [
              sprintf(this.showConfig.disableErrorTemplate, {
                error: data.aiCatalogItemConsumerDelete.errors?.[0],
              }),
            ],
          });
          return;
        }

        this.version.setActiveVersionKey(null); // let the parent re-compute this
        this.$toast.show(
          sprintf(this.itemRegistry.disable.success, { namespaceType: this.namespaceTypeLabel }),
        );
      } catch (error) {
        this.setErrors({
          errors: [sprintf(this.showConfig.disableErrorTemplate, { error })],
        });
        Sentry.captureException(error);
      }
    },
    async reportItem({ reason, body }) {
      try {
        const { data } = await this.$apollo.mutate({
          mutation: reportAiCatalogItem,
          variables: { input: { id: this.aiCatalogItem.id, reason, body } },
        });

        if (data.aiCatalogItemReport.errors?.length > 0) {
          this.setErrors({ errors: data.aiCatalogItemReport.errors });
          return;
        }

        this.$toast.show(s__('AICatalog|Report submitted successfully.'));
      } catch (error) {
        this.setErrors({
          errors: [sprintf(this.showConfig.reportErrorTemplate, { error })],
        });
        Sentry.captureException(error);
      }
    },
    dismissErrors() {
      this.setErrors();
    },
    dismissWarnings() {
      this.warnings = [];
    },
  },
};
</script>

<template>
  <detail-layout>
    <template #before>
      <ai-catalog-item-actions
        :item="aiCatalogItem"
        :version="activeVersion"
        :item-routes="itemRoutes"
        :disable-fn="disableItem"
        :delete-fn="deleteItem"
        :disable-confirm-message="disableConfirmMessage"
        @add-to-target="addItemToTarget"
        @report-item="reportItem"
      />
      <!-- Kept mounted: ErrorsAlert only scrolls into view when its errors prop changes -->
      <errors-alert :title="errorTitle" :errors="errors" @dismiss="dismissErrors" />
      <errors-alert
        data-testid="enable-warnings-alert"
        variant="warning"
        :title="s__('AICatalog|Flow enabled without an automation')"
        :errors="warnings"
        @dismiss="dismissWarnings"
      />
    </template>
    <template #heading>
      <div class="gl-flex gl-items-baseline gl-gap-3">
        <span class="gl-line-clamp-1 gl-wrap-anywhere">
          {{ aiCatalogItem.name }}
        </span>
        <foundational-icon
          v-if="isGitLabMaintained"
          :resource-id="aiCatalogItem.id"
          :item-type="aiCatalogItem.itemType"
        />
      </div>
    </template>
    <template v-if="hasAlerts" #alerts>
      <gl-alert v-if="!isItemTypeEnabled" data-testid="disabled-type-alert" :dismissible="false">
        <span v-safe-html="disabledItemTypeMessage"></span>
      </gl-alert>
      <version-alert
        v-if="version.isUpdateAvailable"
        :configuration="configuration"
        :item-id="aiCatalogItem.id"
        :item-type="aiCatalogItem.itemType"
        :latest-version="aiCatalogItem.latestVersion"
        @error="setErrors"
      />
    </template>

    <div
      v-if="aiCatalogItem.descriptionHtml || aiCatalogItem.description"
      data-testid="item-description"
    >
      <div
        v-if="aiCatalogItem.descriptionHtml"
        v-safe-html="aiCatalogItem.descriptionHtml"
        class="md"
      ></div>
      <p v-else class="gl-mb-0">{{ aiCatalogItem.description }}</p>
    </div>
    <!-- In #widgets so the sidebar stacks above it on narrow screens -->
    <template #widgets>
      <ai-catalog-item-view :item="aiCatalogItem" :version-key="version.activeVersionKey" />
    </template>

    <template #sidebar>
      <ai-catalog-item-metadata
        :item="aiCatalogItem"
        :version-key="version.activeVersionKey"
        data-testid="item-details-rail"
      />
    </template>
  </detail-layout>
</template>
