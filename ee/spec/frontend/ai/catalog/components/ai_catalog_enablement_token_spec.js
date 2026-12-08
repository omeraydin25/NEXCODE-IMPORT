import { GlFilteredSearchSuggestion, GlFilteredSearchTokenSegment, GlIcon } from '@gitlab/ui';
import { mount } from '@vue/test-utils';
import AiCatalogEnablementToken from 'ee/ai/catalog/components/ai_catalog_enablement_token.vue';
import BaseToken from '~/vue_shared/components/filtered_search_bar/tokens/base_token.vue';
import { OPERATORS_IS_OR } from '~/vue_shared/components/filtered_search_bar/constants';

describe('AiCatalogEnablementToken', () => {
  let wrapper;

  const options = [
    { icon: 'group', value: 'INHERITANCE', title: 'Enabled for group' },
    { icon: 'project', value: 'PROJECT_DIRECT', title: 'Enabled in projects' },
    { icon: 'dash', value: 'NONE', title: 'Not enabled' },
  ];

  const mockConfig = {
    type: 'enabled-by',
    title: 'Enablement',
    icon: 'power',
    token: AiCatalogEnablementToken,
    operators: OPERATORS_IS_OR,
    multiSelect: true,
    options,
  };

  const findBaseToken = () => wrapper.findComponent(BaseToken);
  const findSuggestions = () => wrapper.findAllComponents(GlFilteredSearchSuggestion);
  const findTokenSegments = () => wrapper.findAllComponents(GlFilteredSearchTokenSegment);

  const createComponent = ({ props = {}, stubs = {}, listeners = {} } = {}) => {
    wrapper = mount(AiCatalogEnablementToken, {
      propsData: {
        active: false,
        config: mockConfig,
        value: { data: '' },
        ...props,
      },
      provide: {
        portalName: 'fake target',
        alignSuggestions: function fakeAlignSuggestions() {},
        suggestionsListClass: () => 'custom-class',
        termsAsTokens: () => false,
      },
      stubs: {
        Portal: true,
        GlFilteredSearchSuggestionList: {
          template: '<div></div>',
          methods: {
            getValue: () => '=',
          },
        },
        ...stubs,
      },
      listeners,
    });
  };

  describe('BaseToken props', () => {
    beforeEach(() => {
      createComponent();
    });

    it('passes the options as suggestions', () => {
      expect(findBaseToken().props('suggestions')).toEqual(options);
    });

    // GlFilteredSearchToken renders `config.options` itself, which bypasses multi-select handling.
    it('does not pass the options in the config', () => {
      const { options: _, ...expectedConfig } = mockConfig;

      expect(findBaseToken().props('config')).toEqual(expectedConfig);
    });

    it('identifies suggestions by their value', () => {
      expect(findBaseToken().props('valueIdentifier')(options[1])).toBe('PROJECT_DIRECT');
    });
  });

  describe('view', () => {
    it.each`
      value                                                   | expectedText
      ${{ data: 'INHERITANCE', operator: '=' }}               | ${'Enabled for group'}
      ${{ data: ['PROJECT_DIRECT'], operator: '||' }}         | ${'Enabled in projects'}
      ${{ data: ['INHERITANCE', 'NONE'], operator: '||' }}    | ${'Enabled for group, Not enabled'}
      ${{ data: ['INHERITANCE', 'UNKNOWN'], operator: '||' }} | ${'Enabled for group, UNKNOWN'}
    `('shows "$expectedText" for $value.operator $value.data', ({ value, expectedText }) => {
      createComponent({ props: { value } });

      const tokenSegments = findTokenSegments();
      expect(tokenSegments).toHaveLength(3); // Enablement, operator, value
      expect(tokenSegments.at(2).text()).toBe(expectedText);
    });
  });

  describe('suggestions', () => {
    const createActiveComponent = (value) =>
      createComponent({
        props: { active: true, value },
        stubs: { GlFilteredSearchSuggestionList: false },
      });

    const findCheckedValues = () =>
      findSuggestions()
        .wrappers.filter((suggestion) =>
          suggestion
            .findAllComponents(GlIcon)
            .wrappers.some((icon) => icon.props('name') === 'check'),
        )
        .map((suggestion) => suggestion.props('value'));

    it('renders a suggestion with its icon and title for each option', () => {
      createActiveComponent({ data: 'NONE', operator: '=' });

      expect(findSuggestions().wrappers.map((suggestion) => suggestion.props('value'))).toEqual([
        'INHERITANCE',
        'PROJECT_DIRECT',
        'NONE',
      ]);
      expect(findSuggestions().at(0).text()).toBe('Enabled for group');
      expect(findSuggestions().at(0).findComponent(GlIcon).props('name')).toBe('group');
    });

    it('marks the selected values when multiple values are selected', () => {
      createActiveComponent({ data: ['INHERITANCE', 'NONE'], operator: '||' });

      expect(findCheckedValues()).toEqual(['INHERITANCE', 'NONE']);
    });

    it('does not mark values with the "is" operator', () => {
      createActiveComponent({ data: 'NONE', operator: '=' });

      expect(findSuggestions()).toHaveLength(3);

      expect(findCheckedValues()).toEqual([]);
    });
  });

  it('forwards BaseToken events', () => {
    const onInput = jest.fn();
    createComponent({ listeners: { input: onInput } });

    findBaseToken().vm.$emit('input', { data: 'NONE', operator: '=' });

    expect(onInput).toHaveBeenCalledWith({ data: 'NONE', operator: '=' });
  });
});
