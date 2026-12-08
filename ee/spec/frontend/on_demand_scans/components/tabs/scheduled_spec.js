import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { merge, cloneDeep } from 'lodash-es';
import { GlTable } from '@gitlab/ui';
import mockTimezones from 'test_fixtures/timezones/abbr.json';
import scheduledDastProfilesMock from 'test_fixtures/graphql/on_demand_scans/graphql/scheduled_dast_profiles.query.graphql.json';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import ScheduledTab from 'ee/on_demand_scans/components/tabs/scheduled.vue';
import BaseTab from 'ee/on_demand_scans/components/tabs/base_tab.vue';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import scheduledDastProfilesQuery from 'ee/on_demand_scans/graphql/scheduled_dast_profiles.query.graphql';
import { createRouter } from 'ee/on_demand_scans/router';
import {
  SCHEDULED_TAB_TABLE_FIELDS,
  LEARN_MORE_TEXT,
  MAX_DAST_PROFILES_COUNT,
} from 'ee/on_demand_scans/constants';
import { stripTimezoneFromISODate } from '~/lib/utils/datetime/date_format_utility';
import { localeDateFormat } from '~/lib/utils/datetime/locale_dateformat';
import DastScanSchedule from 'ee/security_configuration/dast_profiles/components/dast_scan_schedule.vue';
import { PROJECT_ON_DEMAND_SCAN_COUNTS_ETAG_MOCK } from '../../mocks';

jest.mock('~/lib/utils/common_utils');

Vue.use(VueApollo);

describe('Scheduled tab', () => {
  let wrapper;
  let router;
  let requestHandler;

  // Props
  const projectPath = '/namespace/project';
  const itemsCount = 12;

  // Finders
  const findBaseTab = () => wrapper.findComponent(BaseTab);
  const findFirstRow = () => wrapper.find('tbody > tr');
  const findCellAt = (index) => findFirstRow().findAll('th, td').at(index);

  // Helpers
  const createMockApolloProvider = () => {
    return createMockApollo([[scheduledDastProfilesQuery, requestHandler]]);
  };

  const createComponentFactory =
    (mountFn = shallowMountExtended, stubs = {}) =>
    (options = {}) => {
      wrapper = mountFn(
        ScheduledTab,
        merge(
          {
            apolloProvider: createMockApolloProvider(),
            router,
            propsData: {
              isActive: true,
              itemsCount,
            },
            provide: {
              canEditOnDemandScans: false,
              projectPath,
              projectOnDemandScanCountsEtag: PROJECT_ON_DEMAND_SCAN_COUNTS_ETAG_MOCK,
              timezones: mockTimezones,
            },
            stubs: {
              BaseTab,
              ...stubs,
            },
          },
          options,
        ),
      );
    };

  const createComponent = createComponentFactory(shallowMountExtended, {
    GlTable: stubComponent(GlTable),
  });
  const createFullComponent = createComponentFactory(mountExtended);

  beforeEach(() => {
    requestHandler = jest.fn().mockResolvedValue(scheduledDastProfilesMock);
    router = createRouter();
    router.addRoute({
      path: '/',
      redirect: { name: 'tab', params: { tabId: 'all' } },
    });
  });

  afterEach(() => {
    router = null;
    requestHandler = null;
  });

  it('renders the base tab with the correct props', () => {
    createComponent();

    expect(cloneDeep(findBaseTab().props())).toEqual({
      isActive: true,
      title: 'Scheduled',
      itemsCount,
      maxItemsCount: MAX_DAST_PROFILES_COUNT,
      query: scheduledDastProfilesQuery,
      queryVariables: {},
      emptyStateTitle: 'There are no scheduled scans.',
      emptyStateText: LEARN_MORE_TEXT,
      fields: SCHEDULED_TAB_TABLE_FIELDS,
    });
  });

  it('fetches the profiles', () => {
    createComponent();

    expect(requestHandler).toHaveBeenCalledWith({
      after: null,
      before: null,
      first: 20,
      fullPath: projectPath,
      last: null,
    });
  });

  describe('custom table cells', () => {
    const [firstProfile] = scheduledDastProfilesMock.data.project.pipelines.nodes;

    beforeEach(async () => {
      createFullComponent();
      await waitForPromises();
    });

    it('renders the name as the row header', () => {
      const nameCell = findCellAt(1);

      expect(nameCell.element.tagName).toBe('TH');
      expect(nameCell.attributes('scope')).toBe('row');
    });

    it('renders the next run cell', () => {
      const nextRunCell = findCellAt(4);

      expect(nextRunCell.text()).toContain(
        localeDateFormat.asDate.format(new Date(firstProfile.dastProfileSchedule.nextRunAt)),
      );
      expect(nextRunCell.text()).toContain(
        localeDateFormat.asTime.format(
          new Date(stripTimezoneFromISODate(firstProfile.dastProfileSchedule.startsAt)),
        ),
      );
    });

    it('renders the schedule cell', () => {
      const scheduleCell = findCellAt(5);
      const dastScanScheduleComponent = scheduleCell.findComponent(DastScanSchedule);

      expect(dastScanScheduleComponent.exists()).toBe(true);
      expect(dastScanScheduleComponent.props('schedule')).toEqual(firstProfile.dastProfileSchedule);
    });
  });

  describe('next run formatter', () => {
    const nextRunField = SCHEDULED_TAB_TABLE_FIELDS.find(({ key }) => key === 'nextRun');

    it.each`
      nextRunAt                      | startsAt                       | timezone            | date              | time
      ${'2026-09-29T05:22:00-04:00'} | ${'2026-09-29T05:12:36-04:00'} | ${'America/Guyana'} | ${'Sep 29, 2026'} | ${'5:12 AM'}
      ${'2026-10-05T17:45:00+02:00'} | ${'2026-01-15T17:45:00+02:00'} | ${'Europe/Berlin'}  | ${'Oct 5, 2026'}  | ${'5:45 PM'}
    `(
      'formats nextRunAt "$nextRunAt" and startsAt "$startsAt" as "$date" and "$time"',
      ({ nextRunAt, startsAt, timezone, date, time }) => {
        const item = { dastProfileSchedule: { nextRunAt, startsAt, timezone } };

        expect(nextRunField.formatter(undefined, 'nextRun', item)).toEqual({
          date,
          time,
          timezone,
        });
      },
    );
  });
});
