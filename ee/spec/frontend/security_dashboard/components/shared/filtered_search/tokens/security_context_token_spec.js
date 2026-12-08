import { GlFilteredSearchToken } from '@gitlab/ui';
import { nextTick } from 'vue';
import SecurityContextToken from 'ee/security_dashboard/components/shared/filtered_search/tokens/security_context_token.vue';
import SearchSuggestion from 'ee/security_dashboard/components/shared/filtered_search/components/search_suggestion.vue';
import {
  SECURITY_BOUNDARY_TOKEN_DEFINITION,
  AUTHENTICATION_TOKEN_DEFINITION,
  AUTHORIZATION_TOKEN_DEFINITION,
  SENSITIVE_DATA_TOKEN_DEFINITION,
} from 'ee/security_dashboard/components/shared/filtered_search/tokens/constants';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';

describe('SecurityContextToken', () => {
  let wrapper;

  const DEFAULT_REF = { id: 'gid://gitlab/Security::ProjectTrackedContext/1', name: 'main' };
  const OTHER_REF = { id: 'gid://gitlab/Security::ProjectTrackedContext/2', name: 'develop' };

  const createWrapper = ({
    value = { data: ['NETWORK_ACCESS'], operator: '||' },
    active = false,
    defaultBranchContext = DEFAULT_REF,
    config = SECURITY_BOUNDARY_TOKEN_DEFINITION,
    mountFn = shallowMountExtended,
  } = {}) => {
    wrapper = mountFn(SecurityContextToken, {
      propsData: {
        config,
        value,
        active,
      },
      provide: {
        defaultBranchContext,
        portalName: 'fake target',
        alignSuggestions: jest.fn(),
        termsAsTokens: () => false,
      },
      stubs: {
        SearchSuggestion,
      },
    });
  };

  const findFilteredSearchToken = () => wrapper.findComponent(GlFilteredSearchToken);
  const findPlaceholder = () => wrapper.findByTestId('security-context-token-placeholder');
  const findBlockedMessage = () => wrapper.findByTestId('security-context-blocked-by-ref');
  const findSuggestions = () => wrapper.findAllComponents(SearchSuggestion);
  const findSuggestion = (value) => wrapper.findComponentByTestId(`suggestion-${value}`);
  const isOptionChecked = (value) => findSuggestion(value).props('selected') === true;

  const clickDropdownItem = async (...values) => {
    await Promise.all(
      values.map((value) => {
        findFilteredSearchToken().vm.$emit('select', value);
        return nextTick();
      }),
    );
  };

  describe.each([
    {
      definition: SECURITY_BOUNDARY_TOKEN_DEFINITION,
      title: 'Security boundary',
      options: [
        ['NETWORK_ACCESS', 'Network access'],
        ['USER_INPUT', 'User input'],
        ['PARTNER_BOUNDARY', 'Partner boundary'],
        ['TRUSTED_SERVICE', 'Trusted service'],
        ['INTERNAL_ONLY', 'Internal only'],
        ['ISOLATED', 'Isolated'],
        ['UNKNOWN', 'Unknown'],
      ],
    },
    {
      definition: AUTHENTICATION_TOKEN_DEFINITION,
      title: 'Authentication',
      options: [
        ['REQUIRED', 'Yes'],
        ['NOT_REQUIRED', 'No'],
        ['UNKNOWN', 'Unknown'],
      ],
    },
    {
      definition: AUTHORIZATION_TOKEN_DEFINITION,
      title: 'Authorization',
      options: [
        ['ELEVATED', 'Elevated'],
        ['STANDARD', 'Standard'],
        ['UNKNOWN', 'Unknown'],
      ],
    },
    {
      definition: SENSITIVE_DATA_TOKEN_DEFINITION,
      title: 'Sensitive data',
      options: [
        ['SENSITIVE', 'Yes'],
        ['NOT_SENSITIVE', 'No'],
        ['UNKNOWN', 'Unknown'],
      ],
    },
  ])('with the $title token definition', ({ definition, title, options }) => {
    beforeEach(() => {
      createWrapper({ config: definition, value: { data: [], operator: '||' } });
    });

    it('shows the options', () => {
      expect(
        findSuggestions().wrappers.map((suggestion) => [
          suggestion.props('value'),
          suggestion.text(),
        ]),
      ).toEqual(options);
    });

    it('explains the Unknown option only', () => {
      const optionsWithTooltip = findSuggestions().wrappers.filter((suggestion) =>
        suggestion.props('tooltipText'),
      );

      expect(optionsWithTooltip).toHaveLength(1);
      expect(findSuggestion('UNKNOWN').props('tooltipText')).toBe(
        'Vulnerabilities with no value, or an unrecognized value, for this field.',
      );
    });

    it('shows the token title when no value is selected', () => {
      expect(findPlaceholder().text()).toBe(title);
    });
  });

  describe('default view', () => {
    it('passes the selected values to the token', () => {
      createWrapper({ value: { data: ['NETWORK_ACCESS', 'UNKNOWN'], operator: '||' } });

      expect(findFilteredSearchToken().props('multiSelectValues')).toEqual([
        'NETWORK_ACCESS',
        'UNKNOWN',
      ]);
    });

    it.each`
      data                                         | expectedText
      ${['NETWORK_ACCESS']}                        | ${'Network access'}
      ${['NETWORK_ACCESS', 'UNKNOWN']}             | ${'Network access, Unknown'}
      ${['NETWORK_ACCESS', 'ISOLATED', 'UNKNOWN']} | ${'Network access, Isolated +1 more'}
    `('shows "$expectedText" when $data is selected', ({ data, expectedText }) => {
      createWrapper({ value: { data, operator: '||' } });

      expect(findPlaceholder().text()).toBe(expectedText);
    });

    // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168: pages that offer a
    // tracked ref filter pass the default-branch caveat as the token title.
    it('takes the placeholder from the title the page gave it', () => {
      createWrapper({
        value: { data: [], operator: '||' },
        config: {
          ...SECURITY_BOUNDARY_TOKEN_DEFINITION,
          title: 'Security boundary (default branch only)',
        },
      });

      expect(findPlaceholder().text()).toBe('Security boundary (default branch only)');
    });
  });

  describe('item selection', () => {
    it('allows multiple selection', async () => {
      createWrapper();

      await clickDropdownItem('USER_INPUT', 'UNKNOWN');

      expect(isOptionChecked('NETWORK_ACCESS')).toBe(true);
      expect(isOptionChecked('USER_INPUT')).toBe(true);
      expect(isOptionChecked('UNKNOWN')).toBe(true);
      expect(isOptionChecked('ISOLATED')).toBe(false);
      expect(findFilteredSearchToken().props('multiSelectValues')).toEqual([
        'NETWORK_ACCESS',
        'USER_INPUT',
        'UNKNOWN',
      ]);
    });

    it('deselects a selected item', async () => {
      createWrapper();

      await clickDropdownItem('NETWORK_ACCESS');

      expect(isOptionChecked('NETWORK_ACCESS')).toBe(false);
      expect(findFilteredSearchToken().props('multiSelectValues')).toEqual([]);
    });

    it('shows the selected options in the token', async () => {
      createWrapper({ mountFn: mountExtended });

      await clickDropdownItem('UNKNOWN');

      expect(wrapper.findAllByTestId('filtered-search-token-segment').at(2).text()).toBe(
        'Network access, Unknown',
      );
    });

    it('does not change the value it was given', async () => {
      const data = ['NETWORK_ACCESS'];
      createWrapper({ value: { data, operator: '||' } });

      await clickDropdownItem('USER_INPUT');

      expect(data).toEqual(['NETWORK_ACCESS']);
    });
  });

  // Temporary guard, removed with https://gitlab.com/gitlab-org/gitlab/-/issues/612168
  describe('when the applied ref filter puts the security context out of scope', () => {
    const configWith = (appliedTrackedRefs) => ({
      ...SECURITY_BOUNDARY_TOKEN_DEFINITION,
      appliedTrackedRefs,
    });

    describe.each`
      name                      | appliedTrackedRefs
      ${'no refs supplied'}     | ${undefined}
      ${'no refs selected'}     | ${[]}
      ${'only the default ref'} | ${[DEFAULT_REF]}
    `('with $name', ({ appliedTrackedRefs }) => {
      beforeEach(() => {
        createWrapper({ config: configWith(appliedTrackedRefs) });
      });

      it('stays usable', () => {
        expect(findBlockedMessage().exists()).toBe(false);
        expect(findSuggestions()).toHaveLength(7);
      });
    });

    describe.each`
      name                             | appliedTrackedRefs          | defaultBranchContext
      ${'a non-default ref'}           | ${[OTHER_REF]}              | ${DEFAULT_REF}
      ${'the default plus one'}        | ${[DEFAULT_REF, OTHER_REF]} | ${DEFAULT_REF}
      ${'all tracked refs'}            | ${['ALL']}                  | ${DEFAULT_REF}
      ${'no ref known as the default'} | ${[OTHER_REF]}              | ${null}
    `('with $name', ({ appliedTrackedRefs, defaultBranchContext }) => {
      beforeEach(() => {
        createWrapper({ config: configWith(appliedTrackedRefs), defaultBranchContext });
      });

      it('explains how to unblock', () => {
        expect(findBlockedMessage().text()).toBe(
          'To use this filter, remove the filter for other tracked refs',
        );
        expect(findSuggestions()).toHaveLength(0);
      });
    });

    // The filter bar drops out-of-scope values; a token destroying itself can remove a neighbour.
    it('does not destroy itself when an applied value goes out of scope', async () => {
      createWrapper();
      await wrapper.setProps({ config: configWith([OTHER_REF]) });

      expect(wrapper.emitted('destroy')).toBeUndefined();
    });
  });

  describe('transformFilters', () => {
    it.each`
      definition                            | values                     | expected
      ${SECURITY_BOUNDARY_TOKEN_DEFINITION} | ${['NETWORK_ACCESS']}      | ${{ securityBoundary: ['NETWORK_ACCESS'] }}
      ${AUTHENTICATION_TOKEN_DEFINITION}    | ${['REQUIRED', 'UNKNOWN']} | ${{ authentication: ['REQUIRED', 'UNKNOWN'] }}
      ${AUTHORIZATION_TOKEN_DEFINITION}     | ${['ELEVATED']}            | ${{ authorization: ['ELEVATED'] }}
      ${SENSITIVE_DATA_TOKEN_DEFINITION}    | ${['NOT_SENSITIVE']}       | ${{ sensitiveData: ['NOT_SENSITIVE'] }}
    `('maps $values to $expected', ({ definition, values, expected }) => {
      expect(SecurityContextToken.transformFilters(values, { type: definition.type })).toEqual(
        expected,
      );
    });

    it('does not filter for an empty selection', () => {
      expect(
        SecurityContextToken.transformFilters([], {
          type: SECURITY_BOUNDARY_TOKEN_DEFINITION.type,
        }),
      ).toEqual({ securityBoundary: undefined });
    });
  });

  describe('parseQueryParams', () => {
    it('keeps the values the token offers', () => {
      expect(
        SecurityContextToken.parseQueryParams(
          ['NETWORK_ACCESS', 'UNKNOWN'],
          SECURITY_BOUNDARY_TOKEN_DEFINITION,
        ),
      ).toEqual(['NETWORK_ACCESS', 'UNKNOWN']);
    });

    it('drops repeated values', () => {
      expect(
        SecurityContextToken.parseQueryParams(
          ['UNKNOWN', 'NETWORK_ACCESS', 'UNKNOWN'],
          SECURITY_BOUNDARY_TOKEN_DEFINITION,
        ),
      ).toEqual(['NETWORK_ACCESS', 'UNKNOWN']);
    });

    it('drops the values the token does not offer', () => {
      expect(
        SecurityContextToken.parseQueryParams(
          ['REQUIRED', 'invalid', 'NETWORK_ACCESS'],
          AUTHENTICATION_TOKEN_DEFINITION,
        ),
      ).toEqual(['REQUIRED']);
    });
  });
});
