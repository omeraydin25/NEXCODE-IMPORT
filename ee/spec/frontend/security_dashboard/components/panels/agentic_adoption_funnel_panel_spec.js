import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import createMockApollo from 'helpers/mock_apollo_helper';
import { useFakeDate } from 'helpers/fake_date';
import setWindowLocation from 'helpers/set_window_location_helper';
import { stubComponent } from 'helpers/stub_component';
import ExtendedDashboardPanel from '~/vue_shared/components/customizable_dashboard/extended_dashboard_panel.vue';
import AgenticAdoptionFunnelPanel from 'ee/security_dashboard/components/panels/agentic_adoption_funnel_panel.vue';
import AgenticAdoptionFunnelChart from 'ee/security_dashboard/components/charts/agentic_adoption_funnel_chart.vue';
import OverTimePeriodSelector from 'ee/security_dashboard/components/panels/over_time_period_selector.vue';
import FunnelReportTypeSelector from 'ee/security_dashboard/components/panels/funnel_report_type_selector.vue';
import groupVulnerabilityResolutionFunnel from 'ee/security_dashboard/graphql/queries/group_vulnerability_resolution_funnel.query.graphql';
import projectVulnerabilityResolutionFunnel from 'ee/security_dashboard/graphql/queries/project_vulnerability_resolution_funnel.query.graphql';
import organizationVulnerabilityResolutionFunnel from 'ee/security_dashboard/graphql/queries/organization_vulnerability_resolution_funnel.query.graphql';
import * as panelStateUrlSync from 'ee/security_dashboard/utils/panel_state_url_sync';
import { mockSecurityAttributesFilters } from '../mock_data';

Vue.use(VueApollo);

// The panel offers a segment for each report type in the config. Only SAST has copy for now.
jest.mock('ee/security_dashboard/components/charts/agentic_adoption_funnel_config', () => ({
  FUNNEL_STEPS: { SAST: {}, DEPENDENCY_SCANNING: {}, SECRET_DETECTION: {} },
}));

describe('AgenticAdoptionFunnelPanel', () => {
  // Pin the clock so the derived startDate/endDate are deterministic.
  useFakeDate(2026, 5, 5); // 2026-06-05 (month is zero-based)

  let wrapper;
  let funnelHandler;

  const mockGroupFullPath = 'group/subgroup';
  const mockProjectFullPath = 'namespace/project';
  const mockGroupFilters = {
    projectId: ['gid://gitlab/Project/123'],
    securityAttributesFilters: mockSecurityAttributesFilters,
    reportType: ['SAST'],
  };

  const step = (key, count) => ({
    __typename: 'VulnerabilityFunnelStep',
    key,
    count,
    status: 'AVAILABLE',
    canEnable: null,
  });

  const sastFunnel = {
    __typename: 'VulnerabilityResolutionFunnelByReportType',
    reportType: 'SAST',
    steps: [
      step('DETECTED', 1240),
      step('TRUE_POSITIVES', 870),
      step('MERGE_REQUESTS_CREATED', 287),
      step('MERGE_REQUESTS_MERGED', 175),
    ],
    features: [],
  };

  const secretDetectionFunnel = {
    __typename: 'VulnerabilityResolutionFunnelByReportType',
    reportType: 'SECRET_DETECTION',
    steps: [step('DETECTED', 12), step('TRUE_POSITIVES', 8), step('RESOLVED', 3)],
    features: [],
  };

  const serverResponse = (
    typename = 'Group',
    idValue = 'gid://gitlab/Group/1',
    byReportType = [sastFunnel],
  ) => ({
    data: {
      namespace: {
        __typename: typename,
        id: idValue,
        securityMetrics: {
          __typename: 'SecurityMetrics',
          vulnerabilityResolutionFunnel: {
            __typename: 'VulnerabilityResolutionFunnel',
            byReportType,
          },
        },
      },
    },
  });

  const createComponent = ({
    namespace = 'group',
    props,
    mockHandler = null,
    fullPath = mockGroupFullPath,
    query = groupVulnerabilityResolutionFunnel,
    securityDashboardFunnelReportTypes = false,
    stubs = {},
  } = {}) => {
    funnelHandler = mockHandler || jest.fn().mockResolvedValue(serverResponse());
    const apolloProvider = createMockApollo([[query, funnelHandler]]);

    wrapper = shallowMountExtended(AgenticAdoptionFunnelPanel, {
      apolloProvider,
      provide: { fullPath, glFeatures: { securityDashboardFunnelReportTypes } },
      propsData: {
        namespace,
        filters: mockGroupFilters,
        ...props,
      },
      stubs,
    });
  };

  const findPanel = () => wrapper.findComponent(ExtendedDashboardPanel);
  const findTimePeriodSelector = () => wrapper.findComponent(OverTimePeriodSelector);
  const findChart = () => wrapper.findComponent(AgenticAdoptionFunnelChart);
  const findEmptyState = () => wrapper.findByTestId('agentic-adoption-funnel-empty-state');
  const findReportTypeSelector = () => wrapper.findComponent(FunnelReportTypeSelector);

  beforeEach(() => {
    createComponent();
  });

  describe('component rendering', () => {
    it('renders the panel with the correct title', () => {
      expect(findPanel().props('title')).toBe('SAST triage and remediation funnel');
    });

    it('renders the panel with a tooltip that explains the funnel', () => {
      expect(findPanel().props('tooltip')).toEqual({
        description:
          'Critical and High vulnerabilities detected in the selected period, and how many of them were triaged and remediated. Each step is a subset of the previous one.',
      });
    });

    it('renders the time period selector', () => {
      expect(findTimePeriodSelector().exists()).toBe(true);
    });

    it('passes the SAST steps to the chart', async () => {
      await waitForPromises();

      expect(findChart().exists()).toBe(true);
      expect(findChart().props()).toEqual({
        namespace: 'group',
        reportType: 'SAST',
        steps: sastFunnel.steps,
        features: [],
      });
    });

    it('passes the features to the chart', async () => {
      const features = [
        {
          __typename: 'VulnerabilityFunnelFeature',
          name: 'DEPENDENCY_BUMP_BREAKING_CHANGES',
          status: 'AVAILABLE',
          canEnable: null,
        },
      ];
      createComponent({
        mockHandler: jest
          .fn()
          .mockResolvedValue(
            serverResponse('Group', 'gid://gitlab/Group/1', [{ ...sastFunnel, features }]),
          ),
      });
      await waitForPromises();

      expect(findChart().props('features')).toEqual(features);
    });

    it('passes no features when the backend does not return them yet', async () => {
      createComponent({
        mockHandler: jest
          .fn()
          .mockResolvedValue(
            serverResponse('Group', 'gid://gitlab/Group/1', [{ ...sastFunnel, features: null }]),
          ),
      });
      await waitForPromises();

      expect(findChart().props('features')).toEqual([]);
    });

    it('finds the SAST funnel by report type, not by position', async () => {
      createComponent({
        mockHandler: jest
          .fn()
          .mockResolvedValue(
            serverResponse('Group', 'gid://gitlab/Group/1', [secretDetectionFunnel, sastFunnel]),
          ),
      });
      await waitForPromises();

      expect(findChart().props('steps')).toEqual(sastFunnel.steps);
    });

    it('shows the no results state when there is no SAST funnel', async () => {
      createComponent({
        mockHandler: jest
          .fn()
          .mockResolvedValue(serverResponse('Group', 'gid://gitlab/Group/1', [])),
      });
      await waitForPromises();

      expect(findChart().exists()).toBe(false);
      expect(findEmptyState().text()).toBe('No results found');
    });
  });

  describe('when nothing is detected', () => {
    const emptySastFunnel = {
      ...sastFunnel,
      steps: sastFunnel.steps.map(({ key }) => step(key, 0)),
    };

    const findNoData = () => wrapper.findByTestId('funnel-no-data');

    const createEmptyComponent = async () => {
      createComponent({
        mockHandler: jest
          .fn()
          .mockResolvedValue(serverResponse('Group', 'gid://gitlab/Group/1', [emptySastFunnel])),
        stubs: {
          AgenticAdoptionFunnelChart: stubComponent(AgenticAdoptionFunnelChart, {
            template: '<div><slot name="no-data"></slot></div>',
          }),
        },
      });
      await waitForPromises();
    };

    it.each`
      urlValue | days
      ${''}    | ${30}
      ${'60'}  | ${60}
      ${'90'}  | ${90}
    `('says nothing was detected in the last $days days', async ({ urlValue, days }) => {
      if (urlValue) setWindowLocation(`?vulnerabilityResolutionFunnel.timePeriod=${urlValue}`);
      await createEmptyComponent();

      expect(findNoData().text()).toBe(
        `No critical or high vulnerabilities detected in the last ${days} days.`,
      );
    });
  });

  describe('Apollo query', () => {
    it('queries with the time period as a date range and the group filters', () => {
      expect(funnelHandler).toHaveBeenCalledWith({
        fullPath: mockGroupFullPath,
        projectId: mockGroupFilters.projectId,
        securityAttributesFilters: mockSecurityAttributesFilters,
        startDate: '2026-05-07',
        endDate: '2026-06-05',
        reportType: ['SAST'],
      });
    });

    it('refetches with an updated date range when the time period changes', async () => {
      await findTimePeriodSelector().vm.$emit('input', 90);
      await waitForPromises();

      expect(funnelHandler).toHaveBeenCalledWith(
        expect.objectContaining({
          startDate: '2026-03-08',
          endDate: '2026-06-05',
        }),
      );
    });
  });

  describe('time period URL sync', () => {
    it('initializes the time period from the URL parameter', () => {
      setWindowLocation('?vulnerabilityResolutionFunnel.timePeriod=60');
      createComponent();

      expect(findTimePeriodSelector().props('value')).toBe(60);
    });

    it('writes the time period to the URL when it changes', async () => {
      jest.spyOn(panelStateUrlSync, 'writeToUrl');

      await findTimePeriodSelector().vm.$emit('input', 90);

      expect(panelStateUrlSync.writeToUrl).toHaveBeenCalledWith({
        panelId: 'vulnerabilityResolutionFunnel',
        paramName: 'timePeriod',
        value: 90,
        defaultValue: 30,
      });
    });
  });

  describe('report type segments', () => {
    const createWithReportTypes = ({ reportType, ...options } = {}) =>
      createComponent({
        securityDashboardFunnelReportTypes: true,
        props: { filters: { ...mockGroupFilters, reportType } },
        ...options,
      });

    describe('with the feature flag off', () => {
      beforeEach(() => {
        createComponent({ props: { filters: { reportType: ['SECRET_DETECTION'] } } });
      });

      it('keeps the SAST title', () => {
        expect(findPanel().props('title')).toBe('SAST triage and remediation funnel');
      });

      it('does not render the report type selector', () => {
        expect(findReportTypeSelector().exists()).toBe(false);
      });

      it('queries SAST regardless of the page-level report type filter', () => {
        expect(funnelHandler).toHaveBeenCalledWith(
          expect.objectContaining({ reportType: ['SAST'] }),
        );
      });
    });

    describe('with the feature flag on', () => {
      it('renders the generic title', () => {
        createWithReportTypes();

        expect(findPanel().props('title')).toBe('Triage and remediation funnel');
      });

      it('offers every supported report type without a page-level filter', () => {
        createWithReportTypes();

        expect(findReportTypeSelector().props()).toEqual({
          value: 'SAST',
          reportTypes: ['SAST', 'DEPENDENCY_SCANNING', 'SECRET_DETECTION'],
        });
      });

      it('limits the segments to the report types in the page-level filter', () => {
        createWithReportTypes({ reportType: ['SECRET_DETECTION', 'DAST', 'SAST'] });

        expect(findReportTypeSelector().props('reportTypes')).toEqual(['SAST', 'SECRET_DETECTION']);
      });

      it('hides the report type selector and queries the only report type', () => {
        createWithReportTypes({ reportType: ['SECRET_DETECTION', 'DAST'] });

        expect(findReportTypeSelector().exists()).toBe(false);
        expect(funnelHandler).toHaveBeenCalledWith(
          expect.objectContaining({ reportType: ['SECRET_DETECTION'] }),
        );
      });

      it('queries the selected segment and passes its funnel to the chart', async () => {
        createWithReportTypes({
          mockHandler: jest
            .fn()
            .mockResolvedValueOnce(serverResponse())
            .mockResolvedValue(
              serverResponse('Group', 'gid://gitlab/Group/1', [secretDetectionFunnel]),
            ),
        });
        await waitForPromises();

        await findReportTypeSelector().vm.$emit('input', 'SECRET_DETECTION');
        await waitForPromises();

        expect(funnelHandler).toHaveBeenLastCalledWith(
          expect.objectContaining({ reportType: ['SECRET_DETECTION'] }),
        );
        expect(findChart().props()).toMatchObject({
          reportType: 'SECRET_DETECTION',
          steps: secretDetectionFunnel.steps,
        });
      });

      it('falls back to the first segment when the page-level filter removes the selected one', async () => {
        setWindowLocation('?vulnerabilityResolutionFunnel.reportType=SECRET_DETECTION');
        createWithReportTypes();

        await wrapper.setProps({ filters: { reportType: ['SAST', 'DEPENDENCY_SCANNING'] } });

        expect(findReportTypeSelector().props('value')).toBe('SAST');
        expect(funnelHandler).toHaveBeenLastCalledWith(
          expect.objectContaining({ reportType: ['SAST'] }),
        );
      });

      describe('when the page-level filter has no supported report type', () => {
        beforeEach(() => {
          createWithReportTypes({ reportType: ['DAST'] });
        });

        it('does not query the funnel', () => {
          expect(funnelHandler).not.toHaveBeenCalled();
        });

        it('shows that the funnel is not available', () => {
          expect(findReportTypeSelector().exists()).toBe(false);
          expect(findChart().exists()).toBe(false);
          expect(findEmptyState().text()).toBe(
            'The funnel is not available for the selected report types.',
          );
        });
      });

      describe('URL sync', () => {
        it('initializes the selected segment from the URL parameter', () => {
          setWindowLocation('?vulnerabilityResolutionFunnel.reportType=SECRET_DETECTION');
          createWithReportTypes();

          expect(findReportTypeSelector().props('value')).toBe('SECRET_DETECTION');
          expect(funnelHandler).toHaveBeenCalledWith(
            expect.objectContaining({ reportType: ['SECRET_DETECTION'] }),
          );
        });

        it('writes the selected segment to the URL when it changes', async () => {
          createWithReportTypes();
          jest.spyOn(panelStateUrlSync, 'writeToUrl');

          await findReportTypeSelector().vm.$emit('input', 'DEPENDENCY_SCANNING');

          expect(panelStateUrlSync.writeToUrl).toHaveBeenCalledWith({
            panelId: 'vulnerabilityResolutionFunnel',
            paramName: 'reportType',
            value: 'DEPENDENCY_SCANNING',
            defaultValue: 'SAST',
          });
        });
      });
    });
  });

  describe('loading state', () => {
    it('shows loading state initially', () => {
      expect(findPanel().props('loading')).toBe(true);
    });

    it('hides loading state after data is loaded', async () => {
      await waitForPromises();

      expect(findPanel().props('loading')).toBe(false);
    });
  });

  describe('error handling', () => {
    it('shows the error state when the query fails', async () => {
      createComponent({ mockHandler: jest.fn().mockRejectedValue(new Error('GraphQL error')) });

      await waitForPromises();

      expect(findPanel().props('showAlertState')).toBe(true);
      expect(findChart().exists()).toBe(false);
      expect(findEmptyState().text()).toBe('Something went wrong. Please try again.');
    });

    it('resets the error state when a new fetch begins', async () => {
      createComponent({
        mockHandler: jest
          .fn()
          .mockRejectedValueOnce(new Error('GraphQL error'))
          .mockResolvedValue(serverResponse()),
      });

      await waitForPromises();
      expect(findEmptyState().text()).toBe('Something went wrong. Please try again.');

      await findTimePeriodSelector().vm.$emit('input', 90);
      await waitForPromises();

      expect(findEmptyState().exists()).toBe(false);
      expect(findPanel().props('showAlertState')).toBe(false);
    });
  });

  describe('when namespace is "project"', () => {
    const projectFilters = {
      trackedRefIds: ['gid://gitlab/Security::ProjectTrackedContext/1'],
      reportType: ['SAST'],
    };

    beforeEach(() => {
      createComponent({
        namespace: 'project',
        fullPath: mockProjectFullPath,
        query: projectVulnerabilityResolutionFunnel,
        props: { filters: projectFilters },
        mockHandler: jest
          .fn()
          .mockResolvedValue(serverResponse('Project', 'gid://gitlab/Project/1')),
      });
    });

    it('uses the project query with trackedRefIds and the date range', () => {
      expect(funnelHandler).toHaveBeenCalledWith({
        fullPath: mockProjectFullPath,
        trackedRefIds: projectFilters.trackedRefIds,
        startDate: '2026-05-07',
        endDate: '2026-06-05',
        reportType: ['SAST'],
      });
    });

    it('does not send group-level filters (projectId, securityAttributesFilters)', () => {
      expect(funnelHandler).toHaveBeenCalledWith(
        expect.not.objectContaining({
          projectId: expect.anything(),
          securityAttributesFilters: expect.anything(),
        }),
      );
    });

    it('renders the funnel data from the project response', async () => {
      await waitForPromises();

      expect(findChart().exists()).toBe(true);
      expect(findChart().props('namespace')).toBe('project');
    });
  });

  describe('when namespace is "organization"', () => {
    const organizationFilters = {
      projectId: ['gid://gitlab/Project/123'],
      securityAttributesFilters: mockSecurityAttributesFilters,
      reportType: ['SAST'],
    };

    beforeEach(() => {
      createComponent({
        namespace: 'organization',
        fullPath: null,
        query: organizationVulnerabilityResolutionFunnel,
        props: { filters: organizationFilters },
        mockHandler: jest
          .fn()
          .mockResolvedValue(
            serverResponse('Organization', 'gid://gitlab/Organizations::Organization/1'),
          ),
      });
    });

    it('uses the organization query with projectId and the date range', () => {
      expect(funnelHandler).toHaveBeenCalledWith({
        fullPath: null,
        projectId: organizationFilters.projectId,
        startDate: '2026-05-07',
        endDate: '2026-06-05',
        reportType: ['SAST'],
      });
    });

    it('does not send unsupported filters (securityAttributesFilters)', () => {
      expect(funnelHandler).toHaveBeenCalledWith(
        expect.not.objectContaining({ securityAttributesFilters: expect.anything() }),
      );
    });

    it('renders the funnel data from the organization response', async () => {
      await waitForPromises();

      expect(findChart().exists()).toBe(true);
      expect(findChart().props('namespace')).toBe('organization');
    });
  });
});
