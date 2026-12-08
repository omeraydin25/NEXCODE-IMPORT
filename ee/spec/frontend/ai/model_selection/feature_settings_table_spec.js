import { nextTick } from 'vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import ModelSelectionFeatureSettingsTable from 'ee/ai/model_selection/feature_settings_table.vue';
import ModelAllowListSelector from 'ee/ai/model_selection/model_allow_list_selector.vue';
import ModelSelector from 'ee/ai/model_selection/model_selector.vue';
import ModelAllowListCell from 'ee/ai/shared/feature_settings/model_allow_list_cell.vue';
import BaseFeatureSettingsTable from 'ee/ai/shared/feature_settings/base_feature_settings_table.vue';

import {
  mockCodeSuggestionsFeatureSettings,
  mockAgenticChatFeatureSetting,
  mockDuoDeveloperFeatureSetting,
} from './mock_data';

describe('ModelSelectionFeatureSettingsTable', () => {
  let wrapper;
  const groupId = 'gid://gitlab/Group/1';

  const createComponent = (props = {}, provide = {}) => {
    wrapper = mountExtended(ModelSelectionFeatureSettingsTable, {
      propsData: {
        featureSettings: mockCodeSuggestionsFeatureSettings,
        isLoading: false,
        ...props,
      },
      provide: {
        groupId,
        autoRoutingEnabled: false,
        ...provide,
      },
    });
  };

  const findFeatureSettingsTable = () => wrapper.findComponent(ModelSelectionFeatureSettingsTable);
  const findBaseTable = () => wrapper.findComponent(BaseFeatureSettingsTable);
  const findTableRows = () => findFeatureSettingsTable().findAllComponents('tbody > tr');
  const findTableHeaders = () => findFeatureSettingsTable().findAllComponents('thead > tr');
  const findRowFeatureNameByIdx = (idx) => findTableRows().at(idx).findAll('td').at(0);
  const findModelSelectorByIdx = (idx) => findTableRows().at(idx).findComponent(ModelSelector);
  const findModelAllowListCell = () => wrapper.findComponent(ModelAllowListCell);
  const findModelAllowListSelector = () => wrapper.findComponent(ModelAllowListSelector);

  it('renders the component', () => {
    createComponent();

    expect(findFeatureSettingsTable().exists()).toBe(true);
  });

  describe('table items', () => {
    const findItemModel = () => findBaseTable().props('items')[0].model;

    const featureSetting = mockCodeSuggestionsFeatureSettings[0]; // selects the default 'Claude Sonnet 3.7'
    // A reset-to-default selection comes back with an empty ref and name, not null.
    const resetToDefault = { ...featureSetting, selectedModel: { ref: '', name: '' } };

    it.each`
      description                              | setting                                      | autoRoutingEnabled | expected
      ${'a selected model'}                    | ${featureSetting}                            | ${false}           | ${'Claude Sonnet 3.7'}
      ${'the GitLab default model'}            | ${resetToDefault}                            | ${false}           | ${'Claude Sonnet 3.7 - Default'}
      ${'Duo Developer with model routing'}    | ${mockDuoDeveloperFeatureSetting}            | ${true}            | ${'Auto'}
      ${'Duo Developer without model routing'} | ${mockDuoDeveloperFeatureSetting}            | ${false}           | ${'Claude Sonnet 4.0 - Default'}
      ${'no selection and no default model'}   | ${{ ...resetToDefault, defaultModel: null }} | ${false}           | ${''}
    `(
      'sets `model` to the text shown in the model selector for $description',
      ({ setting, autoRoutingEnabled, expected }) => {
        createComponent({ featureSettings: [setting] }, { autoRoutingEnabled });

        expect(findItemModel()).toBe(expected);
      },
    );
  });

  describe('rows', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders column headers', () => {
      const headers = findTableHeaders().at(0).findAll('th');

      // The Feature and Model columns are sortable, so their headers also contain the sort affordance text.
      expect(headers.at(0).text()).toContain('Feature');
      expect(headers.at(1).text()).toContain('Model');
    });

    it('renders row data for each feature setting', () => {
      expect(findTableRows()).toHaveLength(mockCodeSuggestionsFeatureSettings.length);
    });

    it('renders the feature name', () => {
      expect(findRowFeatureNameByIdx(0).text()).toBe('Code Completion');
      expect(findRowFeatureNameByIdx(1).text()).toBe('Code Generation');
    });

    it('renders the model select dropdown and passes the correct props', () => {
      ['Claude Sonnet 3.7', 'Claude Sonnet 3.7 - Default'].forEach((model, idx) => {
        expect(findModelSelectorByIdx(idx).props()).toEqual({
          aiFeatureSetting: {
            ...mockCodeSuggestionsFeatureSettings[idx],
            model,
          },
          batchUpdateIsSaving: false,
          unavailableModelName: null,
        });
      });
    });

    it('forwards the batchUpdateIsSaving prop to each model selector', () => {
      createComponent({ batchUpdateIsSaving: true });

      [0, 1].forEach((idx) => {
        expect(findModelSelectorByIdx(idx).props('batchUpdateIsSaving')).toBe(true);
      });
    });
  });

  describe('unavailable model notice', () => {
    const [featureSetting] = mockCodeSuggestionsFeatureSettings;
    const removedModel = {
      ref: 'claude_3_opus_20240229',
      name: 'Claude Opus 3',
      modelProvider: '',
    };
    const findUnavailableModelName = () => findModelSelectorByIdx(0).props('unavailableModelName');

    describe('when the pinned model is not in the selectable models', () => {
      it('passes the stored model name to the model selector', () => {
        createComponent({ featureSettings: [{ ...featureSetting, selectedModel: removedModel }] });

        expect(findUnavailableModelName()).toBe('Claude Opus 3');
      });

      it('passes the stored model ref when the stored name is empty', () => {
        createComponent({
          featureSettings: [{ ...featureSetting, selectedModel: { ...removedModel, name: '' } }],
        });

        expect(findUnavailableModelName()).toBe('claude_3_opus_20240229');
      });
    });

    describe('when the pinned model is in the selectable models', () => {
      it('passes no model name to the model selector', () => {
        createComponent({ featureSettings: [featureSetting] });

        expect(findUnavailableModelName()).toBeNull();
      });
    });

    describe('when no model is pinned', () => {
      it('passes no model name to the model selector', () => {
        createComponent({ featureSettings: [{ ...featureSetting, selectedModel: null }] });

        expect(findUnavailableModelName()).toBeNull();
      });
    });
  });

  describe('available models field', () => {
    describe('when `showAvailableModelsField` is false (default)', () => {
      beforeEach(() => {
        createComponent();
      });

      it('renders only the feature and model columns', () => {
        const headers = findTableHeaders().at(0).findAll('th');

        // The Feature and Model columns are sortable, so their headers also contain the sort affordance text.
        expect(headers.at(0).text()).toContain('Feature');
        expect(headers.at(1).text()).toContain('Model');
      });

      it('does not render the configure button or selector', () => {
        expect(findModelAllowListCell().exists()).toBe(false);
        expect(findModelAllowListSelector().exists()).toBe(false);
      });
    });

    describe('when `showAvailableModelsField` is true', () => {
      beforeEach(() => {
        createComponent({
          showAvailableModelsField: true,
          featureSettings: [mockAgenticChatFeatureSetting],
        });
      });

      it('renders the allowlist feature and default model column headers', () => {
        const headers = findTableHeaders().at(0).findAll('th');

        // The Feature column is sortable, so its header also contains the sort affordance text.
        expect(headers).toHaveLength(2);
        expect(headers.at(0).text()).toContain('Feature');
        expect(headers.at(1).text()).toBe('Default model');
      });

      describe('model allow list cell', () => {
        it('renders the configure button', () => {
          expect(findModelAllowListCell().exists()).toBe(true);
        });

        it('passes the feature `allowList` to the cell', () => {
          expect(findModelAllowListCell().props('allowList')).toEqual(
            mockAgenticChatFeatureSetting.allowList,
          );
        });

        describe('`disabled` state', () => {
          it('is not disabled when the feature has an allow-list', () => {
            expect(findModelAllowListCell().props('disabled')).toBe(false);
          });

          it('is disabled when the feature has no allow-list', () => {
            createComponent({
              showAvailableModelsField: true,
              featureSettings: [{ ...mockAgenticChatFeatureSetting, allowList: null }],
            });

            expect(findModelAllowListCell().props('disabled')).toBe(true);
          });

          it('is disabled while the feature is saving, even when the feature has an allow-list', async () => {
            expect(findModelAllowListCell().props('disabled')).toBe(false);

            findModelSelectorByIdx(0).vm.$emit('update:is-saving', true);
            await nextTick();

            expect(findModelAllowListCell().props('disabled')).toBe(true);
          });

          it('re-enables after saving completes when the feature still has an allow-list', async () => {
            findModelSelectorByIdx(0).vm.$emit('update:is-saving', true);
            await nextTick();
            expect(findModelAllowListCell().props('disabled')).toBe(true);

            findModelSelectorByIdx(0).vm.$emit('update:is-saving', false);
            await nextTick();
            expect(findModelAllowListCell().props('disabled')).toBe(false);
          });
        });

        describe('showModal guard', () => {
          it('does not open the modal while the feature is saving', async () => {
            findModelSelectorByIdx(0).vm.$emit('update:is-saving', true);
            await nextTick();

            await findModelAllowListCell().vm.$emit('click');

            expect(findModelAllowListSelector().props('visible')).toBe(false);
          });
        });

        describe('`isLoading` state', () => {
          it.each([false, true])(
            'passes `isLoading` as %s when isSaving is %s',
            async (isSaving) => {
              findModelSelectorByIdx(0).vm.$emit('update:is-saving', isSaving);
              await nextTick();

              expect(findModelAllowListCell().props('isLoading')).toBe(isSaving);
            },
          );
        });

        it('renders the ModelAllowListSelector with the active feature setting when configure is clicked', async () => {
          expect(findModelAllowListSelector().props()).toMatchObject({
            aiFeatureSetting: null,
            visible: false,
          });

          await findModelAllowListCell().vm.$emit('click');

          expect(findModelAllowListSelector().props()).toMatchObject({
            aiFeatureSetting: mockAgenticChatFeatureSetting,
            visible: true,
          });
        });

        it('updates `isAllowlistModalVisible` when the selector emits `update:visible`', async () => {
          await findModelAllowListCell().vm.$emit('click');

          expect(findModelAllowListSelector().props('visible')).toBe(true);

          findModelAllowListSelector().vm.$emit('update:visible', false);
          await nextTick();

          expect(findModelAllowListSelector().props('visible')).toBe(false);
        });
      });
    });
  });
});
