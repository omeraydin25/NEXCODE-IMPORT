import productionReporterPage from 'test_fixtures/environments/integration/environment_production_reporter.html';
import protectedPage from 'test_fixtures/environments/integration/environment_protected.html';
import retiredPage from 'test_fixtures/environments/integration/environment_retired.html';
import production from 'test_fixtures/graphql/environments/integration/get_environment_details_production.query.graphql.json';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { getText, waitAndClick, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import {
  findActionsButton,
  findAutoStopInfo,
  findDeploymentCommitSha,
  findDeploymentHistoryEmptyState,
  findDeploymentJobLink,
  findDeploymentRow,
  findDeploymentRows,
  findHeaderExternalUrlButton,
  findHeaderStopButton,
  findManualActions,
  findRollbackButton,
  mountEnvironmentDetails,
} from './test_setup';

const { environment } = production.data.project;
const deployments = environment.deployments.nodes;
const deploymentWithStatus = (status) => deployments.find((d) => d.status === status);
const [, , latestDeployment, previousDeployment, apiDeployment] = deployments;
const jobLabel = ({ job }) => `${job.name} (#${getIdFromGraphQLId(job.id)})`;

describe('Environment details page', () => {
  describe('as a developer', () => {
    setupBeforeEach(async () => {
      await mountEnvironmentDetails();

      await waitForElement(() => findDeploymentRow(latestDeployment.iid));
    });

    it('shows the auto stop info', () => {
      expect(getText(findAutoStopInfo())).toContain('Auto stops');
    });

    it('shows an external link button', () => {
      expect(findHeaderExternalUrlButton().getAttribute('href')).toBe(
        'https://production.example.com',
      );
    });

    it('shows the stop button', () => {
      expect(findHeaderStopButton()).not.toBe(null);
    });

    it.each(['SUCCESS', 'RUNNING', 'FAILED'])('shows the job of the %s deployment', (status) => {
      const deployment = deploymentWithStatus(status);
      const link = findDeploymentJobLink(findDeploymentRow(deployment.iid), jobLabel(deployment));

      expect(link.getAttribute('href')).toBe(deployment.job.webPath);
    });

    it('shows the re-deploy button on the latest deployment', () => {
      expect(
        findRollbackButton(findDeploymentRow(latestDeployment.iid)).getAttribute('aria-label'),
      ).toBe('Re-deploy to environment');
    });

    it('shows the rollback button on the previous deployment', () => {
      expect(
        findRollbackButton(findDeploymentRow(previousDeployment.iid)).getAttribute('aria-label'),
      ).toBe('Rollback environment');
    });

    describe('when the deployment has no job', () => {
      it('shows the deployment SHA', () => {
        const sha = findDeploymentCommitSha(findDeploymentRow(apiDeployment.iid));

        expect(getText(sha)).toBe(apiDeployment.commit.shortId);
        expect(sha.getAttribute('href')).toBe(apiDeployment.commit.webPath);
      });

      it('does not show the rollback button', () => {
        expect(findRollbackButton(findDeploymentRow(apiDeployment.iid))).toBe(null);
      });
    });

    describe('when the actions dropdown is opened', () => {
      beforeEach(async () => {
        await waitAndClick(() => findActionsButton(findDeploymentRow(latestDeployment.iid)));
      });

      it('shows the manual actions', () => {
        expect(
          findManualActions(findDeploymentRow(latestDeployment.iid)).map((action) =>
            getText(action),
          ),
        ).toEqual(['close_app', 'deploy to production']);
      });
    });
  });

  describe('when the user is a reporter', () => {
    setupBeforeEach(async () => {
      await mountEnvironmentDetails(productionReporterPage);

      await waitForElement(() => findDeploymentRow(latestDeployment.iid));
    });

    it('does not show the stop button', () => {
      expect(findHeaderStopButton()).toBe(null);
    });
  });

  describe('when the user cannot run the stop action', () => {
    setupBeforeEach(async () => {
      await mountEnvironmentDetails(protectedPage);

      await waitForElement(() => findDeploymentRows()[0] ?? null);
    });

    it('does not show the stop button', () => {
      expect(findHeaderStopButton()).toBe(null);
    });
  });

  describe('when the environment is stopped', () => {
    setupBeforeEach(async () => {
      await mountEnvironmentDetails(retiredPage);

      await waitForElement(findDeploymentHistoryEmptyState);
    });

    it('does not show deployments', () => {
      expect(getText(findDeploymentHistoryEmptyState())).toContain('No deployment history');
      expect(findDeploymentRows()).toHaveLength(0);
    });

    it('does not show the stop button', () => {
      expect(findHeaderStopButton()).toBe(null);
    });
  });
});
