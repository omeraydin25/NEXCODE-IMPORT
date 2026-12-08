import { GlSkeletonLoader, GlEmptyState } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import TEST_RUNS_EMPTY_STATE_SVG from '@gitlab/svgs/dist/illustrations/empty-state/empty-pipeline-md.svg?url';
import mockProjectQualityResponse from 'test_fixtures/graphql/project_quality_summary/graphql/queries/get_project_quality.query.graphql.json';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { mountExtended } from 'helpers/vue_test_utils_helper';

import ProjectQualitySummary from 'ee/project_quality_summary/app.vue';
import getProjectQuality from 'ee/project_quality_summary/graphql/queries/get_project_quality.query.graphql';
import { i18n } from 'ee/project_quality_summary/constants';

jest.mock('~/alert');

Vue.use(VueApollo);

describe('Project quality summary app component', () => {
  let wrapper;

  const findTestRunsLink = () => wrapper.findByTestId('test-runs-link');
  const findTestRunsStat = (index) => wrapper.findAllByTestId('test-runs-stat').at(index);
  const findCodeQualityLink = () => wrapper.findByTestId('code-quality-link');
  const findCodeQualityStat = (index) =>
    wrapper.findAllComponentsByTestId('code-quality-stat').at(index);
  const findCoverageLink = () => wrapper.findByTestId('coverage-link');
  const findCoverageStat = () => wrapper.findByTestId('coverage-stat');

  const coverageChartPath = 'coverage/chart/path';
  const { id: pipelineGraphQLId, coverage } =
    mockProjectQualityResponse.data.project.pipelines.nodes[0];
  const pipelineId = getIdFromGraphQLId(pipelineGraphQLId);

  const createComponent = (
    mockReturnValue = jest.fn().mockResolvedValue(mockProjectQualityResponse),
  ) => {
    const apolloProvider = createMockApollo([[getProjectQuality, mockReturnValue]]);

    wrapper = mountExtended(ProjectQualitySummary, {
      apolloProvider,
      provide: {
        projectPath: 'project-path',
        coverageChartPath,
        defaultBranch: 'main',
      },
    });
  };

  describe('when loading', () => {
    beforeEach(() => {
      createComponent(jest.fn().mockReturnValueOnce(new Promise(() => {})));
    });

    it('shows a loading state', () => {
      expect(wrapper.findComponent(GlSkeletonLoader).exists()).toBe(true);
    });
  });

  describe('on error', () => {
    beforeEach(async () => {
      createComponent(jest.fn().mockRejectedValueOnce(new Error('Error!')));
      await waitForPromises();
    });

    it('shows an alert message', () => {
      expect(createAlert).toHaveBeenCalled();
    });
  });

  describe('with data', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    describe('test runs card', () => {
      it('shows a link to the full report', () => {
        expect(findTestRunsLink().attributes('href')).toBe(
          `/project-path/-/pipelines/${pipelineId}/test_report`,
        );
      });

      it('shows the percentage of tests that passed', () => {
        const passedStat = findTestRunsStat(0).text();
        expect(passedStat).toContain('Passed');
        expect(passedStat).toContain(' 50%');
      });

      it('shows the percentage of tests that failed', () => {
        const failedStat = findTestRunsStat(1).text();

        expect(failedStat).toContain('Failed');
        expect(failedStat).toContain(' 0%');
      });

      it('shows the percentage of tests that were skipped', () => {
        const skippedStat = findTestRunsStat(2).text();

        expect(skippedStat).toContain('Skipped');
        expect(skippedStat).toContain(' 0%');
      });
    });

    describe('code quality card', () => {
      it('shows a link to the full report', () => {
        expect(findCodeQualityLink().attributes('href')).toBe(
          `/project-path/-/pipelines/${pipelineId}/codequality_report`,
        );
      });

      it('shows the number of violations found', () => {
        const countStat = findCodeQualityStat(0);

        expect(countStat.props().title).toBe('Violations found');
        expect(countStat.props().value).toBe(3);
      });

      it('shows the number of blocker level violations found', () => {
        const blockerStat = findCodeQualityStat(1);

        expect(blockerStat.props().title).toBe('Blocker');
        expect(blockerStat.props().value).toBe(0);
      });

      it('shows the percentage of tests that were skipped', () => {
        const criticalStat = findCodeQualityStat(2);

        expect(criticalStat.props().title).toBe('Critical');
        expect(criticalStat.props().value).toBe(0);
      });
    });

    describe('test coverage card', () => {
      it('shows a link to coverage charts', () => {
        expect(findCoverageLink().attributes('href')).toBe(coverageChartPath);
      });

      it('shows the coverage percentage', () => {
        expect(findCoverageStat().text()).toContain(`${coverage}%`);
      });
    });
  });

  describe('without data', () => {
    beforeEach(async () => {
      createComponent(jest.fn().mockResolvedValue([]));
      await waitForPromises();
    });

    it('shows a test runs empty state', () => {
      const emptyState = wrapper.findComponent(GlEmptyState);

      expect(emptyState.exists()).toBe(true);
      expect(emptyState.text()).toContain(i18n.testRuns.title);
      expect(emptyState.text()).toContain(i18n.testRuns.emptyStateDescription);
      expect(emptyState.text()).toContain(i18n.testRuns.emptyStateLink);

      expect(wrapper.findComponent(GlEmptyState).props('svgPath')).toBe(TEST_RUNS_EMPTY_STATE_SVG);
    });
  });
});
