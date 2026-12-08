import {
  screen,
  within,
  getText,
  setInputValue,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { mountBoardApp, findBoardLists } from '../test_setup';
import { FILTERS_GROUP_PATH, FILTERS_PROJECT_PATH } from './handlers';

// The licensed filter tokens (Epic, Iteration, Health) only render when the page says the
// feature is available, as `BoardsHelper#board_data` does under `stub_licensed_features`.
const LICENSED_FILTERS_DATASET = {
  epicFeatureAvailable: 'true',
  iterationFeatureAvailable: 'true',
  weightFeatureAvailable: 'true',
  healthStatusFeatureAvailable: 'true',
};

/**
 * Mounts a board whose backlog holds every issue the filter fixtures recorded.
 *
 * @param {'project'|'group'} boardType
 * @param {string} [search] the page's query string, as a reload with filters applied has it
 */
export function mountFilterBoard(boardType, search) {
  const fullPath = boardType === 'group' ? FILTERS_GROUP_PATH : FILTERS_PROJECT_PATH;

  return mountBoardApp({
    boardType,
    fullPath,
    search,
    dataset: {
      ...LICENSED_FILTERS_DATASET,
      releasesFetchPath:
        boardType === 'group' ? `/groups/${fullPath}/-/releases` : `/${fullPath}/-/releases.json`,
    },
  });
}

const findBacklogCardTitles = () => {
  const [backlog] = findBoardLists();

  return backlog
    ? within(backlog)
        .queryAllByTestId('board-card')
        .map((card) => getText(card.querySelector('[data-testid="board-card-title-link"]') ?? card))
    : [];
};

/**
 * Asserts the exact set of cards in the first (Open) list.
 *
 * @param {string[]} titles
 */
export const expectBacklogToShow = (titles) =>
  waitForAssertion(() => {
    expect(findBacklogCardTitles().sort()).toEqual([...titles].sort());
  });

// Boot is setup: call it from `setupBeforeEach`, which gives this wait the setup budget.
export const waitForBacklog = (titles) =>
  waitForAssertion(() => {
    expect(findBacklogCardTitles().sort()).toEqual([...titles].sort());
  });

const findSearchBar = () => screen.queryByTestId('issue-board-filtered-search');

const findSuggestions = () => [
  ...document.querySelectorAll('.gl-filtered-search-suggestion-list .dropdown-item'),
];

/**
 * The text of every suggestion the open search bar dropdown shows.
 */
export const suggestionTexts = () => findSuggestions().map((el) => getText(el));

/**
 * Like `suggestionTexts`, with each section header in place as `Header: <title>`.
 */
export const groupedSuggestionTexts = () =>
  [
    ...document.querySelectorAll(
      '.gl-filtered-search-suggestion-list .dropdown-header, .gl-filtered-search-suggestion-list .dropdown-item',
    ),
  ].map((el) =>
    el.classList.contains('dropdown-header') ? `Header: ${getText(el)}` : getText(el),
  );

// GlFilteredSearchSuggestion selects on mousedown, so a click alone does nothing.
const pickSuggestionMatching = async (matches) => {
  const suggestion = await waitForElement(
    () => findSuggestions().find((el) => matches(getText(el))) ?? null,
  );
  suggestion.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
};

export const pickSuggestion = (text) => pickSuggestionMatching((suggestion) => suggestion === text);

// Iteration suggestions read like "Nov 6 – 7, 2026 Current sprint", and the dates move with
// the day the fixtures were recorded, so they are matched on the iteration title.
export const pickIteration = (title) =>
  pickSuggestionMatching((suggestion) => suggestion.endsWith(` ${title}`));

// The search bar starts idle; after a token is added it keeps the next segment active, with
// the token list already open, so there is nothing to click.
const activateSearchBar = async () => {
  const input = await waitForElement(() =>
    findSearchBar()
      ? (within(findSearchBar()).queryByTestId('filtered-search-term-input') ??
        within(findSearchBar()).queryByTestId('filtered-search-token-segment-input'))
      : null,
  );

  if (input.dataset.testid === 'filtered-search-term-input') {
    input.focus();
    input.click();
  }
};

/**
 * Opens a token's value dropdown, the way a user picks the token and then an operator.
 *
 * @param {string} tokenTitle e.g. 'Author'
 * @param {string|null} [operator] the operator symbol, e.g. '=' or '!='. Operator suggestions
 *   read like "is not one of !=", so they are matched on the symbol. Pass `null` for a token
 *   with a single operator, which the search bar picks by itself.
 */
export async function openToken(tokenTitle, operator = '=') {
  await activateSearchBar();
  await pickSuggestion(tokenTitle);

  if (operator) {
    await pickSuggestionMatching((suggestion) => suggestion.endsWith(` ${operator}`));
  }
}

/**
 * Types free text into the search bar.
 *
 * @param {string} text
 */
export async function typeSearchTerm(text) {
  await activateSearchBar();
  const input = await waitForElement(() =>
    within(findSearchBar()).queryByTestId('filtered-search-token-segment-input'),
  );
  setInputValue(input, text);
}

export const submitSearch = () =>
  waitAndClick(() =>
    findSearchBar() ? within(findSearchBar()).queryByTestId('search-button') : null,
  );
