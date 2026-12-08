import { setUserSession } from 'ee_jest/integration/helpers/setup_utils';
import { getText, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import {
  findBranchItem,
  findBranchesDropdownToggle,
  findCherryPickButton,
  findDeleteSourceBranchCheckbox,
  findDeployment,
  findInDeployment,
  findMergeButton,
  findMergeCheck,
  findMergeChecks,
  findMergeError,
  findMergeImmediatelyButton,
  findMergeImmediatelyDropdown,
  findMergeImmediatelyToggle,
  findMergingState,
  findPipelineMonitoringMessage,
  findPipelineStatusIcon,
  mountCherryPickModal,
  mountMergeRequestWidget,
} from './test_setup';

const CANNOT_MERGE_MESSAGE = 'Ready to merge by members who can write to the target branch.';

describe('Merge request widget merge states', () => {
  describe('when the pipeline deployed to an environment', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('DEPLOYED');
      await waitForElement(() => findInDeployment('review-app-link'));
      await waitForElement(findMergeButton);
    });

    it('shows the environments link', () => {
      expect(getText(findDeployment())).toContain('Deployed to');
      expect(findInDeployment('deployment-environment-name').getAttribute('title')).toBe(
        'review/feature',
      );
      expect(findInDeployment('review-app-link').getAttribute('href')).toBe(
        'https://review-feature.example.com',
      );
    });

    it('shows an enabled Merge button', () => {
      expect(getText(findMergeButton())).toBe('Merge');
      expect(findMergeButton().hasAttribute('aria-disabled')).toBe(false);
    });
  });

  describe('when the project uses an external CI service', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('EXTERNAL_CI');
      await waitForElement(findMergeButton);
    });

    it('shows the Merge… button while waiting for the CI status', () => {
      expect(getText(findMergeButton())).toBe('Merge…');
    });
  });

  describe('when the pipeline is pending', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('PENDING_PIPELINE');
      await waitForElement(findMergeButton);
    });

    it('shows the Set to auto-merge button', () => {
      expect(getText(findMergeButton())).toBe('Set to auto-merge');
    });

    it('shows the Merge immediately option', async () => {
      (await waitForElement(findMergeImmediatelyToggle)).click();
      await waitForElement(() =>
        findMergeImmediatelyToggle().getAttribute('aria-expanded') === 'true'
          ? findMergeImmediatelyButton()
          : null,
      );

      expect(getText(findMergeImmediatelyButton())).toBe('Merge immediately');
    });
  });

  describe('when the pipeline status is failed', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('FAILED_PIPELINE');
      await waitForElement(findMergeButton);
    });

    it('shows the Merge… button', () => {
      expect(getText(findMergeButton())).toBe('Merge…');
    });
  });

  describe('when the pipeline has no status yet', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('CREATED_PIPELINE');
      await waitForElement(findPipelineMonitoringMessage);
    });

    it('shows the pipeline loading state', () => {
      expect(getText(findPipelineMonitoringMessage())).toBe('Checking pipeline status.');
    });
  });

  describe('when a signed-out visitor cannot see the pipeline', () => {
    setupBeforeEach(async () => {
      setUserSession(false);
      mountMergeRequestWidget('SIGNED_OUT_HIDDEN_PIPELINE');
      await waitForElement(findPipelineMonitoringMessage);
    });

    it('shows the pipeline loading state', () => {
      expect(getText(findPipelineMonitoringMessage())).toBe('Checking pipeline status.');
    });
  });

  describe('when the project does not have CI enabled', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('BASE');
      await waitForElement(findMergeButton);
    });

    it('shows the Merge button', () => {
      expect(getText(findMergeButton())).toBe('Merge');
    });
  });

  describe('when pipelines must succeed', () => {
    describe('when the project has no CI', () => {
      setupBeforeEach(async () => {
        mountMergeRequestWidget('MUST_SUCCEED_WITHOUT_CI');
        await waitForElement(findMergeButton);
        await waitForElement(() => findMergeCheck('Pipeline must succeed.'));
      });

      it('shows the Set to auto-merge button', () => {
        expect(getText(findMergeButton())).toBe('Set to auto-merge');
      });

      it('shows the failed pipeline check', () => {
        expect(getText(findMergeChecks())).toContain('Merge blocked: 1 check failed');
      });
    });

    describe('when the pipeline is blocked', () => {
      setupBeforeEach(async () => {
        mountMergeRequestWidget('BLOCKED_PIPELINE');
        await waitForElement(() => findMergeCheck('Pipeline must succeed.'));
      });

      it('shows information about blocked pipeline', () => {
        expect(getText(findMergeChecks())).toContain('Merge blocked: 1 check failed');
        expect(findPipelineStatusIcon('status_manual_borderless-icon')).not.toBe(null);
      });
    });

    describe.each`
      status        | state
      ${'failed'}   | ${'FAILED_PIPELINE_MUST_SUCCEED'}
      ${'canceled'} | ${'CANCELED_PIPELINE_MUST_SUCCEED'}
      ${'skipped'}  | ${'SKIPPED_PIPELINE_MUST_SUCCEED'}
    `('when the pipeline status is $status', ({ state }) => {
      setupBeforeEach(async () => {
        mountMergeRequestWidget(state);
        await waitForElement(() => findMergeCheck('Pipeline must succeed.'));
        await waitForElement(findMergeButton);
      });

      it('shows the Set to auto-merge button', () => {
        expect(getText(findMergeButton())).toBe('Set to auto-merge');
      });

      it('shows the failed pipeline check', () => {
        expect(getText(findMergeChecks())).toContain('Merge blocked: 1 check failed');
      });
    });

    describe('when the pipeline status is success', () => {
      setupBeforeEach(async () => {
        mountMergeRequestWidget('SUCCESS_PIPELINE_MUST_SUCCEED');
        await waitForElement(findMergeButton);
      });

      it('shows the Merge button', () => {
        expect(getText(findMergeButton())).toBe('Merge');
      });
    });

    describe('when the pipeline status is running', () => {
      setupBeforeEach(async () => {
        mountMergeRequestWidget('RUNNING_PIPELINE_MUST_SUCCEED');
        await waitForElement(() => findMergeCheck('Pipeline must succeed.'));
        await waitForElement(findMergeButton);
      });

      it('shows the Set to auto-merge button', () => {
        expect(getText(findMergeButton())).toBe('Set to auto-merge');
      });

      it('does not show the Merge immediately option', () => {
        expect(findMergeImmediatelyDropdown()).toBe(null);
      });
    });
  });
  describe('when auto-merge failed', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('AUTO_MERGE_FAILED');
      await waitForElement(findMergeError);
    });

    it('shows information about the merge error', () => {
      expect(getText(findMergeError())).toContain('Something went wrong. Try again.');
    });
  });

  describe('when fast-forward merge is not possible', () => {
    describe('when automatic rebase is on', () => {
      setupBeforeEach(async () => {
        mountMergeRequestWidget('FAST_FORWARD_WITH_AUTOMATIC_REBASE');
        await waitForElement(() => findMergeCheck('Merge conflicts must be resolved.'));
      });

      it('does not show the rebase error', () => {
        expect(findMergeCheck('Fast forward merge is not possible.')).toBe(null);
      });
    });

    describe('when automatic rebase is off', () => {
      setupBeforeEach(async () => {
        mountMergeRequestWidget('FAST_FORWARD_WITHOUT_AUTOMATIC_REBASE');
        await waitForElement(() => findMergeCheck('Fast forward merge is not possible.'));
      });

      it('shows the rebase error', () => {
        expect(getText(findMergeCheck('Fast forward merge is not possible.'))).toContain(
          'Please rebase.',
        );
      });
    });
  });

  describe('when a maintainer views a merge request from a fork', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('FORK_MAINTAINER');
      await waitForElement(findMergeButton);
    });

    it('can merge but cannot delete the source branch', () => {
      expect(findMergeButton().hasAttribute('aria-disabled')).toBe(false);
      expect(findDeleteSourceBranchCheckbox()).toBe(null);
    });
  });

  describe('when a developer who cannot merge views a merge request from a fork', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('FORK_DEVELOPER');
      await waitForElement(() => {
        const checks = findMergeChecks();

        return checks && getText(checks).includes(CANNOT_MERGE_MESSAGE) ? checks : null;
      });
    });

    it('cannot merge or delete the source branch', () => {
      expect(findMergeButton()).toBe(null);
      expect(findDeleteSourceBranchCheckbox()).toBe(null);
    });
  });

  describe('when the merge request is already merged', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('MERGED');
      mountCherryPickModal();
      await waitForElement(findCherryPickButton);
    });

    it('opens the cherry-pick modal and loads the branches list', async () => {
      findCherryPickButton().click();
      (await waitForElement(findBranchesDropdownToggle)).click();

      await waitForElement(() => findBranchItem('feature'));
      expect(findBranchesDropdownToggle().getAttribute('aria-expanded')).toBe('true');
    });
  });

  describe('when the merge is in progress', () => {
    setupBeforeEach(async () => {
      mountMergeRequestWidget('MERGING');
      await waitForElement(findMergingState);
    });

    it('shows Merging state', () => {
      expect(getText(findMergingState())).toContain('Merging!');
      expect(findMergeButton()).toBe(null);
    });
  });
});
