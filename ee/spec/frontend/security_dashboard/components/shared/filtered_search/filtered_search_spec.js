import { nextTick } from 'vue';
import { GlFilteredSearch, GlFilteredSearchToken } from '@gitlab/ui';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import waitForPromises from 'helpers/wait_for_promises';
import FilteredSearch from 'ee/security_dashboard/components/shared/filtered_search/filtered_search.vue';
import { ALL_ID } from 'ee/security_dashboard/components/shared/filtered_search/constants';
import { MALWARE_TOKEN_DEFINITION } from 'ee/security_dashboard/components/shared/filtered_search/tokens/constants';
import {
  OPERATORS_OR,
  OPERATORS_OR_NOT,
} from '~/vue_shared/components/filtered_search_bar/constants';

const TEST_TOKEN_A_DEFINITION = {
  type: 'tokenA',
  title: 'Token A',
  multiSelect: true,
  unique: true,
  token: () => {},
  operators: OPERATORS_OR,
};

const TEST_TOKEN_B_DEFINITION = {
  ...TEST_TOKEN_A_DEFINITION,
  type: 'tokenB',
  title: 'Token B',
};

const TEST_TOKEN_WITH_DEFAULTS = {
  type: 'tokenWithDefaults',
  title: 'Token With Defaults',
  multiSelect: true,
  unique: true,
  token: {
    defaultValues: () => ['default1', 'default2'],
  },
  operators: OPERATORS_OR,
};

const TEST_TOKEN_WITH_TRANSFORMS = {
  type: 'tokenWithTransforms',
  title: 'Token With Transforms',
  multiSelect: true,
  unique: true,
  token: {
    transformFilters: (data, { filters, operator, dashboardType }) => ({
      ...filters,
      transformedKey: data.map((v) => `${operator === '!=' ? 'not_' : ''}transformed_${v}`),
      ...(dashboardType ? { dashboardType } : {}),
    }),
    transformQueryParams: (data) => data.map((v) => `param_${v}`).join('|'),
    parseQueryParams: (values) => values.map((v) => v.replace('param_', '')),
  },
  operators: OPERATORS_OR_NOT,
};

const TEST_REF = { id: 'gid://gitlab/Security::ProjectTrackedContext/2', name: 'develop' };

const TEST_TRACKED_REF_TOKEN_DEFINITION = {
  type: 'trackedRefIds',
  title: 'Tracked ref',
  multiSelect: true,
  unique: true,
  token: {
    parseQueryParams: (values) => values.map((name) => ({ ...TEST_REF, name })),
  },
  operators: OPERATORS_OR,
};

const TEST_SECURITY_BOUNDARY_TOKEN_DEFINITION = {
  ...TEST_TOKEN_A_DEFINITION,
  type: 'securityBoundary',
  title: 'Security boundary',
  defaultBranchOnly: true,
};

const TEST_AUTHENTICATION_TOKEN_DEFINITION = {
  ...TEST_SECURITY_BOUNDARY_TOKEN_DEFINITION,
  type: 'authentication',
  title: 'Authentication',
};

const TEST_MALWARE_TOKEN_DEFINITION = {
  type: 'malware',
  title: 'Malware',
  defaultBranchOnly: true,
  multiSelect: false,
  unique: true,
  token: () => {},
  operators: OPERATORS_OR,
};

describe('Security Dashboard Filtered Search', () => {
  let wrapper;

  const createWrapper = ({ provide = {}, ...props } = {}) => {
    wrapper = shallowMountExtended(FilteredSearch, {
      propsData: {
        tokens: [TEST_TOKEN_A_DEFINITION, TEST_TOKEN_B_DEFINITION],
        ...props,
      },
      provide: {
        defaultBranchContext: null,
        dashboardType: '',
        ...provide,
      },
    });
  };

  const findFilteredSearch = () => wrapper.findComponent(GlFilteredSearch);

  // When using this function you need to provide all token values each time.
  // Because it sets the value with `input` event, it does not take into account the previous
  // `value` the filtered search had.
  // Each arg is [type, data] or [type, data, operator].
  const updateValueAndEmit = async (eventName, ...args) => {
    const component = findFilteredSearch().vm;

    component.$emit(
      'input',
      args.map(([type, tokenValue, operator = '||']) => {
        return { type, value: { data: tokenValue, operator } };
      }),
    );

    component.$emit(eventName);

    // the component uses two nextTicks to wait for updated value in Vue 3 compat mode
    await nextTick();
    await nextTick();
  };

  const getLastEmittedUrlParams = () => {
    return wrapper.emitted('url-params-changed').at(-1)[0];
  };

  const getLastEmittedFilters = () => {
    return wrapper.emitted('filters-changed').at(-1)[0];
  };

  afterEach(() => {
    setWindowLocation('');
  });

  it('renders GlFilteredSearch with correct props', () => {
    createWrapper();

    const filteredSearch = findFilteredSearch();

    expect(filteredSearch.props()).toMatchObject({
      placeholder: 'Filter results...',
      availableTokens: [TEST_TOKEN_A_DEFINITION, TEST_TOKEN_B_DEFINITION],
      value: [],
    });
  });

  describe('filters-changed event', () => {
    beforeEach(createWrapper);

    it('emits filters-changed when token is completed', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5', '10']]);

      expect(getLastEmittedFilters()).toEqual({ tokenA: ['5', '10'] });
    });

    it('maintains other filters when adding a new token', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5']]);
      await updateValueAndEmit('token-complete', ['tokenA', ['5']], ['tokenB', ['15']]);

      expect(getLastEmittedFilters()).toEqual({
        tokenA: ['5'],
        tokenB: ['15'],
      });
    });

    it('updates existing filter when token is modified', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5', '10']]);
      await updateValueAndEmit('token-complete', ['tokenA', ['20']]);

      expect(wrapper.emitted('filters-changed')).toHaveLength(3);
      expect(getLastEmittedFilters()).toEqual({ tokenA: ['20'] });
    });

    it('removes only the destroyed token while maintaining others', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5']], ['tokenB', ['15']]);
      await updateValueAndEmit('token-destroy', ['tokenB', ['15']]);

      expect(getLastEmittedFilters()).toEqual({ tokenB: ['15'] });
    });

    it('emits empty filters when last token is destroyed', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5']]);
      await updateValueAndEmit('token-destroy');

      expect(getLastEmittedFilters()).toEqual({});
    });

    it('removes ALL_ID value from token value', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', [ALL_ID]]);

      expect(getLastEmittedFilters()).toEqual({ tokenA: [] });
    });

    it('emits empty filters on clear', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5', '10']]);
      await updateValueAndEmit('clear', []);

      expect(getLastEmittedFilters()).toEqual({});
    });

    // GlFilteredSearch nulls a token's data while it is being edited; destroying a
    // sibling token in that state triggers an update that must not throw.
    it('treats a token with null data as an empty selection', async () => {
      await updateValueAndEmit('token-destroy', ['tokenA', null], ['tokenB', ['15']]);

      expect(getLastEmittedFilters()).toEqual({ tokenA: [], tokenB: ['15'] });
      expect(getLastEmittedUrlParams()).toMatchObject({ tokenA: undefined, tokenB: '15' });
    });
  });

  describe('sync from url parameters on component create', () => {
    it('initializes filters from URL parameters on mount', async () => {
      setWindowLocation('?tokenA=5,10&tokenB=20');
      createWrapper();
      await nextTick();

      expect(wrapper.emitted('filters-changed')).toHaveLength(1);
      expect(getLastEmittedFilters()).toEqual({
        tokenA: ['5', '10'],
        tokenB: ['20'],
      });
    });

    it('sets filtered search value from URL parameters', () => {
      setWindowLocation('?tokenA=5,10');
      createWrapper();

      expect(findFilteredSearch().props('value')).toEqual([
        {
          type: 'tokenA',
          value: {
            data: ['5', '10'],
            operator: '||',
          },
        },
      ]);
    });

    it('initializes with != operator from not[type] URL parameter', () => {
      setWindowLocation('?not[tokenA]=5,10');
      createWrapper();

      expect(findFilteredSearch().props('value')).toEqual([
        {
          type: 'tokenA',
          value: {
            data: ['5', '10'],
            operator: '!=',
          },
        },
      ]);
    });

    it('prefers include param over exclude param when both are present', () => {
      setWindowLocation('?tokenA=5&not[tokenA]=10');
      createWrapper();

      expect(findFilteredSearch().props('value')).toEqual([
        {
          type: 'tokenA',
          value: {
            data: ['5'],
            operator: '||',
          },
        },
      ]);
    });

    it('ignores URL parameters for unrecognized tokens', async () => {
      setWindowLocation('?tokenA=5,10&unknownToken=20');
      createWrapper();
      await nextTick();

      expect(getLastEmittedFilters()).toEqual({ tokenA: ['5', '10'] });
    });

    it('ignores empty URL parameter values', async () => {
      setWindowLocation('?tokenA=');
      createWrapper();
      await nextTick();

      expect(getLastEmittedFilters()).toEqual({});
      expect(findFilteredSearch().props('value')).toEqual([]);
    });

    it('emits url-params-changed on initialization with valid tokens', () => {
      setWindowLocation('?tokenA=5,10');
      createWrapper();

      expect(wrapper.emitted('url-params-changed')).toHaveLength(1);
    });
  });

  describe('token transform functions', () => {
    describe('transformFilters', () => {
      it('uses token transformFilters when available', async () => {
        createWrapper({ tokens: [TEST_TOKEN_WITH_TRANSFORMS] });

        await updateValueAndEmit('token-complete', ['tokenWithTransforms', ['a', 'b']]);

        expect(getLastEmittedFilters()).toEqual({
          transformedKey: ['transformed_a', 'transformed_b'],
        });
      });

      it('passes operator to token transformFilters', async () => {
        createWrapper({ tokens: [TEST_TOKEN_WITH_TRANSFORMS] });

        await updateValueAndEmit('token-complete', ['tokenWithTransforms', ['a'], '!=']);

        expect(getLastEmittedFilters()).toEqual({
          transformedKey: ['not_transformed_a'],
        });
      });

      it('passes an empty array to token transforms when data is null (mid-edit)', async () => {
        createWrapper({ tokens: [TEST_TOKEN_WITH_TRANSFORMS] });

        await updateValueAndEmit('token-destroy', ['tokenWithTransforms', null]);

        expect(getLastEmittedFilters()).toEqual({ transformedKey: [] });
        expect(getLastEmittedUrlParams()).toMatchObject({ tokenWithTransforms: undefined });
      });

      it('passes accumulating filters to token transformFilters', async () => {
        createWrapper({
          tokens: [TEST_TOKEN_A_DEFINITION, TEST_TOKEN_WITH_TRANSFORMS],
        });

        await updateValueAndEmit(
          'token-complete',
          ['tokenA', ['5']],
          ['tokenWithTransforms', ['a']],
        );

        expect(getLastEmittedFilters()).toEqual({
          tokenA: ['5'],
          transformedKey: ['transformed_a'],
        });
      });

      it('falls back to default behavior when transformFilters is not defined', async () => {
        createWrapper();

        await updateValueAndEmit('token-complete', ['tokenA', ['5', '10']]);

        expect(getLastEmittedFilters()).toEqual({ tokenA: ['5', '10'] });
      });
    });

    describe('transformQueryParams', () => {
      it('uses token transformQueryParams when available', async () => {
        createWrapper({ tokens: [TEST_TOKEN_WITH_TRANSFORMS] });

        await updateValueAndEmit('token-complete', ['tokenWithTransforms', ['a', 'b']]);

        expect(getLastEmittedUrlParams()).toMatchObject({
          tokenWithTransforms: 'param_a|param_b',
        });
      });

      it('forwards the token definition to transformQueryParams', async () => {
        const transformQueryParams = jest.fn().mockReturnValue('');
        const tokenDef = {
          ...TEST_TOKEN_WITH_TRANSFORMS,
          token: { transformQueryParams },
        };
        createWrapper({ tokens: [tokenDef] });

        await updateValueAndEmit('token-complete', ['tokenWithTransforms', ['a']]);

        expect(transformQueryParams).toHaveBeenCalledWith(['a'], tokenDef);
      });

      it('falls back to comma-separated values when transformQueryParams is not defined', async () => {
        createWrapper();

        await updateValueAndEmit('token-complete', ['tokenA', ['5', '10']]);

        expect(getLastEmittedUrlParams()).toMatchObject({
          tokenA: '5,10',
        });
      });
    });

    describe('defaultValues', () => {
      it('uses default values when no URL params exist for the token', () => {
        createWrapper({ tokens: [TEST_TOKEN_WITH_DEFAULTS] });

        expect(findFilteredSearch().props('value')).toEqual([
          {
            type: 'tokenWithDefaults',
            value: {
              data: ['default1', 'default2'],
              operator: '||',
            },
          },
        ]);
      });

      it('emits default values in filters-changed on mount', () => {
        createWrapper({ tokens: [TEST_TOKEN_WITH_DEFAULTS] });

        expect(getLastEmittedFilters()).toEqual({
          tokenWithDefaults: ['default1', 'default2'],
        });
      });

      it('emits undefined for default values in url-params-changed', () => {
        createWrapper({ tokens: [TEST_TOKEN_WITH_DEFAULTS] });

        expect(getLastEmittedUrlParams()).toMatchObject({
          tokenWithDefaults: undefined,
        });
      });

      it('prefers URL params over default values', () => {
        setWindowLocation('?tokenWithDefaults=custom1');
        createWrapper({ tokens: [TEST_TOKEN_WITH_DEFAULTS] });

        expect(findFilteredSearch().props('value')).toEqual([
          {
            type: 'tokenWithDefaults',
            value: {
              data: ['custom1'],
              operator: '||',
            },
          },
        ]);
      });

      it('returns empty array when token has no defaultValues function', () => {
        createWrapper();

        expect(findFilteredSearch().props('value')).toEqual([]);
      });
    });

    describe('context passing', () => {
      const TEST_TOKEN_WITH_CONTEXT_DEFAULTS = {
        type: 'tokenWithContextDefaults',
        title: 'Token With Context Defaults',
        multiSelect: true,
        unique: true,
        token: {
          defaultValues: (context) => (context?.defaultBranchContext ? ['branch_default'] : []),
        },
        operators: OPERATORS_OR,
      };

      it('passes context to defaultValues', () => {
        createWrapper({
          tokens: [TEST_TOKEN_WITH_CONTEXT_DEFAULTS],
          provide: { defaultBranchContext: { id: '1', name: 'main' } },
        });

        expect(findFilteredSearch().props('value')).toEqual([
          {
            type: 'tokenWithContextDefaults',
            value: { data: ['branch_default'], operator: '||' },
          },
        ]);
      });

      it('passes context spread into transformFilters options', async () => {
        createWrapper({
          tokens: [TEST_TOKEN_WITH_TRANSFORMS],
          provide: { dashboardType: 'group' },
        });

        await updateValueAndEmit('token-complete', ['tokenWithTransforms', ['a']]);

        expect(getLastEmittedFilters()).toEqual({
          transformedKey: ['transformed_a'],
          dashboardType: 'group',
        });
      });

      it('passes the token type to transformFilters', async () => {
        const TEST_TOKEN_WITH_TYPE_TRANSFORM = {
          ...TEST_TOKEN_A_DEFINITION,
          type: 'tokenWithTypeTransform',
          token: {
            transformFilters: (data, { type }) => ({ [`${type}Key`]: data }),
          },
        };
        createWrapper({ tokens: [TEST_TOKEN_WITH_TYPE_TRANSFORM] });

        await updateValueAndEmit('token-complete', ['tokenWithTypeTransform', ['a']]);

        expect(getLastEmittedFilters()).toEqual({ tokenWithTypeTransformKey: ['a'] });
      });

      it('passes the token definition as config to defaultValues', () => {
        const TEST_TOKEN_WITH_CONFIG_DEFAULT = {
          type: 'tokenWithConfigDefault',
          title: 'Token With Config Default',
          multiSelect: true,
          unique: true,
          defaultValue: ['from_config'],
          token: {
            defaultValues: ({ config } = {}) => config?.defaultValue ?? [],
          },
          operators: OPERATORS_OR,
        };

        createWrapper({ tokens: [TEST_TOKEN_WITH_CONFIG_DEFAULT] });

        expect(findFilteredSearch().props('value')).toEqual([
          {
            type: 'tokenWithConfigDefault',
            value: { data: ['from_config'], operator: '||' },
          },
        ]);
      });
    });

    describe('parseQueryParams', () => {
      it('uses token parseQueryParams when available', () => {
        setWindowLocation('?tokenWithTransforms=param_a,param_b');
        createWrapper({ tokens: [TEST_TOKEN_WITH_TRANSFORMS] });

        expect(findFilteredSearch().props('value')).toEqual([
          {
            type: 'tokenWithTransforms',
            value: {
              data: ['a', 'b'],
              operator: '||',
            },
          },
        ]);
      });

      it('forwards the token definition to parseQueryParams', () => {
        const parseQueryParams = jest.fn().mockReturnValue(['x']);
        const tokenDef = {
          ...TEST_TOKEN_WITH_TRANSFORMS,
          token: { parseQueryParams },
        };
        setWindowLocation('?tokenWithTransforms=param_a');
        createWrapper({ tokens: [tokenDef] });

        expect(parseQueryParams).toHaveBeenCalledWith(['param_a'], tokenDef);
      });

      it('falls back to raw values when parseQueryParams is not defined', () => {
        setWindowLocation('?tokenA=5,10');
        createWrapper();

        expect(findFilteredSearch().props('value')).toEqual([
          {
            type: 'tokenA',
            value: {
              data: ['5', '10'],
              operator: '||',
            },
          },
        ]);
      });
    });
  });

  describe('url-params-changed event', () => {
    beforeEach(createWrapper);

    it('emits params for added filter', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5', '10']]);

      expect(getLastEmittedUrlParams()).toMatchObject({
        tokenA: '5,10',
      });
    });

    it('emits params for multiple tokens', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5']], ['tokenB', ['15', '20']]);

      expect(getLastEmittedUrlParams()).toMatchObject({
        tokenA: '5',
        tokenB: '15,20',
      });
    });

    it('emits negated token values with not[type] key', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5', '10'], '!=']);

      expect(getLastEmittedUrlParams()).toMatchObject({
        tokenA: undefined,
        'not[tokenA]': '5,10',
      });
    });

    it('sets removed token param to undefined on destroy', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5']], ['tokenB', ['15']]);
      await updateValueAndEmit('token-destroy', ['tokenB', ['15']]);

      expect(getLastEmittedUrlParams()).toMatchObject({
        tokenA: undefined,
        tokenB: '15',
      });
    });

    it('sets all filter params to undefined on clear', async () => {
      await updateValueAndEmit('token-complete', ['tokenA', ['5']], ['tokenB', ['15']]);
      await updateValueAndEmit('clear', []);

      expect(getLastEmittedUrlParams()).toMatchObject({
        tokenA: undefined,
        tokenB: undefined,
      });
    });

    it('emits url-params-changed on mount', () => {
      expect(wrapper.emitted('url-params-changed')).toHaveLength(1);
    });
  });

  // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168
  describe('appliedTrackedRefs', () => {
    const tokensWithMalware = [
      TEST_MALWARE_TOKEN_DEFINITION,
      TEST_TOKEN_A_DEFINITION,
      TEST_TRACKED_REF_TOKEN_DEFINITION,
    ];

    const findTokenByType = (type) =>
      findFilteredSearch()
        .props('availableTokens')
        .find((token) => token.type === type);

    const getAppliedTrackedRefs = () => findTokenByType('malware').appliedTrackedRefs;

    it('is passed only to the default-branch-only tokens', () => {
      createWrapper({ tokens: [...tokensWithMalware, TEST_SECURITY_BOUNDARY_TOKEN_DEFINITION] });

      expect(getAppliedTrackedRefs()).toEqual([]);
      expect(findTokenByType('securityBoundary').appliedTrackedRefs).toEqual([]);
      expect(findTokenByType('tokenA')).not.toHaveProperty('appliedTrackedRefs');
      expect(findTokenByType('tokenA')).toMatchObject(TEST_TOKEN_A_DEFINITION);
    });

    it('passes the selected refs', async () => {
      createWrapper({ tokens: tokensWithMalware });

      await updateValueAndEmit('token-complete', ['trackedRefIds', [TEST_REF]]);

      expect(getAppliedTrackedRefs()).toEqual([TEST_REF]);
    });

    it('passes ALL when every tracked ref is selected', async () => {
      createWrapper({ tokens: tokensWithMalware });

      await updateValueAndEmit('token-complete', ['trackedRefIds', [ALL_ID]]);

      expect(getAppliedTrackedRefs()).toEqual([ALL_ID]);
    });

    // Tokens are created with this value, so it has to be right before the first render.
    it('is populated on the first render when the filter comes from the url', () => {
      setWindowLocation('?trackedRefIds=develop');
      createWrapper({ tokens: tokensWithMalware });

      expect(getAppliedTrackedRefs()).toEqual([TEST_REF]);
    });

    it('clears the refs when the ref token is destroyed', async () => {
      createWrapper({ tokens: tokensWithMalware });

      await updateValueAndEmit('token-complete', ['trackedRefIds', [TEST_REF]]);
      await updateValueAndEmit('token-destroy', ['tokenA', ['15']]);

      expect(getAppliedTrackedRefs()).toEqual([]);
    });
  });

  // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168
  describe('a malware filter the applied tracked refs put out of scope', () => {
    const tokensWithMalware = [
      TEST_MALWARE_TOKEN_DEFINITION,
      TEST_TOKEN_A_DEFINITION,
      TEST_TRACKED_REF_TOKEN_DEFINITION,
    ];

    const applyMalwareAndRef = () =>
      updateValueAndEmit('token-complete', ['malware', ['true']], ['trackedRefIds', [TEST_REF]]);

    describe('when the applied ref is the default branch', () => {
      beforeEach(async () => {
        createWrapper({ tokens: tokensWithMalware, provide: { defaultBranchContext: TEST_REF } });

        await applyMalwareAndRef();
      });

      it('emits the malware filter', () => {
        expect(getLastEmittedFilters()).toEqual({
          malware: ['true'],
          trackedRefIds: [TEST_REF],
        });
      });

      it('keeps the malware url parameter', () => {
        expect(getLastEmittedUrlParams()).toMatchObject({ malware: 'true' });
      });
    });

    describe('when the same update applies a non-default ref', () => {
      beforeEach(async () => {
        createWrapper({ tokens: tokensWithMalware });

        await applyMalwareAndRef();
      });

      // The token drops itself a pass later, so the filter must already be gone from this one.
      it('emits no malware filter in any pass', () => {
        expect(wrapper.emitted('filters-changed')).toEqual([[{}], [{ trackedRefIds: [TEST_REF] }]]);
      });

      it('clears the malware url parameter', () => {
        expect(getLastEmittedUrlParams()).toMatchObject({ malware: undefined });
      });
    });

    describe('when the url already pairs malware with a non-default ref', () => {
      beforeEach(() => {
        setWindowLocation('?malware=true&trackedRefIds=develop');
        createWrapper({ tokens: tokensWithMalware });
      });

      it('emits no malware filter in any pass', () => {
        expect(wrapper.emitted('filters-changed')).toEqual([[{ trackedRefIds: [TEST_REF] }]]);
      });

      it('clears the malware url parameter', () => {
        expect(getLastEmittedUrlParams()).toMatchObject({ malware: undefined });
      });
    });
  });

  // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168
  describe('several default-branch-only filters the applied tracked refs put out of scope', () => {
    const tokens = [
      TEST_MALWARE_TOKEN_DEFINITION,
      TEST_SECURITY_BOUNDARY_TOKEN_DEFINITION,
      TEST_AUTHENTICATION_TOKEN_DEFINITION,
      TEST_TOKEN_A_DEFINITION,
      TEST_TRACKED_REF_TOKEN_DEFINITION,
    ];
    const remainingValue = [
      { type: 'tokenA', value: { data: ['5'], operator: '||' } },
      { type: 'trackedRefIds', value: { data: [TEST_REF], operator: '||' } },
    ];

    describe('when the url pairs them with a non-default ref', () => {
      beforeEach(() => {
        setWindowLocation(
          '?malware=true&securityBoundary=NETWORK_ACCESS&authentication=REQUIRED&tokenA=5&trackedRefIds=develop',
        );
        createWrapper({ tokens });
      });

      it('drops them all from the value and keeps the rest', () => {
        expect(findFilteredSearch().props('value')).toEqual(remainingValue);
      });

      it('emits the remaining filters once', () => {
        expect(wrapper.emitted('filters-changed')).toEqual([
          [{ tokenA: ['5'], trackedRefIds: [TEST_REF] }],
        ]);
      });

      it('clears their url parameters', () => {
        expect(getLastEmittedUrlParams()).toMatchObject({
          malware: undefined,
          securityBoundary: undefined,
          authentication: undefined,
          tokenA: '5',
        });
      });
    });

    describe('when a non-default ref is applied after them', () => {
      beforeEach(async () => {
        setWindowLocation(
          '?malware=true&securityBoundary=NETWORK_ACCESS&authentication=REQUIRED&tokenA=5',
        );
        createWrapper({ tokens });

        await updateValueAndEmit(
          'token-complete',
          ['malware', ['true']],
          ['securityBoundary', ['NETWORK_ACCESS']],
          ['authentication', ['REQUIRED']],
          ['tokenA', ['5']],
          ['trackedRefIds', [TEST_REF]],
        );
      });

      it('drops them all from the value and keeps the rest', () => {
        expect(findFilteredSearch().props('value')).toEqual(remainingValue);
      });

      it('emits the remaining filters', () => {
        expect(getLastEmittedFilters()).toEqual({ tokenA: ['5'], trackedRefIds: [TEST_REF] });
      });
    });

    it('keeps them when the applied ref is the default branch', async () => {
      createWrapper({ tokens, provide: { defaultBranchContext: TEST_REF } });

      await updateValueAndEmit(
        'token-complete',
        ['securityBoundary', ['NETWORK_ACCESS']],
        ['authentication', ['REQUIRED']],
        ['trackedRefIds', [TEST_REF]],
      );

      expect(getLastEmittedFilters()).toEqual({
        securityBoundary: ['NETWORK_ACCESS'],
        authentication: ['REQUIRED'],
        trackedRefIds: [TEST_REF],
      });
    });
  });

  // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168: GlFilteredSearch
  // destroys tokens by index, so this needs the real filter bar.
  describe('default-branch-only filters going out of scope in the rendered filter bar', () => {
    const DEFAULT_REF = { id: 'gid://gitlab/Security::ProjectTrackedContext/1', name: 'main' };

    const TokenStandIn = {
      name: 'TokenStandIn',
      inheritAttrs: false,
      props: ['config', 'value', 'active'],
      render(h) {
        return h(GlFilteredSearchToken, {
          props: { ...this.$props, ...this.$attrs, multiSelectValues: this.value.data || [] },
          on: this.$listeners,
        });
      },
    };
    // Stands in for the tracked ref token, which needs Apollo.
    const TrackedRefTokenStandIn = {
      ...TokenStandIn,
      name: 'TrackedRefTokenStandIn',
      defaultValues: () => [DEFAULT_REF],
      parseQueryParams: () => [TEST_REF],
    };
    const standInDefinition = (type, defaultBranchOnly) => ({
      ...TEST_TOKEN_A_DEFINITION,
      type,
      title: type,
      defaultBranchOnly,
      token: TokenStandIn,
    });
    const tokens = [
      standInDefinition('neighbour', false),
      MALWARE_TOKEN_DEFINITION,
      standInDefinition('defaultBranchOnlyA', true),
      standInDefinition('defaultBranchOnlyB', true),
      { ...TEST_TRACKED_REF_TOKEN_DEFINITION, token: TrackedRefTokenStandIn },
    ];
    const appliedFilters = 'neighbour=1&malware=true&defaultBranchOnlyA=2&defaultBranchOnlyB=3';

    const mountWithUrl = async (search) => {
      setWindowLocation(search);
      wrapper = mountExtended(FilteredSearch, {
        propsData: { tokens },
        provide: { defaultBranchContext: DEFAULT_REF, dashboardType: 'project' },
      });
      await waitForPromises();
    };
    const findRenderedTokenTypes = () =>
      wrapper
        .findAllComponents(GlFilteredSearchToken)
        .wrappers.map((token) => token.props('config').type);

    const expectOnlyTheNeighbourAndTheRefToRemain = () => {
      expect(findRenderedTokenTypes()).toEqual(['neighbour', 'trackedRefIds']);
      expect(getLastEmittedFilters()).toEqual({
        neighbour: ['1'],
        trackedRefIds: [TEST_REF],
      });
      expect(wrapper.findByTestId('filtered-search-term-input').exists()).toBe(true);
    };

    it('keeps the tracked ref and the neighbour when the url applies a non-default ref', async () => {
      await mountWithUrl(`?${appliedFilters}&trackedRefIds=develop`);

      expectOnlyTheNeighbourAndTheRefToRemain();
    });

    it('keeps the tracked ref and the neighbour when a non-default ref is applied afterwards', async () => {
      await mountWithUrl(`?${appliedFilters}`);
      const trackedRefToken = wrapper.findComponent(TrackedRefTokenStandIn);

      trackedRefToken.vm.$emit('activate');
      await nextTick();
      trackedRefToken.vm.$emit('input', { data: [TEST_REF], operator: '||' });
      await nextTick();
      trackedRefToken.vm.$emit('complete');
      await waitForPromises();

      expectOnlyTheNeighbourAndTheRefToRemain();
    });
  });

  describe('when the tokens change', () => {
    const TERM = { type: 'filtered-search-term', value: { data: 'text' } };

    beforeEach(() => {
      setWindowLocation('?tokenA=a1&tokenB=b1');
      createWrapper();
    });

    describe('and a token in the value loses its definition', () => {
      beforeEach(async () => {
        findFilteredSearch().vm.$emit('input', [...findFilteredSearch().props('value'), TERM]);
        await wrapper.setProps({ tokens: [TEST_TOKEN_A_DEFINITION] });
      });

      it('drops that token from the value and keeps the rest', () => {
        expect(findFilteredSearch().props('value')).toEqual([
          { type: 'tokenA', value: { data: ['a1'], operator: '||' } },
          TERM,
        ]);
      });

      it('emits the filters without it', () => {
        expect(wrapper.emitted('filters-changed').at(-1)).toEqual([{ tokenA: ['a1'] }]);
      });

      it('clears its URL params', () => {
        expect(getLastEmittedUrlParams()).toHaveProperty('tokenB', undefined);
        expect(getLastEmittedUrlParams()).toHaveProperty(['not[tokenB]'], undefined);
      });
    });

    it('does not emit again when every token in the value keeps its definition', async () => {
      await wrapper.setProps({ tokens: [TEST_TOKEN_A_DEFINITION, TEST_TOKEN_B_DEFINITION] });

      expect(wrapper.emitted('filters-changed')).toHaveLength(1);
    });
  });
});
