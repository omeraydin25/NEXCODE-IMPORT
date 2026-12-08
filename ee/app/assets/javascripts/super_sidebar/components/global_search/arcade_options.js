/* eslint-disable @gitlab/require-i18n-strings -- Game names are fixed product names and are not translated */
import { ARCADE_CATEGORY } from '~/vue_shared/global_search/constants';

const ARCADE_GAMES = [
  {
    id: 'arcade-cherry-pick',
    icon: 'joystick',
    label: 'Cherry Pick',
    url: 'https://arcade-0d52c9.gitlab.io/cherry-pick',
  },
];

const MIN_TERM_LENGTH = 3;

export const getArcadeOptions = (search = '') => {
  const term = search.trim().toLowerCase();

  if (term.length < MIN_TERM_LENGTH) return [];

  return ARCADE_GAMES.filter(({ label }) =>
    [ARCADE_CATEGORY, label].some((word) => word.toLowerCase().startsWith(term)),
  ).map((game) => ({ ...game, category: ARCADE_CATEGORY, target: '_blank' }));
};
