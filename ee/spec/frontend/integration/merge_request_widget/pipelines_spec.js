import { getText, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import { RECORDINGS } from './fixture_variants/merge_request_widget';
import {
  findPipelineCoverage,
  findPipelineDetails,
  findPipelineInfo,
  mountMergeRequestWidget,
} from './test_setup';

describe('Merge request widget pipelines', () => {
  describe('when the head pipeline is a branch pipeline', () => {
    const { pipeline } = RECORDINGS.PENDING_PIPELINE.cachedWidget;

    setupBeforeEach(async () => {
      mountMergeRequestWidget('PENDING_PIPELINE');
      await waitForElement(findPipelineInfo);
    });

    it('shows head pipeline information', () => {
      expect(getText(findPipelineInfo())).toContain(`Pipeline #${pipeline.id} pending`);
      expect(getText(findPipelineDetails())).toContain(
        `Pipeline pending for ${pipeline.commit.short_id} on feature`,
      );
    });
  });

  describe.each`
    description                                                  | state                                  | eventType
    ${'a detached merge request pipeline'}                       | ${'DETACHED_PIPELINE'}                 | ${'Merge request pipeline'}
    ${'a detached merge request pipeline from a forked project'} | ${'DETACHED_PIPELINE_FROM_FORK'}       | ${'Merge request pipeline'}
    ${'a merged results pipeline'}                               | ${'MERGED_RESULTS_PIPELINE'}           | ${'Merged results pipeline'}
    ${'a merged results pipeline from a forked project'}         | ${'MERGED_RESULTS_PIPELINE_FROM_FORK'} | ${'Merged results pipeline'}
  `('when the head pipeline is $description', ({ state, eventType }) => {
    const { pipeline } = RECORDINGS[state].cachedWidget;

    setupBeforeEach(async () => {
      mountMergeRequestWidget(state);
      await waitForElement(findPipelineInfo);
    });

    it('shows head pipeline information', () => {
      expect(getText(findPipelineInfo())).toContain(`${eventType} #${pipeline.id} pending`);
      expect(getText(findPipelineDetails())).toContain(
        `${eventType} pending for ${pipeline.commit.short_id}`,
      );
    });
  });

  describe('when the pipeline has code coverage', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('COVERAGE');
      await waitForElement(findPipelineCoverage);
    });

    it('shows the coverage', () => {
      expect(getText(findPipelineCoverage())).toContain('Test coverage 99.90%');
    });
  });
});
