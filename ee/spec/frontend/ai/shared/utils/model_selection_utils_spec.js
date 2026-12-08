import { GITLAB_DEFAULT_MODEL, DUO_DEVELOPER_FEATURE } from 'ee/ai/model_selection/constants';
import {
  formatDefaultModelData,
  buildAutoModelOption,
  reorderAutoOptionFirst,
  isDuoDeveloperAutoRouted,
  getUnavailablePinnedModelName,
  filterModelsBySearchTerm,
} from 'ee/ai/shared/utils/model_selection_utils';

describe('formatDefaultModelData', () => {
  const defaultModelData = {
    name: 'Claude Sonnet 4.5',
    ref: GITLAB_DEFAULT_MODEL,
    modelProvider: 'Anthropic',
    modelDescription: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
  };

  const formattedDefaultModelData = {
    text: 'Claude Sonnet 4.5 - Default',
    value: GITLAB_DEFAULT_MODEL,
    provider: 'Anthropic',
    description: 'Fast, cost-effective responses.',
    costIndicator: '$$$',
  };

  it('returns formatted default model data without requiresPaidCredits when it is absent', () => {
    expect(formatDefaultModelData(defaultModelData)).toStrictEqual(formattedDefaultModelData);
  });

  it.each([true, false])('passes through requiresPaidCredits when it is %s', (value) => {
    expect(
      formatDefaultModelData({ ...defaultModelData, requiresPaidCredits: value }),
    ).toStrictEqual({ ...formattedDefaultModelData, requiresPaidCredits: value });
  });
});

describe('isDuoDeveloperAutoRouted', () => {
  it.each`
    autoRoutingEnabled | feature                  | expected
    ${true}            | ${DUO_DEVELOPER_FEATURE} | ${true}
    ${false}           | ${DUO_DEVELOPER_FEATURE} | ${false}
    ${true}            | ${'code_generations'}    | ${false}
  `(
    'returns $expected when routing is $autoRoutingEnabled for $feature',
    ({ autoRoutingEnabled, feature, expected }) => {
      expect(isDuoDeveloperAutoRouted(autoRoutingEnabled, feature)).toBe(expected);
    },
  );
});

describe('buildAutoModelOption', () => {
  it('builds the default "Auto" option', () => {
    expect(buildAutoModelOption()).toEqual({
      text: 'Auto',
      value: GITLAB_DEFAULT_MODEL,
      description: 'GitLab dynamically routes each request to the most suitable model',
    });
  });
});

describe('reorderAutoOptionFirst', () => {
  it('moves the "Auto" option to the top of the list', () => {
    const models = [
      { text: 'Claude Sonnet 4.0', value: 'claude_sonnet_4_20250514' },
      { text: 'Auto', value: GITLAB_DEFAULT_MODEL },
      { text: 'Claude Sonnet 4.6', value: 'claude_sonnet_4_6' },
    ];

    expect(reorderAutoOptionFirst(models)).toEqual([
      { text: 'Auto', value: GITLAB_DEFAULT_MODEL },
      { text: 'Claude Sonnet 4.0', value: 'claude_sonnet_4_20250514' },
      { text: 'Claude Sonnet 4.6', value: 'claude_sonnet_4_6' },
    ]);
  });

  it('returns the list unchanged when there is no "Auto" option', () => {
    const models = [
      { text: 'Claude Sonnet 4.0', value: 'claude_sonnet_4_20250514' },
      { text: 'Claude Sonnet 4.6', value: 'claude_sonnet_4_6' },
    ];

    expect(reorderAutoOptionFirst(models)).toBe(models);
  });
});

describe('getUnavailablePinnedModelName', () => {
  const availableModels = [{ ref: 'claude_sonnet_4_6', name: 'Claude Sonnet 4.6' }];

  describe('when there is no pinned model', () => {
    it('returns null', () => {
      expect(getUnavailablePinnedModelName(null, availableModels)).toBeNull();
    });
  });

  describe('when the pinned model is available', () => {
    it('returns null', () => {
      expect(getUnavailablePinnedModelName(availableModels[0], availableModels)).toBeNull();
    });
  });

  describe('when the pinned model is no longer available', () => {
    it('returns the stored model name', () => {
      expect(
        getUnavailablePinnedModelName(
          { ref: 'claude_haiku_4_5', name: 'Claude Haiku 4.5' },
          availableModels,
        ),
      ).toBe('Claude Haiku 4.5');
    });

    it('returns the model ref when the stored name is empty', () => {
      expect(getUnavailablePinnedModelName({ ref: 'claude_haiku_4_5', name: '' })).toBe(
        'claude_haiku_4_5',
      );
    });
  });
});

describe('filterModelsBySearchTerm', () => {
  const models = [
    {
      value: 'claude_sonnet_vertex_default',
      text: 'Claude Sonnet 4.6 - Gemini Enterprise Agent Platform - Default',
      provider: 'Gemini Enterprise Agent Platform',
    },
    {
      value: 'gemini_flash_vertex',
      text: 'Gemini 3.5 Flash - Gemini Enterprise Agent Platform',
      provider: 'Gemini Enterprise Agent Platform',
    },
    { value: 'claude_haiku_bedrock', text: 'Claude Haiku 4.5 - Bedrock', provider: 'Bedrock' },
    {
      value: 'claude_haiku_vertex',
      text: 'Claude Haiku 4.5 - Gemini Enterprise Agent Platform',
      provider: 'Gemini Enterprise Agent Platform',
    },
    { value: 'gemini_self_hosted', text: 'Gemini on our cluster' },
  ];

  const search = (term) => filterModelsBySearchTerm(models, term).map(({ value }) => value);

  it('returns name matches before provider-only matches', () => {
    expect(search('gemini')).toEqual([
      'gemini_flash_vertex',
      'gemini_self_hosted',
      'claude_sonnet_vertex_default',
      'claude_haiku_vertex',
    ]);
  });

  it('returns the models of a provider', () => {
    expect(search('bedrock')).toEqual(['claude_haiku_bedrock']);
  });

  it('ignores the case of the search term', () => {
    expect(search('HAIKU')).toEqual(['claude_haiku_bedrock', 'claude_haiku_vertex']);
  });

  it('returns no models when nothing matches', () => {
    expect(search('mistral')).toEqual([]);
  });
});
