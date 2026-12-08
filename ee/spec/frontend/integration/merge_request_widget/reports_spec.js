import { getText, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import {
  findExposedArtifacts,
  findInDeployment,
  findTestSummary,
  mountMergeRequestWidget,
} from './test_setup';

const TEST_SUMMARY_PARSING = 'Test summary results are being parsed';

const findParsedTestSummary = () => {
  const summary = findTestSummary();

  return summary && getText(summary) !== TEST_SUMMARY_PARSING ? summary : null;
};

describe('Merge request widget reports', () => {
  describe('when the exposed artifacts have been parsed', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('EXPOSED_ARTIFACTS');
      await waitForElement(() => {
        const artifacts = findExposedArtifacts();

        return artifacts && getText(artifacts) !== 'Loading artifacts' ? artifacts : null;
      });
    });

    it('shows the parsed results', () => {
      expect(getText(findExposedArtifacts())).toBe('View exposed artifact');
    });
  });

  describe('when the pipeline has no exposed artifacts', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('DEPLOYED');
      await waitForElement(() => findInDeployment('review-app-link'));
    });

    it('does not show the exposed artifacts', () => {
      expect(findExposedArtifacts()).toBe(null);
    });
  });

  describe('when the JUnit XML is corrupted', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('CORRUPTED_TEST_REPORT');
      await waitForElement(findParsedTestSummary);
    });

    it('shows the error state', () => {
      expect(getText(findTestSummary())).toBe('Test summary failed to load results');
    });
  });

  describe('when the test report has failures', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('TEST_REPORT_FAILURES');
      await waitForElement(findParsedTestSummary);
    });

    it('shows the parsed results', () => {
      expect(getText(findTestSummary())).toBe('Test summary: 2 failed, 4 total tests');
    });
  });
});
