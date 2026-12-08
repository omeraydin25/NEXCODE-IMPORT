import Visibility from 'visibilityjs';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import SyncStatus from 'ee/integrations/workforce_sync_status/components/sync_status.vue';
import workforceSyncCreateMutation from 'ee/integrations/workforce_sync_status/graphql/workforce_sync_create.mutation.graphql';
import workforceSyncStatusQuery from 'ee/integrations/workforce_sync_status/graphql/workforce_sync_status.query.graphql';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';

Vue.use(VueApollo);

jest.mock('~/sentry/sentry_browser_wrapper');

const SYNCED_AT = '2020-07-06T08:00:00Z';

const statusResponse = (status = {}) => ({
  data: {
    group: {
      __typename: 'Group',
      id: 'gid://gitlab/Group/22',
      workforceSyncStatus: status && {
        __typename: 'WorkforceSyncStatus',
        status: 'NEVER_RUN',
        lastSuccessfulSyncAt: null,
        matchedCount: 0,
        unmatchedCount: 0,
        ...status,
      },
    },
  },
});

const mutationResponse = (errors = []) => ({
  data: {
    workforceSyncCreate: { __typename: 'WorkforceSyncCreatePayload', errors },
  },
});

describe('WorkforceSyncStatus', () => {
  let wrapper;
  let mockApollo;
  let queryHandler;
  let mutationHandler;

  const createComponent = ({ canSync = true } = {}) => {
    queryHandler = jest.fn();
    mutationHandler = jest.fn();
    mockApollo = createControlledMockApollo([
      [workforceSyncStatusQuery, queryHandler],
      [workforceSyncCreateMutation, mutationHandler],
    ]);

    wrapper = mountExtended(SyncStatus, {
      provide: { groupFullPath: 'toolbox', canSync },
      apolloProvider: mockApollo.apolloProvider,
    });
  };

  const loadStatus = (status) =>
    mockApollo.resolveQuery(workforceSyncStatusQuery, statusResponse(status));

  const createComponentWithStatus = async (status, options) => {
    createComponent(options);
    await loadStatus(status);
  };

  const findStatusText = () => wrapper.findByTestId('sync-status-text');
  const findSyncButton = () => wrapper.findByTestId('sync-now-button');
  const findNotice = () => wrapper.findByTestId('sync-notice');
  const findLoadError = () => wrapper.findByTestId('sync-load-error');
  const statusText = () => findStatusText().text().replace(/\s+/g, ' ');

  // Starting a sync refetches the status first.
  const clickSync = async ({ errors, refetchedStatus } = {}) => {
    await findSyncButton().trigger('click');
    await loadStatus(refetchedStatus);
    await mockApollo.resolveMutation(workforceSyncCreateMutation, mutationResponse(errors));
  };

  const pollWithoutNewResult = async (times) => {
    if (times === 0) return;

    jest.advanceTimersByTime(5000);
    await loadStatus();
    await pollWithoutNewResult(times - 1);
  };

  it('queries the status of the group', () => {
    createComponent();

    expect(queryHandler).toHaveBeenCalledWith({ fullPath: 'toolbox' });
    expect(findSyncButton().exists()).toBe(false);
  });

  describe('when the tenant has never synced', () => {
    beforeEach(() => createComponentWithStatus());

    it('says so and offers a sync', () => {
      expect(statusText()).toBe('Not synced yet.');
      expect(findSyncButton().text()).toBe('Sync now');
    });

    it('says that a sync uses the saved settings', () => {
      expect(wrapper.findByTestId('sync-now-note').text()).toBe('Uses the saved settings.');
    });

    it('does not poll', () => {
      jest.advanceTimersByTime(5000);

      expect(queryHandler).toHaveBeenCalledTimes(1);
    });
  });

  describe('when the user cannot start a sync', () => {
    beforeEach(() => createComponentWithStatus({}, { canSync: false }));

    it('shows the status without the button', () => {
      expect(statusText()).toBe('Not synced yet.');
      expect(findSyncButton().exists()).toBe(false);
    });
  });

  describe('when the latest sync succeeded', () => {
    beforeEach(() =>
      createComponentWithStatus({
        status: 'SUCCESS',
        lastSuccessfulSyncAt: SYNCED_AT,
        matchedCount: 30,
        unmatchedCount: 1,
      }),
    );

    it('shows when it synced and the people counts', () => {
      expect(statusText()).toMatch(/^Last synced .+\. 30 people matched\. 1 person unmatched\.$/);
      expect(wrapper.findComponent(TimeAgoTooltip).props('time')).toBe(SYNCED_AT);
    });
  });

  describe('when the latest sync failed', () => {
    beforeEach(() =>
      createComponentWithStatus({ status: 'FAILED', lastSuccessfulSyncAt: SYNCED_AT }),
    );

    it('says so and shows the latest successful sync', () => {
      expect(statusText()).toMatch(/^Last sync failed\. Last successful sync .+\.$/);
      expect(wrapper.findComponent(TimeAgoTooltip).props('time')).toBe(SYNCED_AT);
    });
  });

  describe('when the latest sync failed and none has succeeded', () => {
    beforeEach(() => createComponentWithStatus({ status: 'FAILED' }));

    it('only says that it failed', () => {
      expect(statusText()).toBe('Last sync failed.');
    });
  });

  describe('when the group has no sync status', () => {
    beforeEach(() => createComponentWithStatus(null));

    it('shows nothing', () => {
      expect(wrapper.find('h2').exists()).toBe(false);
      expect(findStatusText().exists()).toBe(false);
      expect(findSyncButton().exists()).toBe(false);
    });
  });

  describe('when the status fails to load', () => {
    beforeEach(async () => {
      createComponent();
      await mockApollo.rejectQuery(workforceSyncStatusQuery, new Error('Network error'));
    });

    it('shows an error and reports it', () => {
      expect(findLoadError().text()).toContain('Could not load the sync status.');
      expect(findSyncButton().exists()).toBe(false);
      expect(Sentry.captureException).toHaveBeenCalled();
    });

    it('loads the status again on retry', async () => {
      await wrapper.findByRole('button', { name: 'Try again' }).trigger('click');
      await loadStatus();

      expect(queryHandler).toHaveBeenCalledTimes(2);
      expect(statusText()).toBe('Not synced yet.');
    });
  });

  describe('when the user starts a sync', () => {
    beforeEach(async () => {
      await createComponentWithStatus();
      await clickSync();
    });

    it('starts a sync of the group and says so', () => {
      expect(mutationHandler).toHaveBeenCalledWith({ groupPath: 'toolbox' });
      expect(findNotice().text()).toContain('Sync started.');
      expect(statusText()).toBe('Not synced yet.');
    });

    it('shows the result when the sync finishes, and stops polling', async () => {
      jest.advanceTimersByTime(5000);
      await loadStatus();

      expect(findNotice().exists()).toBe(true);

      jest.advanceTimersByTime(5000);
      await loadStatus({ status: 'SUCCESS', lastSuccessfulSyncAt: SYNCED_AT });

      expect(statusText()).toContain('Last synced');
      expect(findNotice().exists()).toBe(false);

      jest.advanceTimersByTime(5000);

      expect(queryHandler).toHaveBeenCalledTimes(4);
    });

    describe('when no new result arrives in 59 polls', () => {
      beforeEach(() => pollWithoutNewResult(59));

      it('still polls 5 seconds before the limit', () => {
        expect(queryHandler).toHaveBeenCalledTimes(61);
      });

      describe('when the limit is reached', () => {
        beforeEach(() => {
          jest.advanceTimersByTime(5000);
        });

        it('fetches the status once more', () => {
          expect(queryHandler).toHaveBeenCalledTimes(62);
        });

        describe('when the status is still the same', () => {
          beforeEach(() => loadStatus());

          it('stops polling and says that the status has not changed', () => {
            jest.advanceTimersByTime(10000);

            expect(queryHandler).toHaveBeenCalledTimes(62);
            expect(findNotice().text()).toContain('The sync status has not changed yet.');
          });
        });

        describe('when the status cannot be fetched', () => {
          beforeEach(() =>
            mockApollo.rejectQuery(workforceSyncStatusQuery, new Error('Network error')),
          );

          it('stops polling and says that the status could not be checked', () => {
            jest.advanceTimersByTime(10000);

            expect(queryHandler).toHaveBeenCalledTimes(62);
            expect(findNotice().text()).toContain('Could not check the sync status.');
          });
        });
      });

      describe('when the message was dismissed before the limit', () => {
        beforeEach(async () => {
          await wrapper.findByRole('button', { name: 'Dismiss' }).trigger('click');
          jest.advanceTimersByTime(5000);
          await loadStatus();
        });

        it('shows no message', () => {
          expect(findNotice().exists()).toBe(false);
        });
      });
    });

    describe('when a poll fails', () => {
      beforeEach(async () => {
        jest.advanceTimersByTime(5000);
        await mockApollo.rejectQuery(workforceSyncStatusQuery, new Error('Network error'));
      });

      it('keeps the status on screen', () => {
        expect(statusText()).toBe('Not synced yet.');
        expect(findLoadError().exists()).toBe(false);
      });

      describe('when the next poll finds no sync status', () => {
        beforeEach(async () => {
          jest.advanceTimersByTime(5000);
          await loadStatus(null);
        });

        it('shows nothing', () => {
          expect(findLoadError().exists()).toBe(false);
          expect(wrapper.find('h2').exists()).toBe(false);
        });
      });
    });

    it('stops polling when it is destroyed', () => {
      wrapper.destroy();
      jest.advanceTimersByTime(5000);

      expect(queryHandler).toHaveBeenCalledTimes(2);
    });
  });

  describe('when the tab is hidden past the time limit', () => {
    const showTab = () => {
      Visibility.hidden.mockReturnValue(false);
      document.dispatchEvent(new Event('visibilitychange'));
    };

    beforeEach(async () => {
      jest.spyOn(Visibility, 'hidden').mockReturnValue(true);
      await createComponentWithStatus();
      await clickSync();
      jest.advanceTimersByTime(600000);
    });

    it('does not fetch the status', () => {
      expect(queryHandler).toHaveBeenCalledTimes(2);
    });

    describe('when the tab is visible again', () => {
      beforeEach(() => showTab());

      it('fetches the status once', () => {
        expect(queryHandler).toHaveBeenCalledTimes(3);
      });

      describe('when the sync has finished', () => {
        beforeEach(() => loadStatus({ status: 'SUCCESS', lastSuccessfulSyncAt: SYNCED_AT }));

        it('shows the result and removes the message', () => {
          expect(statusText()).toContain('Last synced');
          expect(findNotice().exists()).toBe(false);
        });
      });

      describe('when the status is still the same', () => {
        beforeEach(() => loadStatus());

        it('stops polling and says that the status has not changed', () => {
          jest.advanceTimersByTime(10000);

          expect(queryHandler).toHaveBeenCalledTimes(3);
          expect(findNotice().text()).toContain('The sync status has not changed yet.');
        });
      });
    });

    describe('when it is destroyed before the tab is visible again', () => {
      beforeEach(async () => {
        wrapper.destroy();
        showTab();
        await waitForPromises();
      });

      it('leaves no listener that fetches the status', () => {
        expect(queryHandler).toHaveBeenCalledTimes(2);
      });
    });
  });

  describe('when a sync finished after the page loaded', () => {
    const finishedSync = { status: 'SUCCESS', lastSuccessfulSyncAt: SYNCED_AT };

    beforeEach(async () => {
      await createComponentWithStatus();
      await clickSync({ refetchedStatus: finishedSync });
    });

    it('shows its result and starts the sync', () => {
      expect(statusText()).toContain('Last synced');
      expect(mutationHandler).toHaveBeenCalledTimes(1);
      expect(findNotice().text()).toContain('Sync started.');
    });

    it('does not take that result for the result of the sync it started', async () => {
      jest.advanceTimersByTime(5000);
      await loadStatus(finishedSync);

      expect(findNotice().text()).toContain('Sync started.');

      jest.advanceTimersByTime(5000);

      expect(queryHandler).toHaveBeenCalledTimes(4);
    });
  });

  describe('when the status cannot be refetched before a sync', () => {
    beforeEach(async () => {
      await createComponentWithStatus();
      await findSyncButton().trigger('click');
      await mockApollo.rejectQuery(workforceSyncStatusQuery, new Error('Network error'));
      await mockApollo.resolveMutation(workforceSyncCreateMutation, mutationResponse());
    });

    it('starts the sync anyway', () => {
      expect(mutationHandler).toHaveBeenCalledTimes(1);
      expect(findNotice().text()).toContain('Sync started.');
    });
  });

  describe('when the group has no sync status any more', () => {
    beforeEach(async () => {
      await createComponentWithStatus();
      await findSyncButton().trigger('click');
      await loadStatus(null);
    });

    it('starts nothing and shows nothing', () => {
      expect(mutationHandler).not.toHaveBeenCalled();
      expect(wrapper.find('h2').exists()).toBe(false);
    });
  });

  describe('when the sync is refused', () => {
    beforeEach(async () => {
      await createComponentWithStatus();
      await clickSync({ errors: ['The Workday integration is not available.'] });
    });

    it('shows the reason and does not poll', () => {
      expect(findNotice().text()).toContain('The Workday integration is not available.');

      jest.advanceTimersByTime(5000);

      expect(queryHandler).toHaveBeenCalledTimes(2);
    });
  });

  describe('when starting the sync fails', () => {
    beforeEach(async () => {
      await createComponentWithStatus();
      await findSyncButton().trigger('click');
      await loadStatus();
      await mockApollo.rejectMutation(workforceSyncCreateMutation, new Error('Network error'));
    });

    it('shows an error and reports it', () => {
      expect(findNotice().text()).toContain('Could not start the sync. Try again.');
      expect(Sentry.captureException).toHaveBeenCalled();
    });
  });
});
