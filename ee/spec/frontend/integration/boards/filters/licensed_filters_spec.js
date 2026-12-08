import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import { waitForAssertion } from 'ee_jest/integration/helpers/test_helpers';
import {
  mountFilterBoard,
  waitForBacklog,
  expectBacklogToShow,
  openToken,
  pickSuggestion,
  pickIteration,
  suggestionTexts,
  groupedSuggestionTexts,
  submitSearch,
  typeSearchTerm,
} from './test_setup';
import { EPIC_ID, CURRENT_SPRINT_ID } from './handlers';
import { ALL_ISSUES, ISSUES } from './constants';

const NOT_IN_CURRENT_SPRINT = [
  ISSUES.AUTHORED,
  ISSUES.AT_RISK,
  ISSUES.OTHER_ITERATION,
  ISSUES.INCIDENT,
  ISSUES.TICKET,
];

const expectSuggestionCount = (count) =>
  waitForAssertion(() => {
    expect(suggestionTexts()).toHaveLength(count);
  });

const submitAndExpect = async (expected, filters) => {
  await submitSearch();

  await expectBacklogToShow(expected);
  expect(lastRequestVariables('BoardListsEE').filters).toEqual({ not: {}, ...filters });
};

describe.each(['project', 'group'])('Board filters - licensed filters (%s board)', (boardType) => {
  setupBeforeEach(() => {
    mountFilterBoard(boardType);

    return waitForBacklog(ALL_ISSUES);
  });

  describe('when filtering by epic', () => {
    beforeEach(() => openToken('Epic'));

    it('lists every epic option', () => expectSuggestionCount(3));

    it('shows only the issues in the epic', async () => {
      await pickSuggestion('Filter epic');

      await submitAndExpect([ISSUES.AUTHORED], { epicId: EPIC_ID });
    });
  });

  describe('when filtering by iteration', () => {
    it('lists every iteration option grouped by cadence', async () => {
      // Iteration dates move with the day the fixtures were recorded.
      const iterationDates = expect.stringMatching(/, \d{4}$/);

      await openToken('Iteration');

      await waitForAssertion(() => {
        expect(groupedSuggestionTexts()).toEqual([
          'None',
          'Any',
          'Current',
          'Header: Cadence 1',
          'Any',
          'Current',
          iterationDates,
          expect.stringMatching(/, \d{4} Current sprint$/),
          'Header: Cadence 2',
          'Any',
          'Current',
          iterationDates,
        ]);
      });
    });

    it('shows only the issues in an iteration', async () => {
      await openToken('Iteration');
      await pickIteration('Current sprint');

      await submitAndExpect([ISSUES.ASSIGNED], { iterationId: CURRENT_SPRINT_ID });
    });

    it('shows only the issues in the current iteration', async () => {
      await openToken('Iteration');
      await pickSuggestion('Current');

      await submitAndExpect([ISSUES.ASSIGNED], { iterationWildcardId: 'CURRENT' });
    });

    it('leaves out the issues in an iteration when negated', async () => {
      await openToken('Iteration', '!=');
      await pickIteration('Current sprint');

      await submitAndExpect(NOT_IN_CURRENT_SPRINT, { not: { iterationId: CURRENT_SPRINT_ID } });
    });

    it('leaves out the issues in the current iteration when negated', async () => {
      await openToken('Iteration', '!=');
      await pickSuggestion('Current');

      await submitAndExpect(NOT_IN_CURRENT_SPRINT, { not: { iterationWildcardId: 'CURRENT' } });
    });
  });

  describe('when filtering by weight', () => {
    beforeEach(() => openToken('Weight'));

    // None, Any, and 0 to 20.
    it('lists every weight option', () => expectSuggestionCount(23));

    it('shows only the issues with the weight', async () => {
      await pickSuggestion('2');

      await submitAndExpect([ISSUES.AUTHORED], { weight: '2' });
    });
  });

  describe('when filtering by health status', () => {
    it('lists every health status', async () => {
      await openToken('Health');

      await waitForAssertion(() => {
        expect(suggestionTexts()).toEqual([
          'None',
          'Any',
          'On track',
          'Needs attention',
          'At risk',
        ]);
      });
    });

    it('lists only real health statuses when negated', async () => {
      await openToken('Health', '!=');

      await waitForAssertion(() => {
        expect(suggestionTexts()).toEqual(['On track', 'Needs attention', 'At risk']);
      });
    });

    it('shows only the issues on track', async () => {
      await openToken('Health');
      await pickSuggestion('On track');

      await submitAndExpect([ISSUES.AUTHORED], { healthStatusFilter: 'onTrack' });
    });

    it('shows only the issues with a health status other than on track', async () => {
      await openToken('Health', '!=');
      await pickSuggestion('On track');
      await openToken('Health');
      await pickSuggestion('Any');

      await submitAndExpect([ISSUES.AT_RISK], {
        healthStatusFilter: 'ANY',
        not: { healthStatusFilter: 'onTrack' },
      });
    });

    it('shows only the issues with no health status', async () => {
      await openToken('Health');
      await pickSuggestion('None');

      await submitAndExpect(
        [ISSUES.ASSIGNED, ISSUES.OTHER_ITERATION, ISSUES.INCIDENT, ISSUES.TICKET],
        { healthStatusFilter: 'NONE' },
      );
    });
  });

  describe('when combining filters', () => {
    it('shows only the issues matching every token and the search text', async () => {
      await openToken('Health');
      await pickSuggestion('On track');
      await openToken('Weight');
      await pickSuggestion('2');
      await openToken('Epic');
      await pickSuggestion('Filter epic');
      await typeSearchTerm('Authored');

      await submitAndExpect([ISSUES.AUTHORED], {
        healthStatusFilter: 'onTrack',
        weight: '2',
        epicId: EPIC_ID,
        search: 'Authored',
      });
    });

    it('combines negated and wildcard tokens', async () => {
      await openToken('Health');
      await pickSuggestion('None');
      await openToken('Weight', '!=');
      await pickSuggestion('2');
      await openToken('Epic');
      await pickSuggestion('None');
      await openToken('Iteration');
      await pickIteration('Current sprint');
      await typeSearchTerm('Assigned');

      await submitAndExpect([ISSUES.ASSIGNED], {
        healthStatusFilter: 'NONE',
        not: { weight: '2' },
        epicWildcardId: 'NONE',
        iterationId: CURRENT_SPRINT_ID,
        search: 'Assigned',
      });
    });
  });
});

// A reload keeps the filters only through the URL the board writes on submit.
describe.each`
  search                                             | expected             | filters
  ${'?health_status=onTrack'}                        | ${[ISSUES.AUTHORED]} | ${{ healthStatusFilter: 'onTrack' }}
  ${'?not[health_status]=onTrack&health_status=Any'} | ${[ISSUES.AT_RISK]}  | ${{ healthStatusFilter: 'ANY', not: { healthStatusFilter: 'onTrack' } }}
`('Board filters - reloading with $search', ({ search, expected, filters }) => {
  setupBeforeEach(() => {
    mountFilterBoard('project', search);

    return waitForBacklog(expected);
  });

  it('keeps showing only the filtered issues', () => {
    expect(lastRequestVariables('BoardListsEE').filters).toEqual({ not: {}, ...filters });
  });
});
