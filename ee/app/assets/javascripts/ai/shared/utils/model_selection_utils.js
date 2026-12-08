import { partition } from 'lodash-es';
import { __, s__, sprintf } from '~/locale';
import { GITLAB_DEFAULT_MODEL, DUO_DEVELOPER_FEATURE } from 'ee/ai/model_selection/constants';

export const formatDefaultModelData = (defaultModel) => {
  const { name, modelProvider, modelDescription, costIndicator, requiresPaidCredits } =
    defaultModel;

  const formattedModelText = sprintf(__('%{modelName} - Default'), { modelName: name }) || '';

  return {
    text: formattedModelText,
    value: GITLAB_DEFAULT_MODEL,
    provider: modelProvider,
    description: modelDescription,
    costIndicator,
    ...(requiresPaidCredits === undefined ? {} : { requiresPaidCredits }),
  };
};

export const isDuoDeveloperAutoRouted = (autoRoutingEnabled, feature) =>
  Boolean(autoRoutingEnabled) && feature === DUO_DEVELOPER_FEATURE;

export const buildAutoModelOption = () => ({
  text: s__('ModelSelection|Auto'),
  value: GITLAB_DEFAULT_MODEL,
  description: s__(
    'ModelSelection|GitLab dynamically routes each request to the most suitable model',
  ),
});

export const getUnavailablePinnedModelName = (pinnedModel, availableModels = []) => {
  if (!pinnedModel?.ref) return null;
  if (availableModels.some(({ ref }) => ref === pinnedModel.ref)) return null;

  return pinnedModel.name || pinnedModel.ref;
};

export const reorderAutoOptionFirst = (models) => {
  const autoOption = models.find(({ value }) => value === GITLAB_DEFAULT_MODEL);

  if (!autoOption) return models;

  return [autoOption, ...models.filter(({ value }) => value !== GITLAB_DEFAULT_MODEL)];
};

// The gateway adds the hosting provider to the model name ("Claude Haiku 4.5 -
// Gemini Enterprise Agent Platform"), so a search for "gemini" also matches
// the models of other vendors. Models that match by name come first.
export const filterModelsBySearchTerm = (models, searchTerm) => {
  const term = searchTerm.toLowerCase();
  const matches = models.filter(({ text }) => text.toLowerCase().includes(term));
  const [nameMatches, providerOnlyMatches] = partition(matches, ({ text, provider }) => {
    const name = provider ? text.replace(` - ${provider}`, '') : text;

    return name.toLowerCase().includes(term);
  });

  return [...nameMatches, ...providerOnlyMatches];
};
