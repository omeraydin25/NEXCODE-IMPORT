import { s__ } from '~/locale';
import { COMMANDS } from '~/content_editor/constants';

export const DUO_CODE_REVIEW_LEVELS = [
  {
    name: 'lite',
    header: s__('DuoCodeReview|Lite'),
    description: s__('DuoCodeReview|Fast review for routine changes'),
  },
  {
    name: 'standard',
    header: s__('DuoCodeReview|Standard'),
    description: s__(
      'DuoCodeReview|Thorough review for complex changes, including more of the codebase',
    ),
  },
];

const REQUEST_REVIEW_COMMANDS = [
  COMMANDS.REQUEST_REVIEW,
  COMMANDS.ASSIGN_REVIEWER,
  COMMANDS.REVIEWER,
];

// The level option the backend reads after `/request_review` (or an alias) and its reviewers.
const REQUEST_REVIEW_LEVEL_REGEX = new RegExp(
  `^(?:${REQUEST_REVIEW_COMMANDS.join('|')})\\s(?:.*\\s)?-(\\w*)$`,
);

// The backend ignores the level unless the Duo Code Review bot is among the reviewers.
const DUO_CODE_REVIEW_BOT_REGEX = /(?:^|\s)@GitLabDuo(?=\s)/i;

export const isDuoCodeReviewLevelEnabled = () => Boolean(gon.features?.duoCodeReviewStandardFlow);

// Returns the typed level query when `line` ends in a level option for Duo, otherwise null.
export const findDuoCodeReviewLevelQuery = (line) => {
  if (!isDuoCodeReviewLevelEnabled() || !DUO_CODE_REVIEW_BOT_REGEX.test(line)) return null;

  return REQUEST_REVIEW_LEVEL_REGEX.exec(line)?.[1] ?? null;
};

export const getDuoCodeReviewLevels = (command) =>
  isDuoCodeReviewLevelEnabled() && REQUEST_REVIEW_COMMANDS.includes(command)
    ? DUO_CODE_REVIEW_LEVELS
    : [];
