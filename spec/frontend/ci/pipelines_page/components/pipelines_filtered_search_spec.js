import {
  GlFilteredSearch,
  GlFilteredSearchSuggestion,
  GlFilteredSearchToken,
  GlToken,
} from '@gitlab/ui';
import MockAdapter from 'axios-mock-adapter';
import { nextTick } from 'vue';
import { mockTracking, unmockTracking } from 'helpers/tracking_helper';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import Api from '~/api';
import axios from '~/lib/utils/axios_utils';
import PipelinesFilteredSearch from '~/ci/pipelines_page/components/pipelines_filtered_search.vue';
import {
  FILTERED_SEARCH_TERM,
  OPERATORS_IS,
} from '~/vue_shared/components/filtered_search_bar/constants';
import { TRACKING_CATEGORIES } from '~/ci/constants';
import { branches, mockSearch, tags, users } from 'jest/ci/pipeline_details/mock_data';

describe('Pipelines filtered search', () => {
  let wrapper;
  let mock;

  const findFilteredSearch = () => wrapper.findComponent(GlFilteredSearch);
  const getSearchToken = (type) =>
    findFilteredSearch()
      .props('availableTokens')
      .find((token) => token.type === type);
  const findBranchToken = () => getSearchToken('ref');
  const findTagToken = () => getSearchToken('tag');
  const findUserToken = () => getSearchToken('username');
  const findStatusToken = () => getSearchToken('status');
  const findSourceToken = () => getSearchToken('source');
  const findNameToken = () => getSearchToken('name');
  const findNameTokenComponent = () =>
    wrapper
      .findAllComponents(GlFilteredSearchToken)
      .wrappers.find((token) => token.props('config').type === 'name');
  const findSearchInput = () => wrapper.findByTestId('filtered-search-token-segment-input');
  const focusSearchInput = async () => {
    await nextTick();
    wrapper.findByTestId('filtered-search-term-input').element.focus();
    await nextTick();
  };

  const createComponent = ({ params = {}, glFeatures = { pipelineNameFilter: true } } = {}) => {
    wrapper = mountExtended(PipelinesFilteredSearch, {
      propsData: {
        params,
      },
      provide: {
        defaultBranchName: 'main',
        projectId: '21',
        glFeatures,
      },
      attachTo: document.body,
    });
  };

  beforeEach(() => {
    mock = new MockAdapter(axios);

    jest.spyOn(Api, 'projectUsers').mockResolvedValue(users);
    jest.spyOn(Api, 'branches').mockResolvedValue({ data: branches });
    jest.spyOn(Api, 'tags').mockResolvedValue({ data: tags });
  });

  afterEach(() => {
    mock.restore();
  });

  it('displays UI elements', () => {
    createComponent();
    expect(findFilteredSearch().exists()).toBe(true);
  });

  it('displays search tokens', () => {
    createComponent();
    expect(findUserToken()).toMatchObject({
      type: 'username',
      icon: 'user',
      title: 'Trigger author',
      unique: true,
      projectId: '21',
      operators: OPERATORS_IS,
    });

    expect(findBranchToken()).toMatchObject({
      type: 'ref',
      icon: 'branch',
      title: 'Branch name',
      unique: true,
      projectId: '21',
      defaultBranchName: 'main',
      operators: OPERATORS_IS,
    });

    expect(findSourceToken()).toMatchObject({
      type: 'source',
      icon: 'trigger-source',
      title: 'Source',
      unique: true,
      operators: OPERATORS_IS,
    });

    expect(findStatusToken()).toMatchObject({
      type: 'status',
      icon: 'status',
      title: 'Status',
      unique: true,
      operators: OPERATORS_IS,
    });

    expect(findTagToken()).toMatchObject({
      type: 'tag',
      icon: 'tag',
      title: 'Tag name',
      unique: true,
      operators: OPERATORS_IS,
    });

    expect(findNameToken()).toMatchObject({
      type: 'name',
      icon: 'pipeline',
      title: 'Pipeline name',
      unique: true,
      operators: [{ value: '=', description: 'is' }],
    });
  });

  it('emits filter-pipelines on submit with correct filter', () => {
    createComponent();
    findFilteredSearch().vm.$emit('submit', mockSearch);

    expect(wrapper.emitted('filter-pipelines')).toHaveLength(1);
    expect(wrapper.emitted('filter-pipelines')[0]).toEqual([mockSearch]);
  });

  describe('pipeline name input', () => {
    beforeEach(async () => {
      createComponent();
      await focusSearchInput();
      await findSearchInput().setValue('Pipeline');
      await findSearchInput().trigger('keydown', { key: ':' });
      await findSearchInput().trigger('keydown', { key: '=' });
      await findSearchInput().trigger('keydown', { key: ' ' });
    });

    it.each([
      'Nightly build',
      'Build "release"',
      'release/1.2+3',
      'Any',
      '"Quoted name"',
      '  тест 🧪 & ? = # % + \\ path  ',
      '\uFEFF',
      ' \uFEFF ',
    ])('submits the exact name %s', async (name) => {
      await findSearchInput().setValue(name);
      expect(wrapper.findAllByTestId('filtered-search-suggestion')).toHaveLength(0);
      await findSearchInput().trigger('keydown', { key: 'Enter' });

      expect(wrapper.emitted('filter-pipelines')).toHaveLength(1);
      expect(wrapper.emitted('filter-pipelines')[0][0]).toMatchObject([
        { type: 'name', value: { data: name, operator: '=' } },
      ]);
      expect(wrapper.emitted('filter-pipelines')[0][0]).toHaveLength(1);
    });

    it.each(['', '   ', '\u0085', '\u00a0\u1680\u2000\u202f\u205f\u3000'])(
      'drops a blank name %j on submit',
      async (name) => {
        await findSearchInput().setValue(name);
        await findSearchInput().trigger('keydown', { key: 'Enter' });

        expect(wrapper.emitted('filter-pipelines')[0]).toEqual([[]]);
        expect(findNameTokenComponent()).toBeUndefined();
      },
    );
  });

  it('preserves a name after blur, lets it be edited, and removes it with the close button', async () => {
    createComponent();
    await focusSearchInput();
    await findSearchInput().setValue('Pipeline');
    const suggestion = wrapper
      .findAllComponents(GlFilteredSearchSuggestion)
      .wrappers.find((item) => item.props('value') === 'name');
    await suggestion.find('button').trigger('mousedown');
    await findSearchInput().setValue('Nightly "release" build');
    findSearchInput().element.blur();
    await nextTick();

    expect(findNameTokenComponent().text()).toContain('Nightly "release" build');

    await findNameTokenComponent()
      .findAll('[data-testid="filtered-search-token-segment"]')
      .at(2)
      .trigger('mousedown', { button: 0 });
    await findSearchInput().setValue('Updated "release" build');
    await findSearchInput().trigger('keydown', { key: 'Enter' });

    expect(wrapper.emitted('filter-pipelines')[0][0]).toMatchObject([
      { type: 'name', value: { data: 'Updated "release" build', operator: '=' } },
    ]);
    findSearchInput().element.blur();
    await nextTick();

    const dataToken = findNameTokenComponent()
      .findAllComponents(GlToken)
      .wrappers.find((token) => !token.props('viewOnly'));
    await dataToken.find('button').trigger('click');
    await findSearchInput().trigger('keydown', { key: 'Enter' });

    expect(wrapper.emitted('filter-pipelines')[1]).toEqual([[]]);
    expect(findNameTokenComponent()).toBeUndefined();
  });

  it('submits raw text without offering a text search option', async () => {
    createComponent();
    await focusSearchInput();
    await findSearchInput().setValue('raw text');

    expect(wrapper.text()).not.toContain('Search for this text');

    await findSearchInput().trigger('keydown', { key: 'Enter' });

    expect(wrapper.emitted('filter-pipelines')[0]).toEqual([['raw text']]);
  });

  it('keeps the applied tokens when the params change', async () => {
    createComponent();
    const anyUserToken = { type: 'username', value: { data: 'Any', operator: '=' } };
    findFilteredSearch().vm.$emit('input', [anyUserToken]);
    await nextTick();

    await wrapper.setProps({ params: {} });

    expect(findFilteredSearch().props('value')).toEqual([
      expect.objectContaining(anyUserToken),
      expect.objectContaining({ type: FILTERED_SEARCH_TERM, value: { data: '' } }),
    ]);
  });

  it('disables tag name token when branch name token is active', async () => {
    createComponent();
    findFilteredSearch().vm.$emit('input', [
      { type: 'ref', value: { data: 'branch-1', operator: '=' } },
      { type: FILTERED_SEARCH_TERM, value: { data: '' } },
    ]);

    await nextTick();
    expect(findBranchToken().disabled).toBe(false);
    expect(findTagToken().disabled).toBe(true);
  });

  it('disables branch name token when tag name token is active', async () => {
    createComponent();
    findFilteredSearch().vm.$emit('input', [
      { type: 'tag', value: { data: 'tag-1', operator: '=' } },
      { type: FILTERED_SEARCH_TERM, value: { data: '' } },
    ]);

    await nextTick();
    expect(findBranchToken().disabled).toBe(true);
    expect(findTagToken().disabled).toBe(false);
  });

  it('resets tokens disabled state on clear', async () => {
    createComponent();
    findFilteredSearch().vm.$emit('clearInput');

    await nextTick();
    expect(findBranchToken().disabled).toBe(false);
    expect(findTagToken().disabled).toBe(false);
  });

  it('resets tokens disabled state when clearing tokens by backspace', async () => {
    createComponent();
    findFilteredSearch().vm.$emit('input', [{ type: FILTERED_SEARCH_TERM, value: { data: '' } }]);

    await nextTick();
    expect(findBranchToken().disabled).toBe(false);
    expect(findTagToken().disabled).toBe(false);
  });

  describe('Url query params', () => {
    const params = {
      username: 'deja.green',
      ref: 'main',
      name: 'Nightly "release" + build',
    };

    beforeEach(() => {
      createComponent({ params });
    });

    it('sets default value if url query params', () => {
      const expectedValueProp = [
        {
          type: 'username',
          value: {
            data: params.username,
            operator: '=',
          },
        },
        {
          type: 'ref',
          value: {
            data: params.ref,
            operator: '=',
          },
        },
        {
          type: 'name',
          value: {
            data: params.name,
            operator: '=',
          },
        },
        { type: FILTERED_SEARCH_TERM, value: { data: '' } },
      ];

      expect(findFilteredSearch().props('value')).toMatchObject(expectedValueProp);
      expect(findFilteredSearch().props('value')).toHaveLength(expectedValueProp.length);
      expect(
        wrapper
          .findAllComponents(GlFilteredSearchToken)
          .wrappers.find((token) => token.props('config').type === 'name')
          .text(),
      ).toContain(params.name);
    });
  });

  describe.each([
    ['disabled', { pipelineNameFilter: false }],
    ['missing', {}],
  ])('with the name filter flag %s', (_, glFeatures) => {
    beforeEach(() => {
      createComponent({ params: { name: 'Nightly build', status: 'success' }, glFeatures });
    });

    it('hides the name token and discards a stale initial name', () => {
      expect(
        findFilteredSearch()
          .props('availableTokens')
          .map(({ type }) => type),
      ).toEqual(['username', 'ref', 'tag', 'status', 'source']);
      expect(findNameTokenComponent()).toBeUndefined();
      expect(findFilteredSearch().props('value')).toMatchObject([
        { type: 'status', value: { data: 'success', operator: '=' } },
        { type: 'filtered-search-term', value: { data: '' } },
      ]);
    });

    it('discards stale submitted name tokens and keeps other filters', () => {
      const status = { type: 'status', value: { data: 'success', operator: '=' } };
      findFilteredSearch().vm.$emit('submit', [
        { type: 'name', value: { data: 'Nightly build', operator: '=' } },
        status,
      ]);

      expect(wrapper.emitted('filter-pipelines')[0]).toEqual([[status]]);
    });

    it('keeps raw text search behavior unchanged', async () => {
      await focusSearchInput();
      await findSearchInput().setValue('raw text');
      await findSearchInput().trigger('keydown', { key: 'Enter' });

      expect(wrapper.emitted('filter-pipelines')[0][0]).toMatchObject([
        { type: 'status', value: { data: 'success', operator: '=' } },
        'raw text',
      ]);
      expect(wrapper.text()).not.toContain('Search for this text');
    });
  });

  describe('tracking', () => {
    afterEach(() => {
      unmockTracking();
    });

    it('tracks filtered search click', () => {
      createComponent();
      const trackingSpy = mockTracking(undefined, wrapper.element, jest.spyOn);

      findFilteredSearch().vm.$emit('submit', mockSearch);

      expect(trackingSpy).toHaveBeenCalledWith(undefined, 'click_filtered_search', {
        label: TRACKING_CATEGORIES.search,
      });
    });
  });
});
