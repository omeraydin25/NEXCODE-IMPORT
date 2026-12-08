import { updateHistory, setUrlParams, removeParams, queryToObject } from '~/lib/utils/url_utility';
import { DETAIL_VIEW_QUERY_PARAM_NAME, READINESS_PANEL } from '~/work_items/constants';
import { WORKPLAN_STATE_PARAM } from './constants';

export const parseReadinessUrlState = (search = window.location.search) =>
  queryToObject(search)?.[DETAIL_VIEW_QUERY_PARAM_NAME] === READINESS_PANEL;

export const buildReadinessUrl = () =>
  setUrlParams({
    [DETAIL_VIEW_QUERY_PARAM_NAME]: READINESS_PANEL,
    [WORKPLAN_STATE_PARAM]: null,
  });

export const writeReadinessUrl = () => {
  if (parseReadinessUrlState()) {
    return;
  }
  updateHistory({ url: buildReadinessUrl() });
};

export const clearReadinessUrl = () => {
  if (!parseReadinessUrlState()) {
    return;
  }
  updateHistory({ url: removeParams([DETAIL_VIEW_QUERY_PARAM_NAME]) });
};
