import { GlAlert, GlBadge, GlKeysetPagination, GlSkeletonLoader, GlTableLite } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import ViewSessionButton from 'ee/ai/shared/widgets/view_session_button.vue';
import AutomationRecentRuns from 'ee/ai/duo_agents_platform/pages/flow_triggers/index/components/automation_recent_runs.vue';
import AutomationRecentRunsFilteredSearch from 'ee/ai/duo_agents_platform/pages/flow_triggers/index/components/automation_recent_runs_filtered_search.vue';
import getAutomationRecentRuns from 'ee/ai/duo_agents_platform/graphql/queries/get_automation_recent_runs.query.graphql';
import { DUO_AGENT_PLATFORM_POLLING_INTERVAL } from 'ee/ai/duo_agents_platform/constants';
import {
  mockAutomationRecentRunsResponse,
  mockAutomationSessionFactory,
  mockLastRunFactory,
  mockScheduleLastRunFactory,
} from '../../mocks';

Vue.use(VueApollo);
jest.mock('~/sentry/sentry_browser_wrapper');

describe('AutomationRecentRuns', () => {
  let wrapper;

  const automationId = 'gid://gitlab/Ai::FlowTrigger/1';
  const finishedRun = mockAutomationSessionFactory();
  const runningRun = mockAutomationSessionFactory({ status: 'RUNNING' });
  const queryHandler = jest.fn();

  const createComponent = ({ lastRun = null } = {}) => {
    wrapper = mountExtended(AutomationRecentRuns, {
      apolloProvider: createMockApollo([[getAutomationRecentRuns, queryHandler]]),
      propsData: { automationId, lastRun },
      provide: { projectPath: 'my-group/my-project' },
      stubs: { ViewSessionButton: true, AutomationRecentRunsFilteredSearch: true },
    });
  };

  const findRows = () => wrapper.findComponent(GlTableLite).findAll('tbody tr');
  const findCells = (row) => findRows().at(row).findAll('td');
  const findFilteredSearch = () => wrapper.findComponent(AutomationRecentRunsFilteredSearch);

  it('renders a skeleton loader while fetching', () => {
    queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse());
    createComponent();

    expect(wrapper.findComponent(GlSkeletonLoader).exists()).toBe(true);
    expect(wrapper.findComponent(GlTableLite).exists()).toBe(false);
    expect(findFilteredSearch().exists()).toBe(false);
  });

  describe('with runs', () => {
    beforeEach(async () => {
      queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([finishedRun]));
      createComponent();
      await waitForPromises();
    });

    it('requests the first page of runs of the automation', () => {
      expect(queryHandler).toHaveBeenCalledWith({
        projectPath: 'my-group/my-project',
        id: automationId,
        first: 20,
        after: null,
        last: null,
        before: null,
        statuses: null,
        search: null,
        createdAfter: null,
        createdBefore: null,
        sort: null,
      });
    });

    it('renders the start time and the session button', () => {
      expect(findCells(0).at(1).findComponent(TimeAgoTooltip).props('time')).toBe(
        finishedRun.createdAt,
      );
      expect(findCells(0).at(3).findComponent(ViewSessionButton).props('sessionId')).toBe(101);
    });
  });

  it.each`
    status                           | text                | variant      | icon                  | duration
    ${'CREATED'}                     | ${'Pending'}        | ${'neutral'} | ${'status-waiting'}   | ${'\u2014'}
    ${'RUNNING'}                     | ${'Running'}        | ${'info'}    | ${'status-running'}   | ${'\u2014'}
    ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${'Awaiting input'} | ${'warning'} | ${'status-alert'}     | ${'\u2014'}
    ${'FINISHED'}                    | ${'Succeeded'}      | ${'success'} | ${'status-success'}   | ${'1m 30s'}
    ${'IDLE'}                        | ${'Succeeded'}      | ${'success'} | ${'status-success'}   | ${'\u2014'}
    ${'FAILED'}                      | ${'Failed'}         | ${'danger'}  | ${'status-failed'}    | ${'1m 30s'}
    ${'STOPPED'}                     | ${'Canceled'}       | ${'neutral'} | ${'status-cancelled'} | ${'1m 30s'}
  `(
    'renders $text and a duration of $duration for a $status session',
    async ({ status, text, variant, icon, duration }) => {
      queryHandler.mockResolvedValue(
        mockAutomationRecentRunsResponse([mockAutomationSessionFactory({ status })]),
      );
      createComponent();
      await waitForPromises();

      const badge = findCells(0).at(0).findComponent(GlBadge);

      expect(badge.props()).toMatchObject({ variant, icon });
      expect(badge.text()).toBe(text);
      expect(findCells(0).at(2).text()).toBe(duration);
    },
  );

  it('renders the empty state when the automation has no runs', async () => {
    queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([]));
    createComponent();
    await waitForPromises();

    expect(wrapper.text()).toContain('No runs yet.');
    expect(wrapper.findComponent(GlTableLite).exists()).toBe(false);
    expect(findFilteredSearch().exists()).toBe(false);
  });

  describe('with a last run recorded by the schedule', () => {
    const lastRun = mockScheduleLastRunFactory();

    beforeEach(async () => {
      queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([]));
      createComponent({ lastRun });
      await waitForPromises();
    });

    it('renders it as a row instead of the empty state', () => {
      expect(wrapper.text()).not.toContain('No runs yet.');
      expect(findRows()).toHaveLength(1);
      expect(findCells(0).at(0).findComponent(GlBadge).text()).toBe('Skipped');
      expect(findCells(0).at(1).findComponent(TimeAgoTooltip).props('time')).toBe(
        lastRun.startedAt,
      );
    });

    it('renders the reason and no duration or session button', () => {
      expect(wrapper.findByTestId('run-error').text()).toBe(lastRun.error);
      expect(findCells(0).at(2).text()).toBe('\u2014');
      expect(findCells(0).at(3).findComponent(ViewSessionButton).exists()).toBe(false);
    });

    // The row cannot be filtered or sorted server-side, so offering the controls would be misleading.
    it('does not render the filter bar', () => {
      expect(findFilteredSearch().exists()).toBe(false);
    });
  });

  it('renders a schedule run that failed before a session started', async () => {
    const lastRun = mockScheduleLastRunFactory({
      status: 'FAILED',
      error: 'Service account is invalid',
    });
    queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([]));
    createComponent({ lastRun });
    await waitForPromises();

    expect(findRows()).toHaveLength(1);
    expect(findCells(0).at(0).findComponent(GlBadge).text()).toBe('Failed');
    expect(wrapper.findByTestId('run-error').text()).toBe(lastRun.error);
  });

  it('shows the filtered empty state rather than the last run when a filter returns nothing', async () => {
    queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([finishedRun]));
    createComponent({ lastRun: mockScheduleLastRunFactory() });
    await waitForPromises();

    queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([]));
    findFilteredSearch().vm.$emit('filter', { status: 'FAILED' });
    await waitForPromises();

    expect(wrapper.findComponent(GlTableLite).exists()).toBe(false);
    expect(wrapper.text()).toContain('No runs match these filters.');
  });

  describe('with a schedule run alongside sessions', () => {
    const lastRun = mockScheduleLastRunFactory({ startedAt: '2026-10-13T11:00:00Z' });

    const createWithSessions = async (props = {}) => {
      queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([finishedRun]));
      createComponent({ lastRun, ...props });
      await waitForPromises();
    };

    it('renders it above the sessions, which are kept', async () => {
      await createWithSessions();

      expect(findRows()).toHaveLength(2);
      expect(findCells(0).at(0).findComponent(GlBadge).text()).toBe('Skipped');
      expect(findCells(1).at(3).findComponent(ViewSessionButton).props('sessionId')).toBe(101);
    });

    it.each`
      case             | act
      ${'a next page'} | ${() => wrapper.findComponent(GlKeysetPagination).vm.$emit('next')}
      ${'a sort'}      | ${() => findFilteredSearch().vm.$emit('sort', 'CREATED_ASC')}
      ${'a filter'}    | ${() => findFilteredSearch().vm.$emit('filter', { status: 'FAILED' })}
    `('drops it after $case, where its position is unknown', async ({ act }) => {
      await createWithSessions();
      act();
      await waitForPromises();

      expect(findRows()).toHaveLength(1);
      expect(findCells(0).at(3).findComponent(ViewSessionButton).props('sessionId')).toBe(101);
    });

    it('restores it after paging back to the first page', async () => {
      await createWithSessions();
      wrapper.findComponent(GlKeysetPagination).vm.$emit('next');
      await waitForPromises();
      wrapper.findComponent(GlKeysetPagination).vm.$emit('prev');
      await waitForPromises();

      expect(findRows()).toHaveLength(2);
      expect(findCells(0).at(0).findComponent(GlBadge).text()).toBe('Skipped');
    });
  });

  it('does not add a last run that a session already covers', async () => {
    queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([finishedRun]));
    createComponent({ lastRun: mockLastRunFactory({ status: 'SUCCEEDED' }) });
    await waitForPromises();

    expect(findRows()).toHaveLength(1);
    expect(findCells(0).at(3).findComponent(ViewSessionButton).props('sessionId')).toBe(101);
    expect(wrapper.findByTestId('run-error').exists()).toBe(false);
  });

  it('drops a schedule run that a newer session has overtaken', async () => {
    queryHandler.mockResolvedValue(
      mockAutomationRecentRunsResponse([
        mockAutomationSessionFactory({ createdAt: '2026-10-13T12:00:00Z' }),
      ]),
    );
    createComponent({ lastRun: mockScheduleLastRunFactory({ startedAt: '2026-10-13T11:00:00Z' }) });
    await waitForPromises();

    expect(findRows()).toHaveLength(1);
    expect(findCells(0).at(3).findComponent(ViewSessionButton).props('sessionId')).toBe(101);
  });

  it('renders an alert and reports the error when the query fails', async () => {
    const error = new Error('GraphQL error');
    queryHandler.mockRejectedValue(error);
    createComponent();
    await waitForPromises();

    expect(wrapper.findComponent(GlAlert).text()).toBe('Failed to load recent runs.');
    expect(Sentry.captureException).toHaveBeenCalledWith(error);
  });

  describe('pagination', () => {
    const findPagination = () => wrapper.findComponent(GlKeysetPagination);

    beforeEach(async () => {
      queryHandler.mockResolvedValue(
        mockAutomationRecentRunsResponse([finishedRun], {
          hasNextPage: true,
          hasPreviousPage: true,
        }),
      );
      createComponent();
      await waitForPromises();
    });

    it('requests the next page after the end cursor', async () => {
      findPagination().vm.$emit('next');
      await waitForPromises();

      expect(queryHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ first: 20, after: 'end', last: null, before: null }),
      );
    });

    it('requests the previous page before the start cursor', async () => {
      findPagination().vm.$emit('prev');
      await waitForPromises();

      expect(queryHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ first: null, after: null, last: 20, before: 'start' }),
      );
    });

    it.each(['next', 'prev'])('scrolls to the heading on %s', (event) => {
      const scrollIntoView = jest.spyOn(wrapper.find('h3').element, 'scrollIntoView');

      findPagination().vm.$emit(event);

      expect(scrollIntoView).toHaveBeenCalledWith({ block: 'start' });
    });
  });

  describe('filters', () => {
    beforeEach(async () => {
      queryHandler.mockResolvedValue(
        mockAutomationRecentRunsResponse([finishedRun], { hasNextPage: true }),
      );
      createComponent();
      await waitForPromises();
      wrapper.findComponent(GlKeysetPagination).vm.$emit('next');
      await waitForPromises();
    });

    it.each`
      event       | payload                                                        | variables
      ${'filter'} | ${{ status: 'AWAITING_INPUT' }}                                | ${{ statuses: ['PAUSED', 'INPUT_REQUIRED', 'PLAN_APPROVAL_REQUIRED', 'TOOL_CALL_APPROVAL_REQUIRED'] }}
      ${'filter'} | ${{ search: '#101' }}                                          | ${{ search: '#101' }}
      ${'filter'} | ${{ startedAfter: '2026-10-01', startedBefore: '2026-10-07' }} | ${{ createdAfter: '2026-10-01T00:00:00.000Z', createdBefore: '2026-10-08T00:00:00.000Z' }}
    `(
      'requests the first page with $variables on $event',
      async ({ event, payload, variables }) => {
        findFilteredSearch().vm.$emit(event, payload);
        await waitForPromises();

        expect(queryHandler).toHaveBeenLastCalledWith(
          expect.objectContaining({ first: 20, after: null, ...variables }),
        );
      },
    );

    it('requests the first page in the chosen order, without the default sort', async () => {
      findFilteredSearch().vm.$emit('sort', 'CREATED_ASC');
      await waitForPromises();

      expect(queryHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ first: 20, after: null, sort: 'CREATED_ASC' }),
      );

      findFilteredSearch().vm.$emit('sort', 'CREATED_DESC');
      await waitForPromises();

      expect(queryHandler).toHaveBeenLastCalledWith(expect.objectContaining({ sort: null }));
    });

    describe('when no run matches the filters', () => {
      beforeEach(async () => {
        queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([]));
        findFilteredSearch().vm.$emit('filter', { status: 'FAILED' });
        await waitForPromises();
      });

      it('keeps the filter bar and renders the filtered empty state', () => {
        expect(findFilteredSearch().props('filters')).toEqual({ status: 'FAILED' });
        expect(wrapper.text()).toContain('No runs match these filters.');
      });

      it('clears the filters', async () => {
        queryHandler.mockResolvedValue(mockAutomationRecentRunsResponse([finishedRun]));
        wrapper.findComponentByTestId('clear-filters').vm.$emit('click');
        await waitForPromises();

        expect(findFilteredSearch().props('filters')).toEqual({});
        expect(queryHandler).toHaveBeenLastCalledWith(
          expect.objectContaining({
            after: null,
            statuses: null,
            search: null,
            createdAfter: null,
            createdBefore: null,
          }),
        );
      });
    });
  });

  describe('polling', () => {
    const advancePollInterval = async () => {
      jest.advanceTimersByTime(DUO_AGENT_PLATFORM_POLLING_INTERVAL);
      await waitForPromises();
    };

    it('polls the current page while a session is pending', async () => {
      queryHandler.mockResolvedValue(
        mockAutomationRecentRunsResponse([mockAutomationSessionFactory({ status: 'CREATED' })], {
          hasNextPage: true,
        }),
      );
      createComponent();
      await waitForPromises();
      wrapper.findComponent(GlKeysetPagination).vm.$emit('next');
      await waitForPromises();
      jest.advanceTimersByTime(DUO_AGENT_PLATFORM_POLLING_INTERVAL - 1);
      await waitForPromises();

      expect(queryHandler).toHaveBeenCalledTimes(2);

      await advancePollInterval();

      expect(queryHandler).toHaveBeenCalledTimes(3);
      expect(queryHandler).toHaveBeenLastCalledWith(expect.objectContaining({ after: 'end' }));
    });

    it('keeps the runs and shows the alert until a poll succeeds', async () => {
      queryHandler
        .mockResolvedValueOnce(mockAutomationRecentRunsResponse([runningRun]))
        .mockRejectedValueOnce(new Error('GraphQL error'))
        .mockResolvedValue(mockAutomationRecentRunsResponse([runningRun]));
      createComponent();
      await waitForPromises();
      await advancePollInterval();

      expect(wrapper.findComponent(GlAlert).exists()).toBe(true);
      expect(findRows()).toHaveLength(1);

      await advancePollInterval();

      expect(wrapper.findComponent(GlAlert).exists()).toBe(false);
    });

    it('stops polling when no run is pending or running', async () => {
      queryHandler
        .mockResolvedValueOnce(mockAutomationRecentRunsResponse([runningRun]))
        .mockResolvedValue(
          mockAutomationRecentRunsResponse([{ ...runningRun, status: 'INPUT_REQUIRED' }]),
        );
      createComponent();
      await waitForPromises();
      await advancePollInterval();
      await advancePollInterval();

      expect(queryHandler).toHaveBeenCalledTimes(2);
    });
  });
});
