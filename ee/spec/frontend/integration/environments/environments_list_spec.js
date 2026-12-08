import active from 'test_fixtures/environments/integration/rest_environments_active.json';
import stopped from 'test_fixtures/environments/integration/rest_environments_stopped.json';
import environmentAlert from 'test_fixtures/graphql/environments/integration/environment.query.graphql.json';
import terminalMaintainer from 'test_fixtures/environments/integration/rest_environments_terminal_maintainer.json';
import { useFakeDate } from 'helpers/fake_date';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  getText,
  waitAndClick,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import restEnvironmentsVariants from './fixture_variants/rest_environments';
import {
  findActionsButton,
  findEnvironmentAlert,
  findEnvironmentAlertLink,
  findRollbackItem,
  findActivePageItem,
  findDeploymentCommit,
  findDeploymentSha,
  findDeploymentTriggerer,
  findDeploymentsEmptyState,
  findEmptyState,
  findEnableReviewAppButton,
  findEnvironmentLink,
  findEnvironmentRow,
  findEnvironmentRows,
  findExternalUrlButton,
  findFolderLink,
  findLatestDeployment,
  findManualActions,
  findMoreActionsButton,
  findNewEnvironmentAction,
  findNewEnvironmentButton,
  findNextPageButton,
  findStopButton,
  findStopMessage,
  findTerminalButton,
  findTabs,
  findUpcomingDeployment,
  mountEnvironments,
  NEW_ENVIRONMENT_PATH,
  useTwoPagesOfEnvironments,
} from './test_setup';

const environmentNamed = (list, name) =>
  list.environments.find((environment) => environment.name === name);

const latest = (name) => environmentNamed(active, name).latest;

const TWO_HOURS = 2 * 60 * 60 * 1000;
const [delayedJob] = latest('delayed').last_deployment.scheduled_actions;

describe('Environments page', () => {
  describe('with active environments', () => {
    setupBeforeEach(async () => {
      mountEnvironments();

      await waitForElement(() => findEnvironmentRow('production'));
    });

    it('shows "Active" and "Stopped" tabs with their counts', () => {
      expect(findTabs().map((tab) => getText(tab))).toEqual([
        `Active ${active.active_count}`,
        `Stopped ${active.stopped_count}`,
      ]);
    });

    it('renders a link to the environment page', () => {
      expect(findEnvironmentLink(findEnvironmentRow('production')).getAttribute('href')).toBe(
        latest('production').environment_path,
      );
    });

    it('shows the new environment button', () => {
      const button = findNewEnvironmentAction();

      expect(getText(button)).toBe('New environment');
      expect(button.getAttribute('href')).toBe(NEW_ENVIRONMENT_PATH);
    });

    it('shows a folder with the number of environments in it', () => {
      const folder = findFolderLink('staging');

      expect(getText(folder)).toBe('staging 2');
      expect(folder.getAttribute('href')).toBe(latest('staging').folder_path);
    });

    describe('for an environment without deployments', () => {
      it('shows the no deployments message', () => {
        expect(findDeploymentsEmptyState(findEnvironmentRow('idle'))).not.toBe(null);
      });

      it('shows the stop button', () => {
        expect(findStopButton(findEnvironmentRow('idle'))).not.toBe(null);
      });
    });

    describe('for an environment with a successful deployment', () => {
      it('shows the deployment SHA and commit title', () => {
        const deployment = findLatestDeployment(findEnvironmentRow('production'));
        const { commit } = latest('production').last_deployment;

        expect(getText(findDeploymentSha(deployment))).toBe(commit.short_id);
        expect(getText(findDeploymentCommit(deployment))).toContain(commit.title);
      });

      it('does not show an external link button', () => {
        expect(findExternalUrlButton(findEnvironmentRow('production'))).toBe(null);
      });

      describe('when the actions dropdown is opened', () => {
        beforeEach(async () => {
          await waitAndClick(() => findActionsButton(findEnvironmentRow('production')));
        });

        it('shows the manual action', () => {
          expect(
            findManualActions(findEnvironmentRow('production')).map((action) => getText(action)),
          ).toEqual(['deploy to production']);
        });
      });

      describe('when the stop button is clicked', () => {
        beforeEach(async () => {
          await waitAndClick(() => findStopButton(findEnvironmentRow('production')));
        });

        it('shows the missing stop action message', async () => {
          const message = await waitForElement(() => findStopMessage('production'));

          expect(getText(message)).toContain(
            'There is no action:stop defined for this environment',
          );
        });
      });
    });

    describe('for an environment with a stop action and an external URL', () => {
      it('shows an external link button', () => {
        expect(findExternalUrlButton(findEnvironmentRow('review')).getAttribute('href')).toBe(
          latest('review').external_url,
        );
      });

      describe('when the stop button is clicked', () => {
        beforeEach(async () => {
          await waitAndClick(() => findStopButton(findEnvironmentRow('review')));
        });

        it('does not show the missing stop action message', async () => {
          const message = await waitForElement(() => findStopMessage('review'));

          expect(getText(message)).not.toContain(
            'There is no action:stop defined for this environment',
          );
        });
      });
    });

    describe('with delayed jobs', () => {
      // Two hours before the delayed job runs, and long after the expired one.
      useFakeDate(Date.parse(delayedJob.scheduled_at) - TWO_HOURS);

      describe('for an environment with a delayed job', () => {
        describe('when the actions dropdown is opened', () => {
          beforeEach(async () => {
            await waitAndClick(() => findActionsButton(findEnvironmentRow('delayed')));
          });

          it('shows the delayed job with its remaining time', () => {
            const [action] = findManualActions(findEnvironmentRow('delayed'));

            expect(getText(action)).toContain('delayed job');
            expect(getText(action)).toContain('02:00:00');
          });
        });
      });

      describe('for an environment with an expired delayed job', () => {
        describe('when the actions dropdown is opened', () => {
          beforeEach(async () => {
            await waitAndClick(() => findActionsButton(findEnvironmentRow('expired')));
          });

          it('shows 00:00:00 as the remaining time', () => {
            const [action] = findManualActions(findEnvironmentRow('expired'));

            expect(getText(action)).toContain('00:00:00');
          });
        });
      });
    });

    describe('for an environment with an upcoming deployment', () => {
      it('shows the commit and the user of the upcoming deployment', () => {
        const deployment = findUpcomingDeployment(findEnvironmentRow('upcoming'));
        const { commit, user } = latest('upcoming').upcoming_deployment;

        expect(getText(findDeploymentSha(deployment))).toBe(commit.short_id);
        expect(findDeploymentTriggerer(deployment).getAttribute('href')).toBe(user.path);
      });
    });
  });

  describe('with stopped environments', () => {
    setupBeforeEach(async () => {
      setQueryVariant(restEnvironmentsVariants).stopped();
      mountEnvironments({ scope: 'stopped' });

      await waitForElement(() => findEnvironmentRow('retired'));
    });

    it('shows the stopped environment', () => {
      expect(findEnvironmentLink(findEnvironmentRow('retired')).getAttribute('href')).toBe(
        environmentNamed(stopped, 'retired').latest.environment_path,
      );
    });

    it('does not show the stop button', () => {
      expect(findStopButton(findEnvironmentRow('retired'))).toBe(null);
    });

    it('shows a folder with the number of environments in it', () => {
      expect(getText(findFolderLink('archive'))).toBe('archive 2');
    });
  });

  describe('without environments', () => {
    setupBeforeEach(async () => {
      setQueryVariant(restEnvironmentsVariants).empty();
      mountEnvironments();

      await waitForElement(findEmptyState);
    });

    it('does not show the tabs', () => {
      expect(findTabs()).toHaveLength(0);
    });

    it('shows the create environment button', () => {
      const button = findNewEnvironmentButton();

      expect(getText(button)).toBe('Create an environment');
      expect(button.getAttribute('href')).toBe(NEW_ENVIRONMENT_PATH);
    });

    it('shows the enable review apps button', () => {
      expect(getText(findEnableReviewAppButton())).toBe('Enable review apps');
    });
  });

  describe('when the active tab has no environments but the stopped tab has', () => {
    setupBeforeEach(async () => {
      setQueryVariant(restEnvironmentsVariants).emptyTab();
      mountEnvironments();

      await waitForElement(findEmptyState);
    });

    it('does not show environments', () => {
      expect(findEnvironmentRows()).toHaveLength(0);
    });

    it('shows the tabs with their counts', () => {
      expect(findTabs().map((tab) => getText(tab))).toEqual(['Active 0', 'Stopped 1']);
    });
  });

  describe('for an environment with a terminal', () => {
    describe('when the user is a maintainer', () => {
      setupBeforeEach(async () => {
        setQueryVariant(restEnvironmentsVariants).terminalMaintainer();
        mountEnvironments();

        await waitForElement(() => findEnvironmentRow('cluster'));
      });

      describe('when the more actions dropdown is opened', () => {
        beforeEach(async () => {
          await waitAndClick(() => findMoreActionsButton(findEnvironmentRow('cluster')));
        });

        it('shows the terminal button', () => {
          const [environment] = terminalMaintainer.environments;

          expect(findTerminalButton(findEnvironmentRow('cluster')).getAttribute('href')).toBe(
            environment.latest.terminal_path,
          );
        });
      });
    });

    describe('when the user is a developer', () => {
      setupBeforeEach(async () => {
        setQueryVariant(restEnvironmentsVariants).terminalDeveloper();
        mountEnvironments();

        await waitForElement(() => findEnvironmentRow('cluster'));
      });

      describe('when the more actions dropdown is opened', () => {
        beforeEach(async () => {
          await waitAndClick(() => findMoreActionsButton(findEnvironmentRow('cluster')));
        });

        it('does not show the terminal button', () => {
          expect(findTerminalButton(findEnvironmentRow('cluster'))).toBe(null);
        });
      });
    });
  });

  describe('when the user is a reporter', () => {
    describe('with environments', () => {
      setupBeforeEach(async () => {
        setQueryVariant(restEnvironmentsVariants).activeReporter();
        mountEnvironments({ asReporter: true });

        await waitForElement(() => findEnvironmentRow('production'));
      });

      it('does not show the new environment button', () => {
        expect(findNewEnvironmentAction()).toBe(null);
      });

      it('does not show the stop button', () => {
        expect(findStopButton(findEnvironmentRow('review'))).toBe(null);
      });
    });

    describe('without environments', () => {
      setupBeforeEach(async () => {
        setQueryVariant(restEnvironmentsVariants).emptyReporter();
        mountEnvironments({ asReporter: true });

        await waitForElement(findEmptyState);
      });

      it('does not show the create environment button', () => {
        expect(findNewEnvironmentButton()).toBe(null);
      });

      it('does not show the enable review apps button', () => {
        expect(findEnableReviewAppButton()).toBe(null);
      });
    });
  });

  describe('when the environments data exceeds one page', () => {
    setupBeforeEach(async () => {
      useTwoPagesOfEnvironments();
      mountEnvironments();

      await waitForElement(findNextPageButton);
    });

    it('shows the first page of environments', () => {
      expect(findEnvironmentRows()).toHaveLength(3);
    });

    describe('when the next page is requested', () => {
      beforeEach(async () => {
        await waitAndClick(findNextPageButton);
      });

      it('shows the second page of environments', async () => {
        await waitForAssertion(() => {
          expect(findEnvironmentRows()).toHaveLength(1);
          expect(getText(findActivePageItem())).toBe('2');
        });
      });
    });
  });

  describe('when the environment is protected', () => {
    describe('when the user can deploy to it', () => {
      setupBeforeEach(async () => {
        setQueryVariant(restEnvironmentsVariants).protectedDeployer();
        mountEnvironments();

        await waitForElement(() => findEnvironmentRow('production'));
      });

      it('shows the stop button', () => {
        expect(findStopButton(findEnvironmentRow('production'))).not.toBe(null);
      });

      it('shows the re-deploy button', () => {
        expect(getText(findRollbackItem(findEnvironmentRow('production')))).toBe(
          'Re-deploy to environment',
        );
      });

      describe('when the actions dropdown is opened', () => {
        beforeEach(async () => {
          await waitAndClick(() => findActionsButton(findEnvironmentRow('production')));
        });

        it('shows an enabled manual action', () => {
          const [action] = findManualActions(findEnvironmentRow('production'));

          expect(getText(action)).toBe('deploy to production');
          expect(action.querySelector('button').disabled).toBe(false);
        });
      });
    });

    describe('when the user cannot deploy to it', () => {
      setupBeforeEach(async () => {
        setQueryVariant(restEnvironmentsVariants).protectedRestricted();
        mountEnvironments();

        await waitForElement(() => findEnvironmentRow('production'));
      });

      it('does not show the stop button', () => {
        expect(findStopButton(findEnvironmentRow('production'))).toBe(null);
      });

      it('does not show the more actions button', () => {
        expect(findMoreActionsButton(findEnvironmentRow('production'))).toBe(null);
      });

      describe('when the actions dropdown is opened', () => {
        beforeEach(async () => {
          await waitAndClick(() => findActionsButton(findEnvironmentRow('production')));
        });

        it('shows a disabled manual action', () => {
          const [action] = findManualActions(findEnvironmentRow('production'));

          expect(getText(action)).toBe('deploy to production');
          expect(action.querySelector('button').disabled).toBe(true);
        });
      });
    });
  });

  describe('when the environment has an open alert', () => {
    const { latestOpenedMostSevereAlert: alert } = environmentAlert.data.project.environment;

    setupBeforeEach(async () => {
      setQueryVariant(restEnvironmentsVariants).alert();
      mountEnvironments();

      await waitForElement(() => findEnvironmentAlert(findEnvironmentRow('monitored')));
    });

    it('shows the open alert', () => {
      const environmentRowAlert = findEnvironmentAlert(findEnvironmentRow('monitored'));

      expect(getText(environmentRowAlert)).toContain('Critical');
      expect(getText(environmentRowAlert)).toContain(alert.title);
      expect(findEnvironmentAlertLink(environmentRowAlert).getAttribute('href')).toBe(
        alert.detailsUrl,
      );
    });

    it('does not show a resolved alert', () => {
      expect(findEnvironmentAlert(findEnvironmentRow('recovered'))).toBe(null);
    });
  });
});
