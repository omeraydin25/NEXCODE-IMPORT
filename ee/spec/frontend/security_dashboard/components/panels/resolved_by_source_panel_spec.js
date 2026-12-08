import { GlSprintf } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import waitForPromises from 'helpers/wait_for_promises';
import createMockApollo from 'helpers/mock_apollo_helper';
import { useFakeDate } from 'helpers/fake_date';
import ExtendedDashboardPanel from '~/vue_shared/components/customizable_dashboard/extended_dashboard_panel.vue';
import ResolvedBySourcePanel from 'ee/security_dashboard/components/panels/resolved_by_source_panel.vue';
import OverTimePeriodSelector from 'ee/security_dashboard/components/panels/over_time_period_selector.vue';
import ResolvedBySourceChart from 'ee/security_dashboard/components/charts/resolved_by_source_chart.vue';
import projectVulnerabilitiesResolvedBySource from 'ee/security_dashboard/graphql/queries/project_vulnerabilities_resolved_by_source.query.graphql';
import groupVulnerabilitiesResolvedBySource from 'ee/security_dashboard/graphql/queries/group_vulnerabilities_resolved_by_source.query.graphql';
import organizationVulnerabilitiesResolvedBySource from 'ee/security_dashboard/graphql/queries/organization_vulnerabilities_resolved_by_source.query.graphql';
import * as panelStateUrlSync from 'ee/security_dashboard/utils/panel_state_url_sync';

Vue.use(VueApollo);

describe('ResolvedBySourcePanel', () => {
  useFakeDate(2022, 6, 6);

  let wrapper;

  const mockCounts = [
    { __typename: 'VulnerabilitiesResolvedBySource', source: 'AI', count: 3 },
    { __typename: 'VulnerabilitiesResolvedBySource', source: 'HUMAN', count: 5 },
  ];

  const namespaceConfigs = {
    project: {
      typename: 'Project',
      fullPath: 'project-1',
      query: projectVulnerabilitiesResolvedBySource,
      filters: {
        reportType: ['SAST'],
        trackedRefIds: ['gid://gitlab/Security::ProjectTrackedContext/1'],
      },
    },
    group: {
      typename: 'Group',
      fullPath: 'group/subgroup',
      query: groupVulnerabilitiesResolvedBySource,
      filters: {
        projectId: ['gid://gitlab/Project/123'],
        reportType: ['SAST'],
        securityAttributesFilters: [{ operator: 'IS_ONE_OF', attributes: ['gid://gitlab/A/1'] }],
      },
    },
    organization: {
      typename: 'Organization',
      fullPath: null,
      query: organizationVulnerabilitiesResolvedBySource,
      filters: {
        projectId: ['gid://gitlab/Project/123'],
        reportType: ['SAST'],
      },
    },
  };

  const serverResponse = (typename, counts) => ({
    data: {
      namespace: {
        __typename: typename,
        id: `gid://gitlab/${typename}/1`,
        securityMetrics: {
          __typename: 'SecurityMetrics',
          vulnerabilitiesResolvedBySource: counts,
        },
      },
    },
  });

  const createComponent = ({
    namespace = 'project',
    filters,
    serverHandler,
    counts = mockCounts,
  } = {}) => {
    const config = namespaceConfigs[namespace];
    const handler =
      serverHandler || jest.fn().mockResolvedValue(serverResponse(config.typename, counts));

    wrapper = shallowMountExtended(ResolvedBySourcePanel, {
      apolloProvider: createMockApollo([[config.query, handler]]),
      propsData: {
        namespace,
        filters: filters ?? config.filters,
      },
      provide: {
        fullPath: config.fullPath,
      },
      stubs: { GlSprintf },
    });

    return { handler };
  };

  const findPanel = () => wrapper.findComponent(ExtendedDashboardPanel);
  const findTimePeriodSelector = () => wrapper.findComponent(OverTimePeriodSelector);
  const findChart = () => wrapper.findComponent(ResolvedBySourceChart);
  const findErrorState = () => wrapper.findByTestId('resolved-by-source-error-state');
  const findPendingState = () => wrapper.findByTestId('resolved-by-source-pending-state');
  const findTooltip = () => wrapper.findByTestId('resolved-by-source-tooltip');

  afterEach(() => {
    setWindowLocation('');
  });

  it('renders the panel with the correct title', () => {
    createComponent();

    expect(findPanel().props('title')).toBe('Resolution breakdown');
  });

  it('renders the tooltip', () => {
    createComponent();

    expect(findTooltip().text()).toBe(
      'Vulnerabilities resolved in the selected time period, by source. A vulnerability counts as resolved when its status is set to Resolved or it is no longer detected. Dismissed vulnerabilities are excluded. AI: a merge request from GitLab Duo Agent Platform, such as Agentic SAST Vulnerability Resolution, was linked to the vulnerability and merged. Human: all other resolved vulnerabilities, including fixes from automatic dependency updates and security policies that resolve vulnerabilities automatically.',
    );
  });

  it('defaults the time period to 30 days', () => {
    createComponent();

    expect(findTimePeriodSelector().props('value')).toBe(30);
  });

  describe('data fetching', () => {
    it('shows the loading state until the query resolves', async () => {
      createComponent();

      expect(findPanel().props('loading')).toBe(true);

      await waitForPromises();

      expect(findPanel().props('loading')).toBe(false);
    });

    it('passes the counts to the chart', async () => {
      createComponent();
      await waitForPromises();

      expect(findChart().props('counts')).toEqual(mockCounts);
    });

    it('passes no counts to the chart when the field is null', async () => {
      createComponent({ counts: null });
      await waitForPromises();

      expect(findChart().props('counts')).toEqual([]);
    });

    describe('when the data is not ready yet', () => {
      beforeEach(async () => {
        createComponent({ counts: [] });
        await waitForPromises();
      });

      it('shows the pending state instead of the chart', () => {
        expect(findPendingState().text()).toBe("Data isn't available yet. Check back later.");
        expect(findChart().exists()).toBe(false);
      });
    });

    describe('when no vulnerabilities were resolved', () => {
      const zeroCounts = [
        { __typename: 'VulnerabilitiesResolvedBySource', source: 'AI', count: 0 },
        { __typename: 'VulnerabilitiesResolvedBySource', source: 'HUMAN', count: 0 },
      ];

      beforeEach(async () => {
        createComponent({ counts: zeroCounts });
        await waitForPromises();
      });

      it('passes the zero counts to the chart', () => {
        expect(findChart().props('counts')).toEqual(zeroCounts);
        expect(findPendingState().exists()).toBe(false);
      });
    });

    it('shows the error state instead of the chart when the query fails', async () => {
      createComponent({ serverHandler: jest.fn().mockRejectedValue(new Error('failed')) });
      await waitForPromises();

      expect(findPanel().props('showAlertState')).toBe(true);
      expect(findErrorState().text()).toBe('Something went wrong. Please try again.');
      expect(findChart().exists()).toBe(false);
    });

    describe.each([
      ['counts', mockCounts],
      ['a null result', null],
    ])('when a time period fails after caching %s', (_description, counts) => {
      let serverHandler;

      beforeEach(async () => {
        serverHandler = jest
          .fn()
          .mockResolvedValueOnce(serverResponse('Project', counts))
          .mockRejectedValueOnce(new Error('failed'));
        createComponent({ serverHandler });
        await waitForPromises();

        await findTimePeriodSelector().vm.$emit('input', 60);
        await waitForPromises();
      });

      it('clears the error and renders the chart on returning to the cached period', async () => {
        expect(findPanel().props('showAlertState')).toBe(true);
        expect(findErrorState().exists()).toBe(true);

        await findTimePeriodSelector().vm.$emit('input', 30);
        await waitForPromises();

        expect(serverHandler).toHaveBeenCalledTimes(2);
        expect(findPanel().props('showAlertState')).toBe(false);
        expect(findErrorState().exists()).toBe(false);
        expect(findChart().props('counts')).toEqual(counts ?? []);
      });
    });

    describe.each(Object.keys(namespaceConfigs))('when namespace is "%s"', (namespace) => {
      it('queries the last 30 days with the page-level filters', async () => {
        const { handler } = createComponent({ namespace });
        await waitForPromises();

        expect(handler).toHaveBeenCalledWith({
          fullPath: namespaceConfigs[namespace].fullPath,
          ...namespaceConfigs[namespace].filters,
          startDate: '2022-06-07',
          endDate: '2022-07-06',
        });
      });
    });

    it('ignores filters that the namespace does not support', async () => {
      const { handler } = createComponent({
        namespace: 'organization',
        filters: {
          reportType: ['SAST'],
          trackedRefIds: ['gid://gitlab/Security::ProjectTrackedContext/1'],
        },
      });
      await waitForPromises();

      expect(handler).toHaveBeenCalledWith({
        fullPath: null,
        reportType: ['SAST'],
        startDate: '2022-06-07',
        endDate: '2022-07-06',
      });
    });

    describe.each([
      [60, '2022-05-08'],
      [90, '2022-04-08'],
    ])('when the time period changes to %i days', (timePeriod, startDate) => {
      let handler;

      beforeEach(async () => {
        ({ handler } = createComponent());
        await waitForPromises();

        await findTimePeriodSelector().vm.$emit('input', timePeriod);
        await waitForPromises();
      });

      it('queries exactly the selected number of days, including today', () => {
        expect(handler).toHaveBeenLastCalledWith(
          expect.objectContaining({ startDate, endDate: '2022-07-06' }),
        );
      });
    });
  });

  describe('time period URL sync', () => {
    it('initializes the time period from the URL parameter', () => {
      setWindowLocation('?vulnerabilitiesResolvedBySource.timePeriod=60');
      createComponent();

      expect(findTimePeriodSelector().props('value')).toBe(60);
    });

    it('writes the time period to the URL when it changes', async () => {
      jest.spyOn(panelStateUrlSync, 'writeToUrl');
      createComponent();

      await findTimePeriodSelector().vm.$emit('input', 90);

      expect(panelStateUrlSync.writeToUrl).toHaveBeenCalledWith({
        panelId: 'vulnerabilitiesResolvedBySource',
        paramName: 'timePeriod',
        value: 90,
        defaultValue: 30,
      });
    });
  });
});
