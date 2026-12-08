import { GlChart } from '@gitlab/ui/src/charts';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgenticAdoptionFunnelChart from 'ee/security_dashboard/components/charts/agentic_adoption_funnel_chart.vue';
import AgenticAdoptionFunnelStage from 'ee/security_dashboard/components/charts/agentic_adoption_funnel_stage.vue';
import AgenticAdoptionFunnelEmptyState from 'ee/security_dashboard/components/charts/agentic_adoption_funnel_empty_state.vue';

describe('AgenticAdoptionFunnelChart', () => {
  let wrapper;

  // Scenario 1: False Positive Detection and Vulnerability Resolution enabled
  const defaultData = {
    DETECTED: { status: 'AVAILABLE', count: 1240 },
    TRUE_POSITIVES: { status: 'AVAILABLE', count: 870 },
    MERGE_REQUESTS_CREATED: { status: 'AVAILABLE', count: 312 },
    MERGE_REQUESTS_MERGED: { status: 'AVAILABLE', count: 100 },
  };

  // Builds the `steps` prop in display order. `data` replaces whole steps by key.
  const buildSteps = (data = {}, keys = Object.keys(defaultData)) =>
    keys.map((key) => ({ key, canEnable: null, ...(data[key] ?? defaultData[key]) }));

  // Scenario 2: Vulnerability Resolution is disabled, so no created/merged MRs.
  const vulnerabilityResolutionDisabled = {
    MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED', count: null },
    MERGE_REQUESTS_MERGED: { status: 'UNAVAILABLE_DISABLED', count: null },
  };

  // Scenario 3: False Positive Detection is disabled while Vulnerability Resolution itself is on.
  // Because VR builds on FP, the backend reports its stages as `UNAVAILABLE_UPSTREAM_DISABLED`:
  // they are hidden entirely (no chart column, no card) so only the FP empty state is shown.
  const falsePositiveDisabledResolutionUpstreamDisabled = {
    TRUE_POSITIVES: { status: 'UNAVAILABLE_DISABLED', count: null },
    MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_UPSTREAM_DISABLED', count: null },
    MERGE_REQUESTS_MERGED: { status: 'UNAVAILABLE_UPSTREAM_DISABLED', count: null },
  };

  // Scenario 4: Both False Positive Detection and Vulnerability Resolution are disabled.
  const falsePositiveAndVulnerabilityResolutionDisabled = {
    TRUE_POSITIVES: { status: 'UNAVAILABLE_DISABLED', count: null },
    MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED', count: null },
    MERGE_REQUESTS_MERGED: { status: 'UNAVAILABLE_DISABLED', count: null },
  };

  // Scenario 5: every AI stage is still pending on the Elasticsearch latest_flag
  // migration, so counts arrive as null while the stages are available. Pending stages
  // are hidden (no chart column, no empty state) since they are not disabled.
  const allStagesPending = {
    TRUE_POSITIVES: { status: 'AVAILABLE', count: null },
    MERGE_REQUESTS_CREATED: { status: 'AVAILABLE', count: null },
    MERGE_REQUESTS_MERGED: { status: 'AVAILABLE', count: null },
  };

  const manageDuoSettingsPath = '/groups/gitlab-org/-/edit#js-gitlab-duo-settings';
  const scanProfilesPath =
    '/groups/gitlab-org/-/security/configuration?tab=automated-triage-and-remediation';

  const createComponent = ({
    namespace = 'project',
    reportType = 'SAST',
    data = {},
    steps = buildSteps(data),
    slots = {},
    features = [],
  } = {}) => {
    wrapper = shallowMountExtended(AgenticAdoptionFunnelChart, {
      propsData: {
        namespace,
        reportType,
        steps,
        features,
      },
      slots,
      provide: {
        manageDuoSettingsPath,
        scanProfilesPath,
      },
    });
  };

  const findChart = () => wrapper.findComponent(GlChart);
  const findStages = () => wrapper.findAllComponents(AgenticAdoptionFunnelStage);
  const findEmptyStates = () => wrapper.findAllComponents(AgenticAdoptionFunnelEmptyState);
  const findChartArea = () => wrapper.findByTestId('funnel-chart-area');
  const findStageHeaderRow = () => wrapper.findByTestId('funnel-stage-header-row');
  const findEmptyStatesContainer = () => wrapper.findByTestId('funnel-empty-states');
  const findChartOptions = () => findChart().props('options');
  // Empty states are distinguished by their icon: 'false-positive' (FP Detection)
  // and 'merge-request' (Vulnerability Resolution). Returning them in render order
  // asserts both which states are shown and their count.
  const findEmptyStateIcons = () => findEmptyStates().wrappers.map((w) => w.props('icon'));

  beforeEach(() => {
    createComponent();
  });

  describe('stages', () => {
    it('renders a column for each funnel stage', () => {
      expect(findStages()).toHaveLength(4);
    });

    // Keep in sync with the top spacer in agentic_adoption_funnel_curve.vue
    // (asserted in its spec) so the empty-state curve stays aligned with these columns.
    it('sizes the stage-header row to a fixed height', () => {
      expect(findStageHeaderRow().classes()).toContain('gl-basis-13');
    });

    it.each`
      index | count   | title                                     | description
      ${0}  | ${1240} | ${'Critical & High SAST vulnerabilities'} | ${''}
      ${1}  | ${870}  | ${'True positive'}                        | ${'False Positive Detection'}
      ${2}  | ${312}  | ${'Vulnerabilities with AI-created MRs'}  | ${'Vulnerability Resolution'}
      ${3}  | ${100}  | ${'Vulnerabilities fixed'}                | ${'From AI-created MRs'}
    `(
      'renders the count, title and description for stage $index',
      ({ index, count, title, description }) => {
        const stage = findStages().at(index);

        expect(stage.props('count')).toBe(count);
        expect(stage.props('title')).toBe(title);
        expect(stage.props('description')).toBe(description);
      },
    );
  });

  describe('when nothing is detected', () => {
    beforeEach(() => {
      createComponent({
        data: {
          DETECTED: { status: 'AVAILABLE', count: 0 },
          TRUE_POSITIVES: { status: 'AVAILABLE', count: 0 },
          MERGE_REQUESTS_CREATED: { status: 'AVAILABLE', count: 0 },
          MERGE_REQUESTS_MERGED: { status: 'AVAILABLE', count: 0 },
        },
        slots: { 'no-data': '<p data-testid="no-data-content">Nothing detected</p>' },
      });
    });

    it('renders the no-data slot instead of the chart', () => {
      expect(findChart().exists()).toBe(false);
      expect(wrapper.findByTestId('no-data-content').text()).toBe('Nothing detected');
    });

    it('does not render the stage counts', () => {
      expect(findStageHeaderRow().exists()).toBe(false);
      expect(findStages()).toHaveLength(0);
    });
  });

  it('keeps the empty states when nothing is detected', () => {
    createComponent({
      data: {
        ...falsePositiveAndVulnerabilityResolutionDisabled,
        DETECTED: { status: 'AVAILABLE', count: 0 },
      },
    });

    expect(findStageHeaderRow().exists()).toBe(false);
    expect(findEmptyStateIcons()).toEqual(['false-positive', 'merge-request']);
  });

  it('does not render the no-data slot when something is detected', () => {
    createComponent({
      slots: { 'no-data': '<p data-testid="no-data-content">Nothing detected</p>' },
    });

    expect(findChart().exists()).toBe(true);
    expect(wrapper.findByTestId('no-data-content').exists()).toBe(false);
  });

  describe('layout widths', () => {
    it.each([
      {
        scenario: 'all stages are shown',
        data: {},
        chartWidth: 'gl-w-full',
        emptyStatesWidth: null,
      },
      {
        scenario: 'the Vulnerability Resolution empty state is shown',
        data: vulnerabilityResolutionDisabled,
        chartWidth: 'gl-w-2/3',
        emptyStatesWidth: 'gl-w-1/3',
      },
      {
        scenario:
          'the False Positive Detection empty state is shown and Vulnerability Resolution is upstream-disabled',
        data: falsePositiveDisabledResolutionUpstreamDisabled,
        chartWidth: 'gl-w-1/2',
        emptyStatesWidth: 'gl-w-1/2',
      },
      {
        scenario: 'both empty states are shown',
        data: falsePositiveAndVulnerabilityResolutionDisabled,
        chartWidth: 'gl-w-1/3',
        emptyStatesWidth: 'gl-w-2/3',
      },
      {
        scenario: 'all AI stages are available but pending',
        data: allStagesPending,
        chartWidth: 'gl-w-1/2',
        emptyStatesWidth: null,
      },
    ])(
      'sizes the chart and empty states when $scenario',
      ({ data, chartWidth, emptyStatesWidth }) => {
        createComponent({ data });

        expect(findChartArea().classes()).toContain(chartWidth);

        if (emptyStatesWidth) {
          expect(findEmptyStatesContainer().classes()).toContain(emptyStatesWidth);
        } else {
          expect(findEmptyStatesContainer().exists()).toBe(false);
        }
      },
    );
  });

  describe('empty states', () => {
    it.each([
      { scenario: 'all stages are shown', data: {}, expectedIcons: [] },
      {
        scenario: 'only the Vulnerability Resolution stage is disabled',
        data: vulnerabilityResolutionDisabled,
        expectedIcons: ['merge-request'],
      },
      {
        scenario:
          'False Positive Detection is disabled and Vulnerability Resolution is upstream-disabled',
        data: falsePositiveDisabledResolutionUpstreamDisabled,
        expectedIcons: ['false-positive'],
      },
      {
        scenario: 'both False Positive Detection and Vulnerability Resolution are disabled',
        data: falsePositiveAndVulnerabilityResolutionDisabled,
        expectedIcons: ['false-positive', 'merge-request'],
      },
      {
        scenario: 'all AI stages are available but pending',
        data: allStagesPending,
        expectedIcons: [],
      },
    ])('renders the expected empty states when $scenario', ({ data, expectedIcons }) => {
      createComponent({ data });

      expect(findEmptyStateIcons()).toEqual(expectedIcons);
    });

    // The backend decides whether this viewer may enable the step: true only on a project where
    // they have the permission, and always null on a group.
    it.each([true, false])(
      'passes the backend canEnable (%s) through to the empty state',
      (canEnable) => {
        createComponent({
          data: { MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED', canEnable } },
        });

        expect(findEmptyStates().at(0).props('canEnable')).toBe(canEnable);
      },
    );

    it('links the SAST empty states to the GitLab Duo settings', () => {
      createComponent({ data: falsePositiveAndVulnerabilityResolutionDisabled });

      expect(findEmptyStates().wrappers.map((w) => w.props('enablePath'))).toEqual([
        '/groups/gitlab-org/-/edit#js-gitlab-duo-settings',
        '/groups/gitlab-org/-/edit#js-gitlab-duo-settings',
      ]);
    });

    it('renders the empty state as not enableable when the backend does not resolve canEnable', () => {
      createComponent({
        data: { MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED', canEnable: null } },
      });

      expect(findEmptyStates().at(0).props('canEnable')).toBe(false);
    });
  });

  describe('disabled descriptions', () => {
    const findDisabledDescriptions = () =>
      findEmptyStates().wrappers.map((w) => w.props('disabledDescription'));

    const bothStagesDisabled = (status) => ({
      TRUE_POSITIVES: { status, count: null },
      MERGE_REQUESTS_CREATED: { status, count: null },
      MERGE_REQUESTS_MERGED: { status, count: null },
    });

    it.each(['UNAVAILABLE_DISABLED', 'UNAVAILABLE_DUO_DISABLED'])(
      'tells a project viewer who to ask when the stages are %s',
      (status) => {
        createComponent({ namespace: 'project', data: bothStagesDisabled(status) });

        expect(findDisabledDescriptions()).toEqual([
          'Ask someone with the Maintainer or Owner role to turn it on.',
          'Ask someone with the Maintainer or Owner role to turn it on.',
        ]);
      },
    );

    it('points a group viewer at the group Owner when GitLab Duo is disabled', () => {
      createComponent({ namespace: 'group', data: bothStagesDisabled('UNAVAILABLE_DUO_DISABLED') });

      expect(findDisabledDescriptions()).toEqual([
        'Ask a group Owner to turn it on.',
        'Ask a group Owner to turn it on.',
      ]);
    });

    it('points a group viewer at the projects to enable when the features are disabled', () => {
      createComponent({ namespace: 'group', data: bothStagesDisabled('UNAVAILABLE_DISABLED') });

      expect(findDisabledDescriptions()).toEqual([
        'Enable False Positive Detection on at least 1 project in this group.',
        'Enable Vulnerability Resolution on at least 1 project in this group.',
      ]);
    });
  });

  describe('empty state curve ratios', () => {
    it('continues the curve from where the chart ends when true positives are available', () => {
      // Last chart value 870 over 1240 detected vulnerabilities.
      createComponent({ data: { MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED' } } });

      const emptyState = findEmptyStates().at(0);

      expect(emptyState.props('startRatio')).toBe(870 / 1240);
      expect(emptyState.props('endRatio')).toBe(null);
    });

    it('drops the false positive curve and chains the resolution curve when only detected is available', () => {
      createComponent({
        data: {
          TRUE_POSITIVES: { status: 'UNAVAILABLE_DISABLED' },
          MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED' },
        },
      });

      // Last chart value equals detected count, so chartEndRatio is 1.
      const falsePositiveState = findEmptyStates().at(0);
      expect(falsePositiveState.props('startRatio')).toBe(1);
      expect(falsePositiveState.props('endRatio')).toBe(0.4);

      // The resolution curve starts where the false positive curve dropped to.
      const resolutionState = findEmptyStates().at(1);
      expect(resolutionState.props('startRatio')).toBe(0.4);
      expect(resolutionState.props('endRatio')).toBe(null);
    });

    it('uses a zero ratio when there are no detected vulnerabilities (avoids divide-by-zero)', () => {
      createComponent({
        data: {
          DETECTED: { status: 'AVAILABLE', count: 0 },
          TRUE_POSITIVES: { status: 'UNAVAILABLE_DISABLED', count: 0 },
          MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED', count: 0 },
        },
      });

      const falsePositiveState = findEmptyStates().at(0);
      expect(falsePositiveState.props('startRatio')).toBe(0);
      expect(falsePositiveState.props('endRatio')).toBe(0);

      const resolutionState = findEmptyStates().at(1);
      expect(resolutionState.props('startRatio')).toBe(0);
      expect(resolutionState.props('endRatio')).toBe(null);
    });
  });

  describe('chart data', () => {
    it('passes a point per stage plus a duplicated final point so the last stage lands flat', () => {
      const { data } = findChartOptions().series[0];

      expect(data).toEqual([
        ['DETECTED', 1240],
        ['TRUE_POSITIVES', 870],
        ['MERGE_REQUESTS_CREATED', 312],
        ['MERGE_REQUESTS_MERGED', 100],
        ['MERGE_REQUESTS_MERGED_2', 100],
      ]);
    });

    it('omits merge request points and duplicates true positives when merge requests are unavailable', () => {
      createComponent({ data: { MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED' } } });

      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 1240],
        ['TRUE_POSITIVES', 870],
        ['TRUE_POSITIVES_2', 870],
      ]);
    });

    it('only plots detected vulnerabilities when no other stage is available', () => {
      createComponent({
        data: {
          TRUE_POSITIVES: { status: 'UNAVAILABLE_DISABLED' },
          MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED' },
        },
      });

      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 1240],
        ['DETECTED_2', 1240],
      ]);
    });

    it('omits merge request points when Vulnerability Resolution is upstream-disabled by FP being off', () => {
      createComponent({ data: falsePositiveDisabledResolutionUpstreamDisabled });

      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 1240],
        ['DETECTED_2', 1240],
      ]);
    });

    it('only plots detected vulnerabilities when all AI stages are available but pending', () => {
      createComponent({ data: allStagesPending });

      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 1240],
        ['DETECTED_2', 1240],
      ]);
    });

    it('floors small non-zero counts to a minimum plotted height so they stay visible', () => {
      createComponent({
        data: {
          DETECTED: { status: 'AVAILABLE', count: 2000 },
          TRUE_POSITIVES: { status: 'AVAILABLE', count: 850 },
          MERGE_REQUESTS_CREATED: { status: 'AVAILABLE', count: 10 },
          MERGE_REQUESTS_MERGED: { status: 'AVAILABLE', count: 4 },
        },
      });

      // min plotted value is 2000 * 0.07 = 140; the small stages (10, 4) are raised to it.
      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 2000],
        ['TRUE_POSITIVES', 850],
        ['MERGE_REQUESTS_CREATED', 140],
        ['MERGE_REQUESTS_MERGED', 140],
        ['MERGE_REQUESTS_MERGED_2', 140],
      ]);
    });

    it('keeps zero counts at zero', () => {
      createComponent({
        data: {
          DETECTED: { status: 'AVAILABLE', count: 2000 },
          TRUE_POSITIVES: { status: 'AVAILABLE', count: 850 },
          MERGE_REQUESTS_CREATED: { status: 'AVAILABLE', count: 0 },
          MERGE_REQUESTS_MERGED: { status: 'AVAILABLE', count: 0 },
        },
      });

      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 2000],
        ['TRUE_POSITIVES', 850],
        ['MERGE_REQUESTS_CREATED', 0],
        ['MERGE_REQUESTS_MERGED', 0],
        ['MERGE_REQUESTS_MERGED_2', 0],
      ]);
    });
  });

  describe('dividers', () => {
    it('draws a divider between each pair of steps', () => {
      expect(findChartOptions().series[0].markLine.data).toEqual([
        { xAxis: 1 },
        { xAxis: 2 },
        { xAxis: 3 },
      ]);
    });

    it('only draws dividers between the columns in the chart', () => {
      createComponent({ data: vulnerabilityResolutionDisabled });

      expect(findChartOptions().series[0].markLine.data).toEqual([{ xAxis: 1 }]);
    });
  });

  describe('with three steps', () => {
    const threeSteps = (data = {}) =>
      buildSteps(data, ['DETECTED', 'TRUE_POSITIVES', 'MERGE_REQUESTS_CREATED']);

    it('renders a column, a point and a divider per step', () => {
      createComponent({ steps: threeSteps() });

      expect(findStages()).toHaveLength(3);
      expect(findChartArea().classes()).toContain('gl-w-full');
      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 1240],
        ['TRUE_POSITIVES', 870],
        ['MERGE_REQUESTS_CREATED', 312],
        ['MERGE_REQUESTS_CREATED_2', 312],
      ]);
      expect(findChartOptions().series[0].markLine.data).toEqual([{ xAxis: 1 }, { xAxis: 2 }]);
    });

    it('sizes the chart and the empty state when the last step is disabled', () => {
      createComponent({
        steps: threeSteps({ MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED' } }),
      });

      expect(findChartArea().classes()).toContain('gl-w-2/3');
      expect(findEmptyStatesContainer().classes()).toContain('gl-w-1/3');
      expect(findEmptyStateIcons()).toEqual(['merge-request']);
    });
  });

  it('disables chart animations', () => {
    createComponent();

    expect(findChartOptions().animation).toBe(false);
  });

  describe('Secret Detection', () => {
    const secretDetectionData = {
      DETECTED: { status: 'AVAILABLE', count: 120 },
      TRUE_POSITIVES: { status: 'AVAILABLE', count: 80 },
      RESOLVED: { status: 'AVAILABLE', count: 30 },
    };

    const createSecretDetectionComponent = ({ namespace, data = {} } = {}) =>
      createComponent({
        namespace,
        reportType: 'SECRET_DETECTION',
        steps: buildSteps({ ...secretDetectionData, ...data }, Object.keys(secretDetectionData)),
      });

    const findStageProps = () =>
      findStages().wrappers.map((w) => ({
        title: w.props('title'),
        description: w.props('description'),
      }));

    it('renders the Secret Detection steps with their copy', () => {
      createSecretDetectionComponent();

      expect(findStageProps()).toEqual([
        { title: 'Critical & High secrets', description: '' },
        { title: 'True positive', description: 'False Positive Detection' },
        { title: 'Secrets resolved', description: 'Of the true positives' },
      ]);
      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 120],
        ['TRUE_POSITIVES', 80],
        ['RESOLVED', 30],
        ['RESOLVED_2', 30],
      ]);
      expect(findEmptyStates()).toHaveLength(0);
    });

    describe('when False Positive Detection is off', () => {
      const falsePositiveDetectionOff = {
        TRUE_POSITIVES: { status: 'UNAVAILABLE_DISABLED', count: null, canEnable: true },
        RESOLVED: { status: 'UNAVAILABLE_UPSTREAM_DISABLED', count: null },
      };

      it('shows only detected secrets next to a single False Positive Detection card', () => {
        createSecretDetectionComponent({ data: falsePositiveDetectionOff });

        expect(findStages()).toHaveLength(1);
        expect(findChartArea().classes()).toContain('gl-w-1/2');
        expect(findEmptyStatesContainer().classes()).toContain('gl-w-1/2');
        expect(findEmptyStates().at(0).props()).toMatchObject({
          icon: 'false-positive',
          title: 'False Positive Detection turned off',
          description:
            'AI checks whether a detected secret is real, so you know which ones to revoke.',
          canEnable: true,
        });
      });

      it.each`
        namespace    | status                        | disabledDescription
        ${'project'} | ${'UNAVAILABLE_DISABLED'}     | ${'Ask someone with the Maintainer or Owner role to turn it on.'}
        ${'group'}   | ${'UNAVAILABLE_DISABLED'}     | ${'Enable False Positive Detection for secret detection on at least 1 project in this group.'}
        ${'group'}   | ${'UNAVAILABLE_DUO_DISABLED'} | ${'Ask a group Owner to turn it on.'}
      `(
        'tells a $namespace viewer what to do when the step is $status',
        ({ namespace, status, disabledDescription }) => {
          createSecretDetectionComponent({
            namespace,
            data: { ...falsePositiveDetectionOff, TRUE_POSITIVES: { status, count: null } },
          });

          expect(findEmptyStates().at(0).props('disabledDescription')).toBe(disabledDescription);
        },
      );
    });

    it('only plots detected secrets while the AI steps are pending', () => {
      createSecretDetectionComponent({
        data: {
          TRUE_POSITIVES: { status: 'AVAILABLE', count: null },
          RESOLVED: { status: 'AVAILABLE', count: null },
        },
      });

      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 120],
        ['DETECTED_2', 120],
      ]);
      expect(findEmptyStates()).toHaveLength(0);
    });
  });

  describe('Dependency Scanning', () => {
    const dependencyScanningData = {
      DETECTED: { status: 'AVAILABLE', count: 150 },
      MERGE_REQUESTS_CREATED: { status: 'AVAILABLE', count: 90 },
      MERGE_REQUESTS_MERGED: { status: 'AVAILABLE', count: 60 },
    };

    const autoRemediationOff = {
      MERGE_REQUESTS_CREATED: { status: 'UNAVAILABLE_DISABLED', count: null, canEnable: true },
      MERGE_REQUESTS_MERGED: { status: 'UNAVAILABLE_DISABLED', count: null, canEnable: true },
    };

    const createDependencyScanningComponent = ({ namespace, data = {}, features } = {}) =>
      createComponent({
        namespace,
        features,
        reportType: 'DEPENDENCY_SCANNING',
        steps: buildSteps(
          { ...dependencyScanningData, ...data },
          Object.keys(dependencyScanningData),
        ),
      });

    const findStageProps = () =>
      findStages().wrappers.map((w) => ({
        title: w.props('title'),
        description: w.props('description'),
        tooltip: w.props('tooltip'),
      }));

    it('renders the Dependency Scanning steps with their copy', () => {
      createDependencyScanningComponent();

      expect(findStageProps()).toEqual([
        { title: 'Critical & High dependency vulnerabilities', description: '', tooltip: '' },
        {
          title: 'Vulnerabilities with auto-remediation MRs',
          description: '',
          tooltip:
            'Each auto-remediation MR upgrades one package and links only its most severe vulnerability, so it can fix more vulnerabilities than this step counts.',
        },
        {
          title: 'Vulnerabilities fixed',
          description: 'From auto-remediation MRs',
          tooltip: '',
        },
      ]);
      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 150],
        ['MERGE_REQUESTS_CREATED', 90],
        ['MERGE_REQUESTS_MERGED', 60],
        ['MERGE_REQUESTS_MERGED_2', 60],
      ]);
      expect(findEmptyStates()).toHaveLength(0);
    });

    describe('when auto-remediation is off', () => {
      it('shows detected vulnerabilities next to a single auto-remediation card that links to the scan profiles', () => {
        createDependencyScanningComponent({ data: autoRemediationOff });

        expect(findStages()).toHaveLength(1);
        expect(findChartArea().classes()).toContain('gl-w-1/2');
        expect(findEmptyStatesContainer().classes()).toContain('gl-w-1/2');
        expect(findEmptyStates()).toHaveLength(1);
        expect(findEmptyStates().at(0).props()).toMatchObject({
          icon: 'merge-request',
          title: 'Auto-remediation turned off',
          description: 'Automatically open MRs that upgrade vulnerable dependencies.',
          canEnable: true,
          enablePath:
            '/groups/gitlab-org/-/security/configuration?tab=automated-triage-and-remediation',
        });
      });

      it.each`
        namespace    | disabledDescription
        ${'project'} | ${'Ask someone with the Security Manager, Maintainer, or Owner role to turn it on.'}
        ${'group'}   | ${'Enable auto-remediation on at least 1 project in this group.'}
      `('tells a $namespace viewer what to do', ({ namespace, disabledDescription }) => {
        createDependencyScanningComponent({ namespace, data: autoRemediationOff });

        expect(findEmptyStates().at(0).props('disabledDescription')).toBe(disabledDescription);
      });
    });

    describe('breaking-change flow', () => {
      const breakingChanges = (status, canEnable = null) => [
        { name: 'DEPENDENCY_BUMP_BREAKING_CHANGES', status, canEnable },
      ];

      it('says the merge requests include GitLab Duo fixes when the flow is on', () => {
        createDependencyScanningComponent({ features: breakingChanges('AVAILABLE') });

        expect(findStageProps()[1]).toMatchObject({
          title: 'Vulnerabilities with auto-remediation MRs',
          description: 'Includes MRs fixed by GitLab Duo',
        });
        expect(findEmptyStates()).toHaveLength(0);
      });

      describe.each(['UNAVAILABLE_DISABLED', 'UNAVAILABLE_DUO_DISABLED'])('when %s', (status) => {
        beforeEach(() => {
          createDependencyScanningComponent({ features: breakingChanges(status, true) });
        });

        it('shows a card to the right of the chart, one step wide', () => {
          expect(findStages()).toHaveLength(3);
          expect(findChartArea().classes()).toContain('gl-w-3/4');
          expect(findEmptyStatesContainer().classes()).toContain('gl-w-1/4');
          expect(findEmptyStates()).toHaveLength(1);
        });

        it('promotes the flow and links to the GitLab Duo settings', () => {
          expect(findEmptyStates().at(0).props()).toMatchObject({
            icon: 'tanuki-ai',
            title: 'Agentic Breaking Change Resolution turned off',
            description:
              'AI fixes breaking changes in auto-remediation MRs, so they can upgrade to major versions.',
            canEnable: true,
            enablePath: '/groups/gitlab-org/-/edit#js-gitlab-duo-settings',
            showCurve: false,
          });
        });

        it('keeps the step without the GitLab Duo description', () => {
          expect(findStageProps()[1].description).toBe('');
        });
      });

      it.each`
        namespace    | status                        | disabledDescription
        ${'project'} | ${'UNAVAILABLE_DISABLED'}     | ${'Ask someone with the Maintainer or Owner role to turn it on.'}
        ${'group'}   | ${'UNAVAILABLE_DUO_DISABLED'} | ${'Ask a group Owner to turn it on.'}
      `(
        'tells a $namespace viewer who cannot turn it on what to do',
        ({ namespace, status, disabledDescription }) => {
          createDependencyScanningComponent({
            namespace,
            features: breakingChanges(status, false),
          });

          expect(findEmptyStates().at(0).props()).toMatchObject({
            canEnable: false,
            disabledDescription,
          });
        },
      );

      it('shows only the auto-remediation card when auto-remediation is off', () => {
        createDependencyScanningComponent({
          data: autoRemediationOff,
          features: breakingChanges('UNAVAILABLE_UPSTREAM_DISABLED'),
        });

        expect(findEmptyStateIcons()).toEqual(['merge-request']);
      });
    });

    it('only plots detected vulnerabilities while the merge request steps are pending', () => {
      createDependencyScanningComponent({
        data: {
          MERGE_REQUESTS_CREATED: { status: 'AVAILABLE', count: null },
          MERGE_REQUESTS_MERGED: { status: 'AVAILABLE', count: null },
        },
      });

      expect(findChartOptions().series[0].data).toEqual([
        ['DETECTED', 150],
        ['DETECTED_2', 150],
      ]);
      expect(findEmptyStates()).toHaveLength(0);
    });
  });

  it('skips steps that have no copy for the report type', () => {
    createComponent({
      steps: [
        ...buildSteps(),
        { key: 'RESOLVED', status: 'AVAILABLE', count: 50, canEnable: null },
      ],
    });

    expect(findStages()).toHaveLength(4);
  });

  it('renders nothing for a report type that has no copy', () => {
    createComponent({ reportType: 'DAST' });

    expect(findChartArea().exists()).toBe(false);
    expect(findChart().exists()).toBe(false);
  });
});
