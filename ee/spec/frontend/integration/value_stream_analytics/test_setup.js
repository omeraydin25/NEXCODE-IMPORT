import setWindowLocation from 'helpers/set_window_location_helper';
import groupPage from 'test_fixtures/analytics/value_stream_analytics/integration/group_page.html';
import subGroupPage from 'test_fixtures/analytics/value_stream_analytics/integration/sub_group_page.html';
import groupPageWithoutAggregation from 'test_fixtures/analytics/value_stream_analytics/integration/group_page_without_aggregation.html';
import emptyGroupPage from 'test_fixtures/analytics/value_stream_analytics/integration/empty_group_page.html';
import groupPageWithProject from 'test_fixtures/analytics/value_stream_analytics/integration/group_page_with_project.html';
import groupPageWithCustomDates from 'test_fixtures/analytics/value_stream_analytics/integration/group_page_with_custom_dates.html';
import groupPageWithInvalidDates from 'test_fixtures/analytics/value_stream_analytics/integration/group_page_with_invalid_dates.html';
import initCycleAnalyticsApp from 'ee/analytics/cycle_analytics/index';
import { registerBootstrappedApp } from 'ee_jest/integration/helpers/test_helpers';
import { setLicensedFeatures } from 'ee_jest/integration/helpers/setup_utils';
import { EMPTY_GROUP_PATH, GROUP_PATH, SUB_GROUP_PATH } from './handlers';

const vsaPath = (groupPath) => `/groups/${groupPath}/-/analytics/value_stream_analytics`;

export const PAGES = {
  group: { html: groupPage, path: vsaPath(GROUP_PATH) },
  subGroup: { html: subGroupPage, path: vsaPath(SUB_GROUP_PATH) },
  groupWithoutAggregation: { html: groupPageWithoutAggregation, path: vsaPath(GROUP_PATH) },
  emptyGroup: { html: emptyGroupPage, path: vsaPath(EMPTY_GROUP_PATH) },
  groupWithProject: { html: groupPageWithProject, path: vsaPath(GROUP_PATH) },
  groupWithCustomDates: { html: groupPageWithCustomDates, path: vsaPath(GROUP_PATH) },
  groupWithInvalidDates: { html: groupPageWithInvalidDates, path: vsaPath(GROUP_PATH) },
};

export const mountValueStreamAnalytics = ({ html, path }) => {
  const root = new DOMParser()
    .parseFromString(html, 'text/html')
    .querySelector('#js-cycle-analytics');

  // The controller pushes this licensed feature through `gon`, which the recorded page leaves out.
  setLicensedFeatures({ groupLevelAnalyticsDashboard: true });
  setWindowLocation(path);
  document.body.appendChild(document.adoptNode(root));

  return registerBootstrappedApp(initCycleAnalyticsApp());
};
