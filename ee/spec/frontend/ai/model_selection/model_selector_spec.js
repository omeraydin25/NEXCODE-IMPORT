import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMount } from '@vue/test-utils';
import { GlIntersectionObserver, GlSprintf } from '@gitlab/ui';
import { createAlert } from '~/alert';
import { stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import createMockApollo, { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import { useLocalStorageSpy } from 'helpers/local_storage_helper';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import ModelSelector from 'ee/ai/model_selection/model_selector.vue';
import GitlabDefaultModelModal from 'ee/ai/model_selection/gitlab_default_model_modal.vue';
import ModelSelectDropdown from 'ee/ai/shared/feature_settings/model_select_dropdown.vue';
import UnavailableModelNotice from 'ee/ai/shared/feature_settings/unavailable_model_notice.vue';
import updateAiNamespaceFeatureSettingsMutation from 'ee/ai/model_selection/graphql/update_ai_namespace_feature_settings.mutation.graphql';
import getAiNamespaceFeatureSettingsQuery from 'ee/ai/model_selection/graphql/get_ai_namepace_feature_settings.query.graphql';
import {
  GITLAB_DEFAULT_MODEL,
  SUPPRESS_DEFAULT_MODEL_MODAL_KEY,
} from 'ee/ai/model_selection/constants';
import { extendedWrapper } from 'helpers/vue_test_utils_helper';

import {
  mockDuoChatFeatureSettings,
  mockLoadBalancedAgenticChatFeatureSettings,
  mockDuoDeveloperFeatureSetting,
} from './mock_data';

Vue.use(VueApollo);

jest.mock('~/alert');

describe('ModelSelector', () => {
  let wrapper;

  const aiFeatureSetting = mockDuoChatFeatureSettings[0];
  const groupId = 'gid://gitlab/Group/1';
  const purchaseCreditsPath = 'https://customers.example.com/purchase_credits';
  const mockToastShow = jest.fn();
  const mockShowModal = jest.fn();

  const updateAiNamespaceFeatureSettingsSuccessHandler = jest.fn().mockResolvedValue({
    data: {
      aiModelSelectionNamespaceUpdate: {
        errors: [],
      },
    },
  });

  const getAiNamespaceFeatureSettingsSuccessHandler = jest.fn().mockResolvedValue({
    data: {
      aiModelSelectionNamespaceSettings: {
        nodes: mockDuoChatFeatureSettings,
      },
    },
  });

  const defaultHandlers = [
    [updateAiNamespaceFeatureSettingsMutation, updateAiNamespaceFeatureSettingsSuccessHandler],
    [getAiNamespaceFeatureSettingsQuery, getAiNamespaceFeatureSettingsSuccessHandler],
  ];

  const mountComponent = (
    mockApollo,
    { props = {}, autoRoutingEnabled = false, stubs = {} } = {},
  ) => {
    wrapper = extendedWrapper(
      shallowMount(ModelSelector, {
        apolloProvider: mockApollo,
        propsData: {
          aiFeatureSetting,
          batchUpdateIsSaving: false,
          ...props,
        },
        provide: {
          groupId,
          purchaseCreditsPath,
          autoRoutingEnabled,
        },
        stubs: {
          GitlabDefaultModelModal: stubComponent(GitlabDefaultModelModal, {
            methods: {
              showModal: mockShowModal,
            },
          }),
          ...stubs,
        },
        mocks: {
          $toast: {
            show: mockToastShow,
          },
        },
      }),
    );
  };

  const createComponent = ({ apolloHandlers = defaultHandlers, ...options } = {}) => {
    mountComponent(createMockApollo([...apolloHandlers]), options);
  };

  const createControlledComponent = ({ apolloHandlers = defaultHandlers, ...options } = {}) => {
    const { apolloProvider, resolveMutation, resolveQuery } = createControlledMockApollo([
      ...apolloHandlers,
    ]);

    mountComponent(apolloProvider, options);

    return { resolveMutation, resolveQuery };
  };

  const findModelSelector = () => wrapper.findComponent(ModelSelector);
  const findModelSelectDropdown = () => wrapper.findComponent(ModelSelectDropdown);
  const findDefaultModelModal = () => wrapper.findComponent(GitlabDefaultModelModal);

  const findDefaultOptions = () =>
    findModelSelectDropdown()
      .props('items')
      .filter(({ value }) => value === GITLAB_DEFAULT_MODEL);
  const findGitLabDefaultOption = () => findDefaultOptions()[0];

  it('renders the component', () => {
    createComponent();

    expect(findModelSelector().exists()).toBe(true);
    expect(findDefaultModelModal().exists()).toBe(true);
  });

  it('passes the correct props to `ModelSelectDropdown` component', () => {
    createComponent();

    expect(findModelSelectDropdown().props('isLoading')).toBe(false);
    expect(findModelSelectDropdown().props('placeholderDropdownText')).toBe('Select a model');
    expect(findModelSelectDropdown().props('selectedOption').text).toStrictEqual(
      'Claude Sonnet 3.7 - Default',
    );
    const listItems = findModelSelectDropdown().props('items');
    expect(listItems.map((item) => item.text)).toStrictEqual([
      'Claude Haiku 3',
      'Claude Sonnet 3.5',
      'Claude Sonnet 3.7',
      'Claude Sonnet 3.7 - Default',
    ]);
  });

  describe('selected option', () => {
    const createWithSelectedModel = (selectedModel) =>
      createComponent({ props: { aiFeatureSetting: { ...aiFeatureSetting, selectedModel } } });

    describe('when the selected model is selectable', () => {
      it('shows the selected model', () => {
        createWithSelectedModel({ ref: 'claude_3_5_sonnet_20240620', name: 'Claude Sonnet 3.5' });

        expect(findModelSelectDropdown().props('selectedOption').text).toBe('Claude Sonnet 3.5');
      });
    });

    describe('when the selected model is no longer selectable', () => {
      it('shows the GitLab default model', () => {
        createWithSelectedModel({ ref: 'removed_model', name: 'Removed model' });

        expect(findModelSelectDropdown().props('selectedOption').text).toBe(
          'Claude Sonnet 3.7 - Default',
        );
      });
    });
  });

  describe('unavailable model notice', () => {
    const findNotice = () => wrapper.findComponent(UnavailableModelNotice);

    describe('when an unavailable model name is passed', () => {
      it('renders the notice with the model name', () => {
        createComponent({ props: { unavailableModelName: 'Removed model' } });

        expect(findNotice().props('modelName')).toBe('Removed model');
      });
    });

    describe('when no unavailable model name is passed', () => {
      it('does not render the notice', () => {
        createComponent();

        expect(findNotice().exists()).toBe(false);
      });
    });
  });

  describe('loading state', () => {
    it('passes correct loading state to `ModelSelectDropdown` while saving', async () => {
      createComponent();

      await findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

      expect(findModelSelectDropdown().props('isLoading')).toBe(true);
    });

    it('passes correct loading state to `ModelSelectDropdown` while batch saving', () => {
      createComponent({ props: { batchUpdateIsSaving: true } });

      expect(findModelSelectDropdown().props('isLoading')).toBe(true);
    });
  });

  describe('.listItems', () => {
    it('contains a default model', () => {
      createComponent();

      const items = findModelSelectDropdown().props('items');
      const defaultModel = items.find((item) => item.value === GITLAB_DEFAULT_MODEL);

      expect(defaultModel).toBeDefined();
    });

    it('sorts models in ascending alphabetical order', () => {
      const featureSettingWithUnsortedModels = {
        ...aiFeatureSetting,
        defaultModel: {
          name: 'Claude Sonnet 3.7',
          provider: 'Anthropic',
        },
        selectableModels: [
          { ref: 'claude_3_haiku_20240307', name: 'Claude Haiku 3', provider: 'Anthropic' },
          { ref: 'gpt_5', name: 'GPT-5', provider: 'OpenAI' },
          { ref: 'claude_sonnet_4_20250514', name: 'Claude Sonnet 4', provider: 'Anthropic' },
          { ref: 'claude_3_5_sonnet_20240620', name: 'Claude Sonnet 3.5', provider: 'Anthropic' },
          { ref: 'claude_sonnet_3_7_20250219', name: 'Claude Sonnet 3.7', provider: 'Anthropic' },
        ],
      };

      createComponent({ props: { aiFeatureSetting: featureSettingWithUnsortedModels } });

      const items = findModelSelectDropdown().props('items');
      const modelNames = items.map((item) => item.text);

      expect(modelNames).toStrictEqual([
        'Claude Haiku 3',
        'Claude Sonnet 3.5',
        'Claude Sonnet 3.7',
        'Claude Sonnet 4',
        'GPT-5',
        'Claude Sonnet 3.7 - Default',
      ]);
    });

    describe('when `selectableModels` contains a load-balanced model', () => {
      const loadBalancedFeatureSetting = mockLoadBalancedAgenticChatFeatureSettings[0];

      beforeEach(() => {
        createComponent({
          props: { aiFeatureSetting: loadBalancedFeatureSetting },
        });
      });

      it('overwrites the matching default model in `selectableModels` instead of appending a separate entry', () => {
        const items = findModelSelectDropdown().props('items');

        expect(items).toMatchObject([
          { text: 'Claude Haiku 3', value: 'claude_3_haiku_20240307' },
          { text: 'Claude Sonnet 3.5', value: 'claude_3_5_sonnet_20240620' },
          { text: 'Claude Sonnet 3.7', value: 'claude_sonnet_3_7_20250219' },
          {
            text: 'Claude Sonnet 4.6 - Default',
            value: GITLAB_DEFAULT_MODEL,
            provider: 'Load-balanced',
          },
        ]);
      });

      it('does not append a separate default model entry', () => {
        const items = findModelSelectDropdown().props('items');

        expect(items).toHaveLength(loadBalancedFeatureSetting.selectableModels.length);
      });
    });

    describe('when `selectableModels` does not contain a load-balanced model', () => {
      it('appends the default model as a separate entry', () => {
        createComponent();

        const items = findModelSelectDropdown().props('items');

        expect(items).toMatchObject([
          { text: 'Claude Haiku 3', value: 'claude_3_haiku_20240307' },
          { text: 'Claude Sonnet 3.5', value: 'claude_3_5_sonnet_20240620' },
          { text: 'Claude Sonnet 3.7', value: 'claude_sonnet_3_7_20250219' },
          { text: 'Claude Sonnet 3.7 - Default', value: GITLAB_DEFAULT_MODEL },
        ]);
        expect(items).toHaveLength(aiFeatureSetting.selectableModels.length + 1);
      });
    });

    describe('when Duo Developer auto routing is enabled', () => {
      describe('when the feature setting is Duo Developer', () => {
        beforeEach(() => {
          createComponent({
            autoRoutingEnabled: true,
            props: { aiFeatureSetting: mockDuoDeveloperFeatureSetting },
          });
        });

        it('renders the default option as "Auto"', () => {
          expect(findGitLabDefaultOption()).toEqual({
            text: 'Auto',
            value: GITLAB_DEFAULT_MODEL,
            description: 'GitLab dynamically routes each request to the most suitable model',
          });
        });

        it('renders the "Auto" option first in the model selector', () => {
          const firstOption = findModelSelectDropdown().props('items')[0];

          expect(firstOption).toEqual({
            text: 'Auto',
            value: GITLAB_DEFAULT_MODEL,
            description: 'GitLab dynamically routes each request to the most suitable model',
          });
        });

        it('passes the `isAutoOption` prop to the default model modal', () => {
          expect(findDefaultModelModal().props('isAutoOption')).toBe(true);
        });

        it('renders only one default option', () => {
          expect(findDefaultOptions()).toHaveLength(1);
        });
      });

      it('does not render "Auto" as the default option for non-Duo Developer feature settings', () => {
        createComponent({ autoRoutingEnabled: true });

        expect(findDefaultModelModal().props('isAutoOption')).toBe(false);
        expect(findGitLabDefaultOption()).toMatchObject({
          text: 'Claude Sonnet 3.7 - Default',
          value: GITLAB_DEFAULT_MODEL,
        });
      });
    });

    describe('when Duo Developer auto routing is disabled', () => {
      it('does not render "Auto" as the default option for Duo Developer', () => {
        createComponent({
          autoRoutingEnabled: false,
          props: { aiFeatureSetting: mockDuoDeveloperFeatureSetting },
        });

        expect(findDefaultModelModal().props('isAutoOption')).toBe(false);
        expect(findGitLabDefaultOption()).toMatchObject({
          text: 'Claude Sonnet 4.0 - Default',
          value: GITLAB_DEFAULT_MODEL,
        });
      });

      it('renders only one default option', () => {
        createComponent({
          autoRoutingEnabled: false,
          props: { aiFeatureSetting: mockDuoDeveloperFeatureSetting },
        });

        expect(findDefaultOptions()).toHaveLength(1);
      });
    });
  });

  describe('onSelect', () => {
    useLocalStorageSpy();

    beforeEach(() => {
      createComponent();
    });

    describe('when the GitLab default model is selected', () => {
      describe('when the modal has not been suppressed', () => {
        it('shows the modal and does not trigger `onUpdate`', async () => {
          const onUpdateSpy = jest.spyOn(wrapper.vm, 'onUpdate');

          await findModelSelectDropdown().vm.$emit('select', GITLAB_DEFAULT_MODEL);

          expect(mockShowModal).toHaveBeenCalled();
          expect(onUpdateSpy).not.toHaveBeenCalled();
        });
      });

      describe('when the modal has been suppressed', () => {
        beforeEach(() => {
          localStorage.setItem(SUPPRESS_DEFAULT_MODEL_MODAL_KEY, 'true');
        });

        it('does not show the modal and triggers `onUpdate`', async () => {
          const onUpdateSpy = jest.spyOn(wrapper.vm, 'onUpdate');

          await findModelSelectDropdown().vm.$emit('select', GITLAB_DEFAULT_MODEL);

          expect(mockShowModal).not.toHaveBeenCalled();
          expect(onUpdateSpy).toHaveBeenCalled();
        });
      });
    });

    describe('when any other model is selected', () => {
      it('does not show the modal and triggers `onUpdate`', async () => {
        const onUpdateSpy = jest.spyOn(wrapper.vm, 'onUpdate');

        await findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

        expect(mockShowModal).not.toHaveBeenCalled();
        expect(onUpdateSpy).toHaveBeenCalled();
      });
    });
  });

  describe('onUpdate', () => {
    beforeEach(() => {
      createComponent();
    });

    describe('when an update is saving', () => {
      beforeEach(async () => {
        createComponent();

        await findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');
      });

      it('updates the model select dropdown loading state', () => {
        expect(findModelSelectDropdown().props('isLoading')).toBe(true);
      });

      it('emits an `update:is-saving` event', () => {
        expect(wrapper.emitted('update:is-saving')).toEqual([[true]]);
      });
    });

    it('calls the update mutation with correct input', () => {
      findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

      expect(updateAiNamespaceFeatureSettingsSuccessHandler).toHaveBeenCalledWith({
        input: {
          features: ['DUO_CHAT'],
          groupId: 'gid://gitlab/Group/1',
          offeredModelRef: 'claude_3_5_sonnet_20240620',
        },
      });
    });

    describe('when the update succeeds', () => {
      it('triggers a success toast', async () => {
        findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

        await waitForPromises();

        expect(mockToastShow).toHaveBeenCalledWith('Updated model for General Chat');
      });

      it('does not HTML-escape special characters in the toast message', async () => {
        createComponent({
          props: {
            aiFeatureSetting: {
              ...aiFeatureSetting,
              mainFeature: 'GitLab Duo Agent Platform',
              title: 'Agents & flows',
            },
          },
        });

        findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

        await waitForPromises();

        expect(mockToastShow).toHaveBeenCalledWith('Updated model for Agents & flows');
      });

      it('updates the selected option', async () => {
        const mockSelectedModelId = 'claude_3_5_sonnet_20240620';
        const modelSelectionDropdown = findModelSelectDropdown();

        expect(modelSelectionDropdown.props('selectedOption')).toStrictEqual({
          value: GITLAB_DEFAULT_MODEL,
          text: 'Claude Sonnet 3.7 - Default',
          provider: 'Anthropic',
          description: 'Fast, cost-effective responses.',
          costIndicator: '$$$',
          requiresPaidCredits: false,
        });

        modelSelectionDropdown.vm.$emit('select', mockSelectedModelId);
        await waitForPromises();

        await wrapper.setProps({
          aiFeatureSetting: {
            ...aiFeatureSetting,
            selectedModel: { ref: mockSelectedModelId },
          },
        });

        expect(modelSelectionDropdown.props('selectedOption')).toStrictEqual({
          value: mockSelectedModelId,
          text: 'Claude Sonnet 3.5',
          provider: 'Anthropic',
          description: 'Fast, cost-effective responses.',
          costIndicator: '$$$',
          requiresPaidCredits: false,
        });
      });

      it('refetches namespace feature settings data', async () => {
        findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

        await waitForPromises();

        expect(getAiNamespaceFeatureSettingsSuccessHandler).toHaveBeenCalled();
      });

      describe('when the mutation has resolved but the refetched query has not', () => {
        let resolveMutation;
        let resolveQuery;

        beforeEach(async () => {
          ({ resolveMutation, resolveQuery } = createControlledComponent());

          findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

          await resolveMutation(updateAiNamespaceFeatureSettingsMutation);
        });

        it('keeps the saving state until the refetched query resolves', async () => {
          expect(wrapper.emitted('update:is-saving')).toEqual([[true]]);
          expect(findModelSelectDropdown().props('isLoading')).toBe(true);

          await resolveQuery(getAiNamespaceFeatureSettingsQuery);

          expect(wrapper.emitted('update:is-saving')).toEqual([[true], [false]]);
          expect(findModelSelectDropdown().props('isLoading')).toBe(false);
        });
      });
    });

    describe('when an update fails', () => {
      const updateAiNamespaceFeatureSettingsErrorHandler = jest.fn().mockResolvedValue({
        data: {
          aiModelSelectionNamespaceUpdate: {
            aiFeatureSettings: null,
            errors: ['Model selection not available'],
          },
        },
      });

      beforeEach(() => {
        createComponent({
          apolloHandlers: [
            [
              updateAiNamespaceFeatureSettingsMutation,
              updateAiNamespaceFeatureSettingsErrorHandler,
            ],
            [getAiNamespaceFeatureSettingsQuery, getAiNamespaceFeatureSettingsSuccessHandler],
          ],
        });
      });

      it('does not update the selected option', async () => {
        const modelSelectionDropdown = findModelSelectDropdown();

        modelSelectionDropdown.vm.$emit('select', 'claude_3_5_sonnet_20240620');

        await waitForPromises();

        expect(modelSelectionDropdown.props('selectedOption')).toStrictEqual({
          value: GITLAB_DEFAULT_MODEL,
          text: 'Claude Sonnet 3.7 - Default',
          provider: 'Anthropic',
          description: 'Fast, cost-effective responses.',
          costIndicator: '$$$',
          requiresPaidCredits: false,
        });
      });

      it('triggers an error message', async () => {
        findModelSelectDropdown().vm.$emit('select', 'claude_3_5_sonnet_20240620');

        await waitForPromises();

        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'Model selection not available',
          }),
        );
      });
    });
  });

  describe('credit-gated default model', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const findCreditValidation = () => wrapper.findByTestId('requires-paid-credits-validation');
    const showCreditValidation = () =>
      wrapper.findComponent(GlIntersectionObserver).vm.$emit('appear');
    const findPurchaseCreditsLink = () => wrapper.findComponentByTestId('purchase-credits-link');

    // selectedModel stays null, so the resolved option is the default model itself.
    const gatedSetting = () => ({
      ...mockDuoChatFeatureSettings[0],
      defaultModel: { ...mockDuoChatFeatureSettings[0].defaultModel, requiresPaidCredits: true },
    });

    describe('when the selected model does not require credits', () => {
      beforeEach(async () => {
        createComponent();
        await waitForPromises();
      });

      it('stays hidden', () => {
        expect(findCreditValidation().exists()).toBe(false);
      });

      it('does not track a view', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        expect(trackEventSpy).not.toHaveBeenCalled();
      });
    });

    describe('when the selected model requires credits', () => {
      beforeEach(async () => {
        createComponent({ props: { aiFeatureSetting: gatedSetting() } });
        await waitForPromises();
      });

      it('warns that the model needs credits', () => {
        expect(findCreditValidation().exists()).toBe(true);
        expect(findCreditValidation().findComponent(GlSprintf).attributes('message')).toContain(
          'Requires paid credits for use',
        );
      });

      it('does not track a view before the message is visible', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        expect(trackEventSpy).not.toHaveBeenCalled();
      });

      it('tracks one view with the gated model when the message becomes visible', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        showCreditValidation();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_gated_model_default_setting_validation',
          {
            label: 'claude_sonnet_3_7_20250219',
            property: 'default_model_setting',
            feature: 'duo_chat',
          },
          undefined,
        );
      });

      it('does not track another view when the message becomes visible again', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        showCreditValidation();
        showCreditValidation();

        expect(trackEventSpy).toHaveBeenCalledTimes(1);
      });

      describe('with the message rendered', () => {
        beforeEach(async () => {
          createComponent({ props: { aiFeatureSetting: gatedSetting() }, stubs: { GlSprintf } });
          await waitForPromises();
        });

        it('tags the purchase link with its ref_source', () => {
          expect(findPurchaseCreditsLink().attributes('href')).toBe(
            `${purchaseCreditsPath}?ref_source=gated_model_default_setting`,
          );
        });

        it('tracks a click on the purchase link', () => {
          const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

          findPurchaseCreditsLink().vm.$emit('click');

          expect(trackEventSpy).toHaveBeenCalledWith(
            'click_gated_model_default_setting_purchase_credits',
            {
              label: 'claude_sonnet_3_7_20250219',
              property: 'default_model_setting',
              feature: 'duo_chat',
            },
            undefined,
          );
        });
      });
    });
  });

  describe('credit-gated model with a load-balanced default', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const findCreditValidation = () => wrapper.findByTestId('requires-paid-credits-validation');
    const showCreditValidation = () =>
      wrapper.findComponent(GlIntersectionObserver).vm.$emit('appear');

    const [loadBalancedSetting] = mockLoadBalancedAgenticChatFeatureSettings;
    const gatedModel = { ...loadBalancedSetting.selectableModels[1], requiresPaidCredits: true };
    const gatedSetting = () => ({
      ...loadBalancedSetting,
      selectedModel: gatedModel,
      selectableModels: loadBalancedSetting.selectableModels.map((model) =>
        model.ref === gatedModel.ref ? gatedModel : model,
      ),
    });

    describe('when the selected model does not require credits', () => {
      beforeEach(async () => {
        createComponent({ props: { aiFeatureSetting: loadBalancedSetting } });
        await waitForPromises();
      });

      it('stays hidden', () => {
        expect(findCreditValidation().exists()).toBe(false);
      });
    });

    describe('when the selected model requires credits', () => {
      beforeEach(async () => {
        createComponent({ props: { aiFeatureSetting: gatedSetting() } });
        await waitForPromises();
      });

      it('warns that the model needs credits', () => {
        expect(findCreditValidation().exists()).toBe(true);
        expect(findCreditValidation().findComponent(GlSprintf).attributes('message')).toContain(
          'Requires paid credits for use',
        );
      });

      it('tracks a view with the saved model', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        showCreditValidation();

        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_gated_model_default_setting_validation',
          {
            label: 'claude_sonnet_3_7_20250219',
            property: 'default_model_setting',
            feature: 'duo_agent_platform_agentic_chat',
          },
          undefined,
        );
      });
    });
  });
});
