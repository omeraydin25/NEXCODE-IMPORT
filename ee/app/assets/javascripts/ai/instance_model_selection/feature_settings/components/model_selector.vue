<script>
import {
  GlButton,
  GlIcon,
  GlIntersectionObserver,
  GlLink,
  GlSprintf,
  GlToastMixin,
} from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { createAlert } from '~/alert';
import { mergeUrlParams } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import ModelSelectDropdown from 'ee/ai/shared/feature_settings/model_select_dropdown.vue';
import UnavailableModelNotice from 'ee/ai/shared/feature_settings/unavailable_model_notice.vue';
import { REQUIRES_PAID_CREDITS_MESSAGE } from 'ee/ai/shared/feature_settings/constants';
import getSelfHostedModelsQuery from 'ee/ai/instance_model_selection/self_hosted_models/graphql/queries/get_self_hosted_models.query.graphql';
import { getTypeFromGraphQLId } from '~/graphql_shared/utils';
import {
  formatDefaultModelData,
  buildAutoModelOption,
  reorderAutoOptionFirst,
  isDuoDeveloperAutoRouted,
} from 'ee/ai/shared/utils/model_selection_utils';
import {
  LOAD_BALANCED_MODEL_REF_PREFIX,
  EVENT_VIEW_GATED_MODEL_DEFAULT_SETTING_VALIDATION,
  EVENT_CLICK_GATED_MODEL_DEFAULT_SETTING_PURCHASE_CREDITS,
  GATED_MODEL_TRACKING_PROPERTY,
  GATED_MODEL_PURCHASE_REF_SOURCE,
} from 'ee/ai/model_selection/constants';
import {
  RELEASE_STATES,
  INSTANCE_MODEL_SELECTION_ROUTE_NAMES,
} from 'ee/ai/instance_model_selection/constants';
import { TYPENAME_AI_SELF_HOSTED_MODEL } from 'ee_else_ce/graphql_shared/constants';
import updateAiFeatureSetting from '../graphql/mutations/update_ai_feature_setting.mutation.graphql';
import getAiFeatureSettingsQuery from '../graphql/queries/get_ai_feature_settings.query.graphql';
import { PROVIDERS, GITLAB_DEFAULT_MODEL, DAP_FEATURES } from '../constants';
import GitlabManagedModelsDisclaimerModal from './gitlab_managed_models_disclaimer_modal.vue';

export default {
  name: 'ModelSelector',
  components: {
    GlLink,
    GlSprintf,
    GlButton,
    GlIcon,
    GlIntersectionObserver,
    ModelSelectDropdown,
    GitlabManagedModelsDisclaimerModal,
    UnavailableModelNotice,
  },
  mixins: [GlToastMixin, InternalEvents.mixin()],
  inject: {
    canCreateSelfHostedModels: {},
    canManageDapSelfHostedModels: {},
    autoRoutingEnabled: {},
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
  i18n: {
    requiresPaidCredits: REQUIRES_PAID_CREDITS_MESSAGE,
  },
  data() {
    return {
      isSaving: false,
      gatedModelViewTracked: false,
    };
  },
  computed: {
    hasLoadBalancedDefaultModels() {
      const validGitlabModels = this.aiFeatureSetting.validGitlabModels?.nodes || [];

      return validGitlabModels.some(({ ref }) => ref?.startsWith(LOAD_BALANCED_MODEL_REF_PREFIX));
    },
    isDuoDeveloperAutoEnabled() {
      return isDuoDeveloperAutoRouted(this.autoRoutingEnabled, this.aiFeatureSetting.feature);
    },
    canAddSelfHostedModel() {
      if (DAP_FEATURES.includes(this.aiFeatureSetting.feature)) {
        return this.canManageDapSelfHostedModels;
      }

      return this.canCreateSelfHostedModels;
    },
    isGitlabManagedModelSelected() {
      const { provider, gitlabModel } = this.aiFeatureSetting;
      // Refers to the GitLab managed models offered by instance-level model selection
      return provider === PROVIDERS.VENDORED && gitlabModel?.ref;
    },
    isDefaultGitlabModelSelected() {
      const { provider, gitlabModel, defaultGitlabModel } = this.aiFeatureSetting;

      if (!defaultGitlabModel) return false;

      return Boolean(
        (provider === PROVIDERS.VENDORED && !gitlabModel) || provider === PROVIDERS.UNASSIGNED,
      );
    },
    selectedOption() {
      const { provider, selfHostedModel, gitlabModel } = this.aiFeatureSetting;
      let selected = provider;

      if (provider === PROVIDERS.SELF_HOSTED) {
        selected = selfHostedModel?.id;
      }

      if (this.isGitlabManagedModelSelected) {
        selected = gitlabModel?.ref;
      }

      if (this.isDefaultGitlabModelSelected) {
        selected = GITLAB_DEFAULT_MODEL;
      }

      const options = this.listItems.flatMap((item) => item.options ?? item);
      const findOption = (value) => options.find((item) => item.value === value);
      const option = findOption(selected);

      if (!option && this.isGitlabManagedModelSelected) {
        return findOption(GITLAB_DEFAULT_MODEL) ?? null;
      }

      return option ?? null;
    },
    listItems() {
      const { selfHostedModels, gitlabManagedModels } = this;

      const disabledOption = {
        value: PROVIDERS.DISABLED,
        text: s__('AdminAIPoweredFeatures|Disabled'),
      };

      const items = [];

      if (selfHostedModels.length) {
        items.push({
          text: s__('AdminSelfHostedModels|Self-hosted models'),
          options: [...selfHostedModels, disabledOption],
        });
      }

      if (gitlabManagedModels.length) {
        items.push({
          text: s__('AdminSelfHostedModels|GitLab-managed models'),
          options: gitlabManagedModels,
        });
      }

      return items;
    },
    selfHostedModels() {
      const validModels = this.aiFeatureSetting.validModels?.nodes || [];
      const gaModels = validModels.filter(({ releaseState }) => releaseState === RELEASE_STATES.GA);
      const betaModels = validModels.filter(
        ({ releaseState }) => releaseState === RELEASE_STATES.BETA,
      );

      // sorted by releaseState
      return [...gaModels, ...betaModels].map(({ name, modelDisplayName, id, releaseState }) => ({
        value: id,
        text: `${name} (${modelDisplayName})`,
        releaseState,
      }));
    },
    gitlabManagedModels() {
      const validGitlabModels = this.aiFeatureSetting.validGitlabModels?.nodes || [];
      const { defaultGitlabModel } = this.aiFeatureSetting;

      let formattedDefaultGitLabModel;
      if (defaultGitlabModel) {
        formattedDefaultGitLabModel = this.isDuoDeveloperAutoEnabled
          ? buildAutoModelOption()
          : formatDefaultModelData(defaultGitlabModel);
      }

      let models;
      if (this.hasLoadBalancedDefaultModels) {
        models = validGitlabModels.map(
          ({ name, ref, modelProvider, modelDescription, costIndicator, requiresPaidCredits }) => {
            const isDefaultModel = ref === defaultGitlabModel?.ref;

            if (isDefaultModel) {
              return formattedDefaultGitLabModel;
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
        );
      } else {
        models = validGitlabModels.map(
          ({ name, ref, modelProvider, modelDescription, costIndicator, requiresPaidCredits }) => ({
            value: ref,
            text: name,
            provider: modelProvider,
            description: modelDescription,
            costIndicator,
            requiresPaidCredits,
          }),
        );

        if (formattedDefaultGitLabModel) {
          models.push(formattedDefaultGitLabModel);
        }
      }

      if (this.isDuoDeveloperAutoEnabled) {
        return reorderAutoOptionFirst(models);
      }

      return models;
    },
    selectedModelRequiresCredits() {
      return Boolean(this.selectedOption?.requiresPaidCredits);
    },
    gatedModelRef() {
      if (!this.selectedModelRequiresCredits) return null;

      const { gitlabModel, defaultGitlabModel } = this.aiFeatureSetting;

      return this.isDefaultGitlabModelSelected ? defaultGitlabModel?.ref : gitlabModel?.ref;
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
    async onSelect(selectedOptionValue) {
      const provider = this.getProvider(selectedOptionValue);

      if (provider === PROVIDERS.VENDORED) {
        const selectedOption = this.gitlabManagedModels.find(
          ({ value }) => value === selectedOptionValue,
        );
        this.$refs.disclaimerModal.showModal(selectedOption);
        return;
      }

      await this.updateSelectedModel(selectedOptionValue);
    },
    async updateSelectedModel(selectedOption) {
      this.onSave(true);

      const provider = this.getProvider(selectedOption);

      const offeredModelRef = provider === PROVIDERS.VENDORED ? selectedOption : null;
      const selfHostedModelId = provider === PROVIDERS.SELF_HOSTED ? selectedOption : null;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: updateAiFeatureSetting,
          variables: {
            input: {
              features: [this.aiFeatureSetting.feature.toUpperCase()],
              provider: provider.toUpperCase(),
              aiSelfHostedModelId: selfHostedModelId,
              offeredModelRef,
            },
          },
          refetchQueries: [
            { query: getSelfHostedModelsQuery },
            { query: getAiFeatureSettingsQuery },
          ],
          awaitRefetchQueries: true,
        });

        if (data) {
          const { errors } = data.aiFeatureSettingUpdate;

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
    getProvider(option) {
      if (option === PROVIDERS.DISABLED) return PROVIDERS.DISABLED;

      const gqlType = getTypeFromGraphQLId(option);

      if (gqlType === TYPENAME_AI_SELF_HOSTED_MODEL) return PROVIDERS.SELF_HOSTED;

      return PROVIDERS.VENDORED;
    },
    errorMessage(error) {
      return (
        error.message ||
        s__(
          'AdminSelfHostedModels|An error occurred while updating the self-hosted model, please try again.',
        )
      );
    },
    successMessage(aiFeatureSetting) {
      return sprintf(
        s__('AdminSelfHostedModels|Updated model for %{title}'),
        {
          title: aiFeatureSetting.title,
        },
        false,
      );
    },
  },
  INSTANCE_MODEL_SELECTION_ROUTE_NAMES,
};
</script>
<template>
  <div class="gl-flex gl-flex-col gl-items-end">
    <div class="gl-flex gl-items-center gl-justify-end gl-gap-3">
      <gitlab-managed-models-disclaimer-modal
        ref="disclaimerModal"
        @confirm="updateSelectedModel"
      />
      <div class="gl-flex gl-w-34 gl-items-center gl-gap-2 lg:gl-w-48">
        <unavailable-model-notice v-if="unavailableModelName" :model-name="unavailableModelName" />
        <model-select-dropdown
          class="gl-min-w-0 gl-grow"
          :header-text="s__('AdminAIPoweredFeatures|Compatible models')"
          :selected-option="selectedOption"
          :items="listItems"
          :placeholder-dropdown-text="s__('AdminAIPoweredFeatures|Select a model')"
          :is-loading="isSaving || batchUpdateIsSaving"
          @select="onSelect"
        >
          <template v-if="canAddSelfHostedModel" #footer>
            <div class="gl-border-t-1 gl-border-t-dropdown !gl-p-2 gl-border-t-solid">
              <gl-button
                data-testid="add-self-hosted-model-button"
                category="tertiary"
                block
                class="!gl-justify-start"
                :to="{ name: $options.INSTANCE_MODEL_SELECTION_ROUTE_NAMES.NEW }"
              >
                {{ s__('AdminAIPoweredFeatures|Add self-hosted model') }}
              </gl-button>
            </div>
          </template>
        </model-select-dropdown>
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
