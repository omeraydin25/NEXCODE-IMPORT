import { GlAvatarLabeled, GlButton, GlKeysetPagination } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import CandidateDetail from '~/ml/experiment_tracking/routes/candidates/show/candidate_detail.vue';
import { newCandidate } from 'jest/ml/model_registry/mock_data';
import PackageFiles from '~/packages_and_registries/package_registry/components/details/package_files.vue';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { copyToClipboard } from '~/lib/utils/copy_to_clipboard';
import { createAlert } from '~/alert';
import getCandidateLatestMetricsQuery from '~/ml/experiment_tracking/graphql/queries/get_candidate_latest_metrics.query.graphql';

jest.mock('~/lib/utils/copy_to_clipboard');
jest.mock('~/alert');

Vue.use(VueApollo);

describe('ml/experiment_tracking/routes/candidates/show/candidate_detail.vue', () => {
  let wrapper;

  const defaultProps = {
    candidate: newCandidate(),
  };

  const latestMetricsResponse = ({ nodes, hasNextPage = false, endCursor = null }) => ({
    data: {
      mlCandidate: {
        __typename: 'MlCandidate',
        id: 'gid://gitlab/Ml::Candidate/1',
        latestMetrics: {
          __typename: 'MlCandidateLatestMetricConnection',
          nodes: nodes.map(({ name, history }) => ({
            __typename: 'MlCandidateLatestMetric',
            id: `gid://gitlab/Ml::CandidateMetric/${name}`,
            name,
            history: history.map(([step, value]) => ({
              __typename: 'MlCandidateMetric',
              id: `gid://gitlab/Ml::CandidateMetric/${name}-${step}`,
              step,
              value,
            })),
          })),
          pageInfo: { __typename: 'PageInfo', hasNextPage, endCursor },
        },
      },
    },
  });

  const firstPage = latestMetricsResponse({
    nodes: [
      {
        name: 'Accuracy',
        history: [
          [2, 0.98],
          [1, 0.97],
        ],
      },
      { name: 'Loss', history: [[0, 0.5]] },
    ],
    hasNextPage: true,
    endCursor: 'TG9zcw==',
  });
  const secondPage = latestMetricsResponse({ nodes: [{ name: 'Recall', history: [[5, 0.4]] }] });

  let latestMetricsHandler;

  const createWrapper = (
    props = {},
    mountFn = mountExtended,
    { paginatedMetrics = false } = {},
  ) => {
    const apolloProvider = createMockApollo([
      [getCandidateLatestMetricsQuery, latestMetricsHandler],
    ]);
    return mountFn(CandidateDetail, {
      apolloProvider,
      propsData: {
        ...defaultProps,
        ...props,
      },
      provide: {
        glFeatures: { mlCandidateMetricsPagination: paginatedMetrics },
      },
    });
  };

  beforeEach(() => {
    latestMetricsHandler = jest.fn().mockResolvedValue(firstPage);
  });

  const findArtifactsTab = () => wrapper.findByTestId('artifacts');
  const findAllTabs = () => wrapper.findAll('.gl-tab-nav-item');
  const findMetricsTab = () => wrapper.findByTestId('metrics');
  const findMlflowIdButton = () => wrapper.findComponent(GlButton);
  const findMetricsTable = () => wrapper.findComponentByTestId('metrics-table');
  const findMetricsTruncatedAlert = () => wrapper.findComponentByTestId('metrics-truncated-alert');
  const findMetadata = () => wrapper.findByTestId('metadata');
  const findMlflowRunId = () => wrapper.findByTestId('mlflow-run-id');
  const findCiJobPathLink = () => wrapper.findByTestId('ci-job-path');
  const findPackageFiles = () => wrapper.findComponent(PackageFiles);
  const findAvatarLabeled = () => wrapper.findComponent(GlAvatarLabeled);
  const findParametersSection = () => wrapper.findByTestId('parameters');
  const findParametersTable = () => wrapper.findComponentByTestId('parameters-table');
  const findCiSection = () => wrapper.findByTestId('ci');
  const findMetricsPagination = () => findMetricsTab().findComponent(GlKeysetPagination);
  const findMetricsLoadingIcon = () => wrapper.findComponentByTestId('metrics-loading-icon');

  describe('Basic rendering', () => {
    beforeEach(() => {
      wrapper = createWrapper();
    });

    it('renders all three tabs', () => {
      const tabs = findAllTabs();
      expect(tabs.at(0).text()).toBe('Details & Metadata');
      expect(tabs.at(1).text()).toBe('Artifacts');
      expect(tabs.at(2).text()).toBe('Performance');
    });

    it('displays MLflow run ID', () => {
      expect(findMlflowRunId().text()).toBe('abcdefg');
    });

    it('renders metadata section', () => {
      expect(findMetadata().text()).toContain('FileName');
      expect(findMetadata().text()).toContain('test.py');
    });
  });

  describe('Parameters section', () => {
    beforeEach(() => {
      wrapper = createWrapper();
    });

    it('renders parameters table when parameters exist', () => {
      expect(findParametersSection().text()).toContain('Parameters');
    });

    it('renders metrics table with correct columns', () => {
      const fields = findParametersTable().props('fields');
      expect(fields.map((e) => e.label)).toEqual(['Name', 'Value']);
    });

    it('formats metrics data correctly', () => {
      expect(findParametersTable().props('items')).toEqual([
        { name: 'Algorithm', value: 'Decision Tree' },
        { name: 'MaxDepth', value: '3' },
      ]);
    });

    it('shows no parameters message when parameters are empty', () => {
      wrapper = createWrapper({
        candidate: {
          ...defaultProps.candidate,
          params: [],
        },
      });
      expect(findParametersSection().text()).toContain('No logged parameters');
    });
  });

  describe('CI information section', () => {
    it('renders CI job information when available', () => {
      wrapper = createWrapper();
      expect(findCiJobPathLink().text()).toContain('test');
    });

    it('renders user information when available', () => {
      wrapper = createWrapper();
      expect(findAvatarLabeled().text()).toContain('CI User');
    });

    it('shows no CI message when CI information is missing', () => {
      wrapper = createWrapper({
        candidate: {
          ...defaultProps.candidate,
          info: { ...defaultProps.candidate.info, ciJob: null },
        },
      });
      expect(findCiSection().text()).toContain('Run not linked to a CI build');
    });
  });

  describe('Metrics table', () => {
    beforeEach(() => {
      wrapper = createWrapper();
    });

    it('renders metrics table with correct columns', () => {
      const fields = findMetricsTable().props('fields');
      expect(fields.map((e) => e.label)).toEqual([
        'Metric',
        'Step 0',
        'Step 1',
        'Step 2',
        'Step 3',
      ]);
    });

    it('formats metrics data correctly', () => {
      expect(findMetricsTable().props('items')).toContainEqual({
        name: 'Accuracy',
        1: '.99',
        2: '.98',
        3: '.97',
      });
    });

    it('shows no metrics message when metrics are empty', () => {
      wrapper = createWrapper({
        candidate: {
          ...defaultProps.candidate,
          metrics: [],
        },
      });
      expect(findMetricsTab().text()).toContain('No logged metrics');
    });

    it('handles null steps', () => {
      wrapper = createWrapper({
        candidate: {
          ...defaultProps.candidate,
          metrics: [{ name: 'AUC', value: '.55', step: undefined }],
        },
      });
      const fields = findMetricsTable().props('fields');
      expect(fields.map((e) => e.label)).toEqual(['Metric']);
      expect(findMetricsTab().text()).toContain('AUC');
    });

    it('renders only the logged steps when steps have gaps', () => {
      wrapper = createWrapper({
        candidate: {
          ...defaultProps.candidate,
          metrics: [
            { name: 'Loss', value: '.2', step: 2000000000 },
            { name: 'Loss', value: '.9', step: 0 },
          ],
        },
      });
      const fields = findMetricsTable().props('fields');
      expect(fields.map((e) => e.label)).toEqual(['Metric', 'Step 0', 'Step 2000000000']);
    });

    it('does not show the truncation alert', () => {
      expect(findMetricsTruncatedAlert().exists()).toBe(false);
    });

    it('does not load the metrics through GraphQL', () => {
      expect(latestMetricsHandler).not.toHaveBeenCalled();
      expect(findMetricsPagination().exists()).toBe(false);
    });

    describe('when the metrics are truncated', () => {
      beforeEach(() => {
        wrapper = createWrapper({
          candidate: {
            ...defaultProps.candidate,
            metricsTruncated: true,
            metrics: [
              { name: 'Accuracy', value: '.98', step: 998 },
              { name: 'Loss', value: '.2', step: 998 },
              { name: 'Accuracy', value: '.99', step: 999 },
              { name: 'Test', value: '.9', step: 0 },
              { name: 'AUC', value: '.55', step: null },
            ],
          },
        });
      });

      it('renders only the logged steps', () => {
        const fields = findMetricsTable().props('fields');
        expect(fields.map((e) => e.label)).toEqual(['Metric', 'Step 0', 'Step 998', 'Step 999']);
      });

      it('shows an info alert that the table leaves out values', () => {
        expect(findMetricsTruncatedAlert().props('variant')).toBe('info');
        expect(findMetricsTruncatedAlert().text()).toBe(
          'This run has more metric values than the page can show. The table shows the most recently logged values.',
        );
      });
    });
  });

  describe('when the ml_candidate_metrics_pagination feature flag is enabled', () => {
    const createPaginatedWrapper = (props = {}) =>
      createWrapper(
        {
          candidate: { ...defaultProps.candidate, metrics: null, metricsTruncated: null, ...props },
        },
        mountExtended,
        { paginatedMetrics: true },
      );

    it('shows a loading icon while the first page loads', () => {
      wrapper = createPaginatedWrapper();

      expect(findMetricsLoadingIcon().exists()).toBe(true);
      expect(findMetricsTable().exists()).toBe(false);
    });

    describe('when the first page loads', () => {
      beforeEach(async () => {
        wrapper = createPaginatedWrapper();
        await waitForPromises();
      });

      it('requests the first page of the run', () => {
        expect(latestMetricsHandler).toHaveBeenCalledWith({
          id: 'gid://gitlab/Ml::Candidate/1',
          after: null,
        });
      });

      it('renders a row per metric and a column per logged step', () => {
        expect(
          findMetricsTable()
            .props('fields')
            .map((e) => e.label),
        ).toEqual(['Metric', 'Step 0', 'Step 1', 'Step 2']);
        expect(findMetricsTable().props('items')).toEqual([
          { name: 'Accuracy', 1: 0.97, 2: 0.98 },
          { name: 'Loss', 0: 0.5 },
        ]);
      });

      it('does not show the truncation alert', () => {
        expect(findMetricsTruncatedAlert().exists()).toBe(false);
      });

      it('loads the next page with the end cursor, and goes back to the first page', async () => {
        latestMetricsHandler.mockResolvedValueOnce(secondPage);

        expect(findMetricsPagination().props()).toMatchObject({
          hasNextPage: true,
          hasPreviousPage: false,
        });

        findMetricsPagination().vm.$emit('next');
        await waitForPromises();

        expect(latestMetricsHandler).toHaveBeenLastCalledWith({
          id: 'gid://gitlab/Ml::Candidate/1',
          after: 'TG9zcw==',
        });
        expect(findMetricsTable().props('items')).toEqual([{ name: 'Recall', 5: 0.4 }]);
        expect(findMetricsPagination().props()).toMatchObject({
          hasNextPage: false,
          hasPreviousPage: true,
        });

        findMetricsPagination().vm.$emit('prev');
        await waitForPromises();

        expect(
          findMetricsTable()
            .props('items')
            .map(({ name }) => name),
        ).toEqual(['Accuracy', 'Loss']);
      });
    });

    it('shows the newest value when a metric has several values at one step', async () => {
      latestMetricsHandler.mockResolvedValue(
        latestMetricsResponse({
          nodes: [
            {
              name: 'Loss',
              history: [
                [0, 0.2],
                [0, 0.9],
              ],
            },
          ],
        }),
      );
      wrapper = createPaginatedWrapper();
      await waitForPromises();

      expect(findMetricsTable().props('items')).toEqual([{ name: 'Loss', 0: 0.2 }]);
    });

    it('shows the no metrics message when the run has no metrics', async () => {
      latestMetricsHandler.mockResolvedValue(latestMetricsResponse({ nodes: [] }));
      wrapper = createPaginatedWrapper();
      await waitForPromises();

      expect(findMetricsTab().text()).toContain('No logged metrics');
    });

    it('shows an alert when the metrics fail to load', async () => {
      latestMetricsHandler.mockRejectedValue(new Error('GraphQL error'));
      wrapper = createPaginatedWrapper();
      await waitForPromises();

      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message: 'Failed to load the metrics of the run.' }),
      );
    });
  });

  describe('MLflow ID copy button', () => {
    beforeEach(() => {
      wrapper = createWrapper();
    });

    it('copies MLflow ID to clipboard when clicked', async () => {
      await findMlflowIdButton().vm.$emit('click');
      expect(copyToClipboard).toHaveBeenCalledWith('abcdefg');
    });
  });

  describe('Artifacts tab', () => {
    it('renders files', () => {
      wrapper = createWrapper({});
      expect(findPackageFiles().props()).toEqual({
        packageId: 'gid://gitlab/Packages::Package/12',
        projectPath: 'some/project',
        packageType: 'ml_model',
        canDelete: false,
        deleteAllFiles: false,
      });
    });

    it('shows no artifacts message when artifact path is missing', () => {
      wrapper = createWrapper({
        candidate: {
          ...defaultProps.candidate,
          info: { ...defaultProps.candidate.info, pathToArtifact: null },
        },
      });
      expect(findArtifactsTab().text()).toContain('No logged artifacts');
    });
  });
});
