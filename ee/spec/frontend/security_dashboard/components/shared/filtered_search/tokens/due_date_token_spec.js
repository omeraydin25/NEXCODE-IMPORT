import { GlDropdownDivider, GlFilteredSearchToken } from '@gitlab/ui';
import { nextTick } from 'vue';
import DueDateToken from 'ee/security_dashboard/components/shared/filtered_search/tokens/due_date_token.vue';
import SearchSuggestion from 'ee/security_dashboard/components/shared/filtered_search/components/search_suggestion.vue';
import { OPERATORS_IS } from '~/vue_shared/components/filtered_search_bar/constants';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { useFakeDate } from 'helpers/fake_date';

describe('DueDateToken', () => {
  let wrapper;

  const mockConfig = {
    title: 'Due date',
    multiSelect: false,
    unique: true,
    operators: OPERATORS_IS,
  };

  const createWrapper = ({ value = { data: ['overdue'], operator: '=' }, active = false } = {}) => {
    wrapper = shallowMountExtended(DueDateToken, {
      propsData: {
        config: mockConfig,
        value,
        active,
      },
      stubs: {
        SearchSuggestion,
      },
    });
  };

  const findFilteredSearchToken = () => wrapper.findComponent(GlFilteredSearchToken);
  const findPlaceholder = () => wrapper.findByTestId('due-date-token-placeholder');
  const findSuggestionTexts = () =>
    wrapper.findAllComponents(SearchSuggestion).wrappers.map((c) => c.text());
  const isOptionChecked = (v) =>
    wrapper.findComponentByTestId(`due-date-suggestion-${v}`).props('selected') === true;

  const clickDropdownItem = async (...ids) => {
    await Promise.all(
      ids.map((id) => {
        findFilteredSearchToken().vm.$emit('select', id);
        return nextTick();
      }),
    );

    findFilteredSearchToken().vm.$emit('complete');
    await nextTick();
  };

  describe('default view', () => {
    beforeEach(() => {
      createWrapper();
    });

    it('passes the correct token value', () => {
      expect(findFilteredSearchToken().props('value')).toEqual({
        data: 'overdue',
        operator: '=',
      });
    });

    it('shows the selected option text', () => {
      expect(findPlaceholder().text()).toBe('Overdue');
    });

    it('shows the placeholder when no value is selected', () => {
      createWrapper({ value: { data: [], operator: '=' } });

      expect(findPlaceholder().text()).toBe('Due date');
    });

    it('sets token data to null when active', () => {
      createWrapper({ active: true });

      expect(findFilteredSearchToken().props('value').data).toBeNull();
    });

    it('shows the options in order', () => {
      expect(findSuggestionTexts()).toEqual([
        'None',
        'Any',
        'Overdue',
        'Due today',
        'Due within a week',
        'Due within 2 weeks',
        'Due within a month',
        'Due in more than a month',
      ]);
    });

    it('separates the wildcard options from the date ranges', () => {
      expect(wrapper.findComponent(GlDropdownDivider).exists()).toBe(true);
    });
  });

  describe('item selection', () => {
    beforeEach(() => {
      createWrapper();
    });

    it('only keeps the last selected option', async () => {
      await clickDropdownItem('none', 'week');

      expect(isOptionChecked('overdue')).toBe(false);
      expect(isOptionChecked('none')).toBe(false);
      expect(isOptionChecked('week')).toBe(true);
      expect(findPlaceholder().text()).toBe('Due within a week');
    });
  });

  describe('transformFilters', () => {
    useFakeDate(2026, 9, 30); // 2026-10-30 (month is zero-based)

    it.each`
      value                | expected
      ${'none'}            | ${{ dueDateWildcard: 'NONE' }}
      ${'any'}             | ${{ dueDateWildcard: 'ANY' }}
      ${'overdue'}         | ${{ dueDateBefore: '2026-10-29' }}
      ${'today'}           | ${{ dueDateAfter: '2026-10-30', dueDateBefore: '2026-10-30' }}
      ${'week'}            | ${{ dueDateAfter: '2026-10-30', dueDateBefore: '2026-11-06' }}
      ${'two_weeks'}       | ${{ dueDateAfter: '2026-10-30', dueDateBefore: '2026-11-13' }}
      ${'month'}           | ${{ dueDateAfter: '2026-10-30', dueDateBefore: '2026-11-30' }}
      ${'more_than_month'} | ${{ dueDateAfter: '2026-12-01' }}
    `('maps "$value" to $expected', ({ value, expected }) => {
      expect(DueDateToken.transformFilters([value])).toEqual(expected);
    });

    it('accepts a single value that is not wrapped in an array', () => {
      expect(DueDateToken.transformFilters('none')).toEqual({ dueDateWildcard: 'NONE' });
    });

    it.each([[[]], [['invalid']], [undefined]])('omits every variable for %p', (value) => {
      expect(DueDateToken.transformFilters(value)).toEqual({});
    });
  });

  describe('query params', () => {
    it.each(['none', 'any', 'overdue', 'today', 'week', 'two_weeks', 'month', 'more_than_month'])(
      'round-trips "%s" through the URL',
      (value) => {
        const param = DueDateToken.transformQueryParams([value]);

        expect(param).toBe(value);
        expect(DueDateToken.parseQueryParams([param])).toEqual([value]);
      },
    );

    it('ignores an unknown URL value', () => {
      expect(DueDateToken.parseQueryParams(['tomorrow'])).toBeUndefined();
    });
  });
});
