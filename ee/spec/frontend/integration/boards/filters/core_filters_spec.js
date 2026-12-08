import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import { activateVariant } from 'ee_jest/integration/helpers/setup_utils';
import { waitForAssertion } from 'ee_jest/integration/helpers/test_helpers';
import {
  mountFilterBoard,
  waitForBacklog,
  expectBacklogToShow,
  openToken,
  pickSuggestion,
  suggestionTexts,
  submitSearch,
} from './test_setup';
import { ALL_ISSUES, CHILD_PROJECT_MEMBER, FILTER_USER, ISSUES } from './constants';

const LABEL_WITH_SPACE_SEARCH = '?label_name[]=Two%20words';

const expectSuggestions = (expected) =>
  waitForAssertion(() => {
    expect(suggestionTexts()).toEqual(expected);
  });

describe('Board filters - project board', () => {
  setupBeforeEach(() => {
    activateVariant('boardFiltersAwardEmojis', 'RECORDED');
    mountFilterBoard('project');

    return waitForBacklog(ALL_ISSUES);
  });

  describe.each`
    token             | operator | value          | suggestions                                                    | filters                                      | expected
    ${'Author'}       | ${'='}   | ${FILTER_USER} | ${expect.arrayContaining([CHILD_PROJECT_MEMBER, FILTER_USER])} | ${{ authorUsername: 'filter-user' }}         | ${[ISSUES.AUTHORED]}
    ${'Assignee'}     | ${'='}   | ${FILTER_USER} | ${expect.arrayContaining([CHILD_PROJECT_MEMBER, FILTER_USER])} | ${{ assigneeUsername: 'filter-user' }}       | ${[ISSUES.ASSIGNED]}
    ${'Label'}        | ${'='}   | ${'Label'}     | ${['None', 'Any', 'Label', 'Two words']}                       | ${{ labelName: ['Label'] }}                  | ${[ISSUES.ASSIGNED]}
    ${'Release'}      | ${'='}   | ${'v1.0'}      | ${['None', 'Any', 'v2.0', 'v1.0']}                             | ${{ releaseTag: 'v1.0' }}                    | ${[ISSUES.AUTHORED]}
    ${'Confidential'} | ${null}  | ${'Yes'}       | ${['Yes', 'No']}                                               | ${{ confidential: true }}                    | ${[ISSUES.ASSIGNED]}
    ${'My reaction'}  | ${'='}   | ${'thumbsup'}  | ${['None', 'Any', 'thumbsup']}                                 | ${{ myReactionEmoji: 'thumbsup' }}           | ${[ISSUES.AUTHORED]}
    ${'Type'}         | ${'='}   | ${'Incident'}  | ${['Incident', 'Issue', 'Task', 'Ticket']}                     | ${{ workItemTypeIds: [expect.any(String)] }} | ${[ISSUES.INCIDENT]}
    ${'Type'}         | ${'='}   | ${'Ticket'}    | ${['Incident', 'Issue', 'Task', 'Ticket']}                     | ${{ workItemTypeIds: [expect.any(String)] }} | ${[ISSUES.TICKET]}
  `(
    'when filtering by $token $value',
    ({ token, operator, value, suggestions, filters, expected }) => {
      beforeEach(() => openToken(token, operator));

      it('lists the values to pick from', () => expectSuggestions(suggestions));

      it('shows only the matching issues', async () => {
        await pickSuggestion(value);
        await submitSearch();

        await expectBacklogToShow(expected);
        expect(lastRequestVariables('BoardListsEE').filters).toMatchObject(filters);
      });
    },
  );

  describe('when filtering by two labels', () => {
    beforeEach(async () => {
      await openToken('Label');
      await pickSuggestion('Label');
      await openToken('Label');
      await pickSuggestion('Two words');
      await submitSearch();
    });

    it('shows only the issues carrying both labels', async () => {
      await expectBacklogToShow([ISSUES.ASSIGNED]);
      expect(lastRequestVariables('BoardListsEE').filters).toMatchObject({
        labelName: ['Label', 'Two words'],
      });
    });
  });

  describe('when filtering by a label that has a space', () => {
    beforeEach(async () => {
      await openToken('Label');
      await pickSuggestion('Two words');
      await submitSearch();
    });

    it('writes the label to the URL a reload reads', async () => {
      await expectBacklogToShow([ISSUES.ASSIGNED, ISSUES.AT_RISK]);
      expect(window.location.search).toBe(LABEL_WITH_SPACE_SEARCH);
    });
  });

  describe('when filtering by milestone', () => {
    beforeEach(() => openToken('Milestone'));

    it('lists the wildcards first, then milestones by due date', () =>
      expectSuggestions(['None', 'Any', 'Upcoming', 'Started', 'Milestone 2', 'Milestone 1']));

    it('shows only the issues in the milestone', async () => {
      await pickSuggestion('Milestone 1');
      await submitSearch();

      await expectBacklogToShow([ISSUES.AUTHORED]);
      expect(lastRequestVariables('BoardListsEE').filters).toMatchObject({
        milestoneTitle: 'Milestone 1',
      });
    });

    describe('when the same filter is submitted again after an issue leaves the milestone', () => {
      beforeEach(async () => {
        activateVariant('boardFiltersMilestoneBacklog', 'WITH_MOVED_ISSUE');
        await pickSuggestion('Milestone 1');
        await submitSearch();
        await expectBacklogToShow([ISSUES.AUTHORED, 'Moved issue']);

        activateVariant('boardFiltersMilestoneBacklog', 'AFTER_MOVE');
        await submitSearch();
      });

      it('refetches the board and drops the moved issue', () =>
        expectBacklogToShow([ISSUES.AUTHORED]));
    });
  });
});

// A reload keeps the filters only through the URL the board writes on submit.
describe('Board filters - reloading with a label that has a space', () => {
  setupBeforeEach(() => {
    mountFilterBoard('project', LABEL_WITH_SPACE_SEARCH);

    return waitForBacklog([ISSUES.ASSIGNED, ISSUES.AT_RISK]);
  });

  it('keeps showing only the issues carrying the label', () => {
    expect(lastRequestVariables('BoardListsEE').filters).toMatchObject({
      labelName: ['Two words'],
    });
  });
});

describe('Board filters - group board', () => {
  setupBeforeEach(() => {
    mountFilterBoard('group');

    return waitForBacklog(ALL_ISSUES);
  });

  describe('when filtering by assignee', () => {
    beforeEach(() => openToken('Assignee'));

    it('suggests members of descendant projects', () =>
      waitForAssertion(() => {
        expect(suggestionTexts()).toContain(CHILD_PROJECT_MEMBER);
      }));
  });
});
