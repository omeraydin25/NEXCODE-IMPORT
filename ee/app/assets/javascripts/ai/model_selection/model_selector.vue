<script>
import { GlIcon, GlIntersectionObserver, GlLink, GlSprintf, GlToastMixin } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { createAlert } from '~/alert';
import { mergeUrlParams } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import {
  formatDefaultModelData,
  buildAutoModelOption,
  reorderAutoOptionFirst,
  isDuoDeveloperAutoRouted,
} from 'ee/ai/shared/utils/model_selection_utils';
import GitlabDefaultModelModal from 'ee/ai/model_selection/gitlab_default_model_modal.vue';
import UnavailableModelNotice from 'ee/ai/shared/feature_settings/unavailable_model_notice.vue';
import ModelSelectDropdown from '../shared/feature_settings/model_select_dropdown.vue';
import { REQUIRES_PAID_CREDITS_MESSAGE } from '../shared/feature_settings/constants';
import updateAiNamespaceFeatureSettingsMutation from './graphql/update_ai_namespace_feature_settings.mutation.graphql';
import getAiNamespaceFeatureSettingsQuery from './graphql/get_ai_namepace_feature_settings.query.graphql';
import {
  GITLAB_DEFAULT_MODEL,
  SUPPRESS_DEFAULT_MODEL_MODAL_KEY,
  LOAD_BALANCED_MODEL_REF_PREFIX,
  EVENT_VIEW_GATED_MODEL_DEFAULT_SETTING_VALIDATION,
  EVENT_CLICK_GATED_MODEL_DEFAULT_SETTING_PURCHASE_CREDITS,
  GATED_MODEL_TRACKING_PROPERTY,
  GATED_MODEL_PURCHASE_REF_SOURCE,
} from './constants';

export default {
  name: 'ModelSelector',
  components: {
    GitlabDefaultModelModal,
    GlIcon,
    GlIntersectionObserver,
    GlLink,
    GlSprintf,
    ModelSelectDropdown,
    UnavailableModelNotice,
  },
  mixins: [GlToastMixin, InternalEvents.mixin()],
  i18n: {
    requiresPaidCredits: REQUIRES_PAID_CREDITS_MESSAGE,
  },
  inject: {
    groupId: 'groupId',
    autoRoutingEnabled: 'autoRoutingEnabled',
    purchaseCreditsPath: { default: '' },
  },
  props: {
    aiFeatureSetting: {
      type: Object,
      required: true,
    },
    batchUpdateIsSaving: {
      type: Boolean,
      required: true,
    },
    unavailableModelName: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['update:is-saving'],
  data() {
    return {
      isSaving: false,
      gatedModelViewTracked: false,
    };
  },
  computed: {
    selectedModel() {
      const { selectedModel, selectableModels = [] } = this.aiFeatureSetting;
      const isSelectable = selectableModels.some(({ ref }) => ref === selectedModel?.ref);

      return isSelectable ? selectedModel.ref : GITLAB_DEFAULT_MODEL;
    },
    hasLoadBalancedDefaultModels() {
      const { selectableModels = [] } = this.aiFeatureSetting;

      return selectableModels.some(({ ref }) => ref?.startsWith(LOAD_BALANCED_MODEL_REF_PREFIX));
    },
    isDuoDeveloperAutoEnabled() {
      return isDuoDeveloperAutoRouted(this.autoRoutingEnabled, this.aiFeatureSetting.feature);
    },
    listItems() {
      const { selectableModels, defaultModel } = this.aiFeatureSetting;

      let formattedDefaultModel;
      if (defaultModel) {
        formattedDefaultModel = this.isDuoDeveloperAutoEnabled
          ? buildAutoModelOption()
          : formatDefaultModelData(defaultModel);
      }

      let models;
      if (this.hasLoadBalancedDefaultModels) {
        models = selectableModels
          .map(
            ({
              ref,
              name,
              modelProvider,
              modelDescription,
              costIndicator,
              requiresPaidCredits,
            }) => {
              const isDefaultModel = ref === defaultModel?.ref;

              if (isDefaultModel) {
                return formattedDefaultModel;
              }

              return {
                value: ref,
                text: name,
                provider: modelProvider,
                description: modelDescription,
                costIndicator,
                requiresPaidCredits,
              };
            },
          )
          .sort((a, b) => a.text.localeCompare(b.text));
      } else {
        models = selectableModels
          .map(
            ({
              ref,
              name,
              modelProvider,
              modelDescription,
              costIndicator,
              requiresPaidCredits,
            }) => ({
              value: ref,
              text: name,
              provider: modelProvider,
              description: modelDescription,
              costIndicator,
              requiresPaidCredits,
            }),
          )
          .sort((a, b) => a.text.localeCompare(b.text));

        if (formattedDefaultModel) {
          models.push(formattedDefaultModel);
        }
      }

      if (this.isDuoDeveloperAutoEnabled) {
        return reorderAutoOptionFirst(models);
      }

      return models;
    },
    selectedOption() {
      return this.listItems.find(({ value }) => value === this.selectedModel);
    },
    selectedModelRequiresCredits() {
      return Boolean(this.selectedOption?.requiresPaidCredits);
    },
    gatedModelRef() {
      if (!this.selectedModelRequiresCredits) return null;

      return this.aiFeatureSetting.selectedModel?.ref || this.aiFeatureSetting.defaultModel?.ref;
    },
    trackedPurchaseCreditsPath() {
      return mergeUrlParams(
        { ref_source: GATED_MODEL_PURCHASE_REF_SOURCE },
        this.purchaseCreditsPath,
      );
    },
  },
  methods: {
    trackGatedModelEvent(event) {
      this.trackEvent(event, {
        label: this.gatedModelRef,
        property: GATED_MODEL_TRACKING_PROPERTY,
        feature: this.aiFeatureSetting.feature,
      });
    },
    onCreditValidationAppear() {
      // The observer emits on every scroll into view; count one view per row per page load.
      if (this.gatedModelViewTracked) return;

      this.gatedModelViewTracked = true;
      this.trackGatedModelEvent(EVENT_VIEW_GATED_MODEL_DEFAULT_SETTING_VALIDATION);
    },
    onPurchaseCreditsClick() {
      this.trackGatedModelEvent(EVENT_CLICK_GATED_MODEL_DEFAULT_SETTING_PURCHASE_CREDITS);
    },
    checkShowModal() {
      return localStorage.getItem(SUPPRESS_DEFAULT_MODEL_MODAL_KEY) !== 'true';
    },
    onSelect(option) {
      const showModal = this.checkShowModal();

      if (option === GITLAB_DEFAULT_MODEL && showModal) {
        this.$refs.defaultModelModal.showModal();
        return;
      }

      this.onUpdate(option);
    },
    async onUpdate(option) {
      this.onSave(true);

      try {
        const { data } = await this.$apollo.mutate({
          mutation: updateAiNamespaceFeatureSettingsMutation,
          variables: {
            input: {
              features: [this.aiFeatureSetting.feature.toUpperCase()],
              groupId: this.groupId,
              offeredModelRef: option,
            },
          },
          refetchQueries: [
            { query: getAiNamespaceFeatureSettingsQuery, variables: { groupId: this.groupId } },
          ],
          awaitRefetchQueries: true,
        });

        if (data) {
          const { errors } = data.aiModelSelectionNamespaceUpdate;

          if (errors.length > 0) {
            throw new Error(errors[0]);
          }

          this.$toast.show(this.successMessage(this.aiFeatureSetting));
        }
      } catch (error) {
        createAlert({
          message: this.errorMessage(error),
          error,
          captureError: true,
        });
      } finally {
        this.onSave(false);
      }
    },
    onSave(value) {
      this.isSaving = value;
      this.$emit('update:is-saving', value);
    },
    successMessage(aiFeatureSetting) {
      return sprintf(
        s__('ModelSelection|Updated model for %{title}'),
        {
          title: aiFeatureSetting.title,
        },
        false,
      );
    },
    errorMessage(error) {
      return (
        error.message ||
        s__(
          'ModelSelection|An error occurred while updating the feature setting. Please try again.',
        )
      );
    },
  },
};
</script>
<template>
  <div class="gl-flex gl-flex-col gl-items-end">
    <div class="gl-flex gl-justify-end">
      <gitlab-default-model-modal
        ref="defaultModelModal"
        :is-auto-option="isDuoDeveloperAutoEnabled"
        @confirm-submit="onUpdate"
      />
      <div class="gl-flex gl-w-34 gl-items-center gl-gap-2 lg:gl-w-48">
        <unavailable-model-notice v-if="unavailableModelName" :model-name="unavailableModelName" />
        <model-select-dropdown
          class="gl-min-w-0 gl-grow"
          :selected-option="selectedOption"
          :placeholder-dropdown-text="s__('ModelSelection|Select a model')"
          :items="listItems"
          :is-loading="isSaving || batchUpdateIsSaving"
          @select="onSelect"
        />
      </div>
    </div>
    <gl-intersection-observer
      v-if="selectedModelRequiresCredits"
      class="gl-mt-3"
      @appear="onCreditValidationAppear"
    >
      <span class="gl-text-sm gl-text-subtle" data-testid="requires-paid-credits-validation">
        <gl-icon name="information-o" :size="12" variant="subtle" />
        <gl-sprintf :message="$options.i18n.requiresPaidCredits">
          <template #link="{ content }">
            <gl-link
              :href="trackedPurchaseCreditsPath"
              target="_blank"
              data-testid="purchase-credits-link"
              @click="onPurchaseCreditsClick"
              >{{ content }}</gl-link
            >
          </template>
        </gl-sprintf>
      </span>
    </gl-intersection-observer>
  </div>
</template>
