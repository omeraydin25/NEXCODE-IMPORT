import {
  DUO_CODE_REVIEW_LEVELS,
  DUO_CODE_REVIEW_LEVELS_HEADER_KEY,
  RELEASE_STATE_DISPLAY_ORDER,
} from './constants';

const compareTitles = (a, b) => (a.title || '').localeCompare(b.title || '');

const releaseStateRank = ({ releaseState }) =>
  RELEASE_STATE_DISPLAY_ORDER[releaseState] ?? Number.MAX_SAFE_INTEGER;

export const sortFeatureSettingsByTitle = (featureSettings) =>
  [...featureSettings].sort(compareTitles);

export const sortFeatureSettingsByReleaseStateThenTitle = (featureSettings) =>
  [...featureSettings].sort(
    (a, b) => releaseStateRank(a) - releaseStateRank(b) || compareTitles(a, b),
  );

// When both Code Review levels are listed, show them as one block where the first of them
// sorted to: a header row with the feature title, then one indented row per level.
export const groupDuoCodeReviewLevels = (featureSettings) => {
  const levelSettings = Object.keys(DUO_CODE_REVIEW_LEVELS)
    .map((feature) => featureSettings.find((setting) => setting.feature === feature))
    .filter(Boolean);

  if (levelSettings.length < 2) return featureSettings;

  const header = {
    feature: DUO_CODE_REVIEW_LEVELS_HEADER_KEY,
    title: levelSettings[0].title,
    isLevelHeader: true,
  };
  const levelRows = levelSettings.map((setting, index) => ({
    ...setting,
    levelLabel: DUO_CODE_REVIEW_LEVELS[setting.feature].label,
    levelDescription: DUO_CODE_REVIEW_LEVELS[setting.feature].description,
    isLevelChild: true,
    isLevelBlockEnd: index === levelSettings.length - 1,
  }));

  let blockAdded = false;

  return featureSettings.flatMap((setting) => {
    if (!DUO_CODE_REVIEW_LEVELS[setting.feature]) return [setting];
    if (blockAdded) return [];

    blockAdded = true;
    return [header, ...levelRows];
  });
};
