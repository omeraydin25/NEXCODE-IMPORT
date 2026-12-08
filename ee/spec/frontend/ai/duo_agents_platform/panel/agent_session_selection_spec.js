import { reactive } from 'vue';
import { GlEmptyState, GlSprintf } from '@gitlab/ui';
import AgentSessionSelection from 'ee/ai/duo_agents_platform/panel/agent_session_selection.vue';
import AgentSessionInboxTab from 'ee/ai/duo_agents_platform/panel/agent_session_inbox_tab.vue';
import { fetchCommitSessions } from 'ee/commit/commit_sessions_list';
import { createAlert } from '~/alert';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { mockInboxEdges } from '../../mocks';

jest.mock('ee/commit/commit_sessions_list');
jest.mock('~/alert');

describe('AgentSessionSelection', () => {
  let wrapper;
  let route;
  const workflows = mockInboxEdges.map(({ node }) => node);

  const createComponent = (params = { ids: '1,2' }) => {
    route = reactive({ params });
    wrapper = shallowMountExtended(AgentSessionSelection, {
      mocks: { $route: route },
      stubs: { AgentSessionInboxTab, GlEmptyState, GlSprintf },
    });
  };

  const findTab = () => wrapper.findComponent(AgentSessionInboxTab);
  const findCommit = () => wrapper.findByTestId('agent-session-selection-commit');
  const findEmptyState = () => wrapper.findComponent(GlEmptyState);

  beforeEach(() => {
    fetchCommitSessions.mockResolvedValue(workflows);
  });

  it('shows the loading state while the sessions load', () => {
    createComponent();

    expect(findTab().props()).toMatchObject({ loading: true, showEmptyState: false });
  });

  it('requests the sessions by their ids', () => {
    createComponent();

    expect(fetchCommitSessions).toHaveBeenCalledWith(['1', '2']);
  });

  it('lists the sessions', async () => {
    createComponent();
    await waitForPromises();

    expect(findTab().props()).toMatchObject({
      workflows,
      pageInfo: {},
      loading: false,
      showEmptyState: false,
    });
  });

  it('ignores ids that are not numeric', () => {
    createComponent({ ids: '1,abc,2' });

    expect(fetchCommitSessions).toHaveBeenCalledWith(['1', '2']);
  });

  describe('when no id is valid', () => {
    beforeEach(async () => {
      createComponent({ ids: 'abc' });
      await waitForPromises();
    });

    it('does not request the sessions', () => {
      expect(fetchCommitSessions).not.toHaveBeenCalled();
    });

    it('shows the empty state', () => {
      expect(findTab().props()).toMatchObject({ workflows: [], showEmptyState: true });
    });
  });

  describe('when none of the sessions can be viewed', () => {
    beforeEach(async () => {
      fetchCommitSessions.mockResolvedValue([]);
      createComponent();
      await waitForPromises();
    });

    it('shows the empty state', () => {
      expect(findTab().props()).toMatchObject({ workflows: [], showEmptyState: true });
      expect(findEmptyState().text()).toBe('No sessions to show for this commit');
    });
  });

  describe('when another commit opens', () => {
    const otherWorkflows = [workflows[0]];

    it("lists that commit's sessions", async () => {
      createComponent();
      await waitForPromises();
      fetchCommitSessions.mockResolvedValue(otherWorkflows);

      route.params = { ids: '3' };
      await waitForPromises();

      expect(fetchCommitSessions).toHaveBeenLastCalledWith(['3']);
      expect(findTab().props('workflows')).toEqual(otherWorkflows);
    });

    it('ignores the sessions of the commit opened before', async () => {
      let resolveFirst;
      fetchCommitSessions.mockReturnValueOnce(
        new Promise((resolve) => {
          resolveFirst = resolve;
        }),
      );
      createComponent();
      fetchCommitSessions.mockResolvedValue(otherWorkflows);

      route.params = { ids: '3' };
      await waitForPromises();
      resolveFirst(workflows);
      await waitForPromises();

      expect(findTab().props()).toMatchObject({ workflows: otherWorkflows, loading: false });
    });

    it("keeps loading until the current commit's sessions arrive", async () => {
      let resolveFirst;
      fetchCommitSessions.mockReturnValueOnce(
        new Promise((resolve) => {
          resolveFirst = resolve;
        }),
      );
      createComponent();
      fetchCommitSessions.mockReturnValue(new Promise(() => {}));

      route.params = { ids: '3' };
      await waitForPromises();
      resolveFirst(workflows);
      await waitForPromises();

      expect(findTab().props()).toMatchObject({ workflows: [], loading: true });
    });

    describe('when the commit opened before fails', () => {
      beforeEach(async () => {
        let rejectFirst;
        fetchCommitSessions.mockReturnValueOnce(
          new Promise((resolve, reject) => {
            rejectFirst = reject;
          }),
        );
        createComponent();

        route.params = { ids: '3' };
        await waitForPromises();
        rejectFirst(new Error('Network error'));
        await waitForPromises();
      });

      it('does not show an alert', () => {
        expect(createAlert).not.toHaveBeenCalled();
      });
    });

    describe('when the new commit has no valid id', () => {
      describe('while the sessions before it load', () => {
        beforeEach(async () => {
          fetchCommitSessions.mockReturnValue(new Promise(() => {}));
          createComponent();

          route.params = { ids: 'abc' };
          await waitForPromises();
        });

        it('stops loading', () => {
          expect(findTab().props()).toMatchObject({ loading: false, showEmptyState: true });
        });
      });

      describe('after the sessions before it loaded', () => {
        beforeEach(async () => {
          createComponent();
          await waitForPromises();

          route.params = { ids: 'abc' };
          await waitForPromises();
        });

        it('clears the list', () => {
          expect(findTab().props()).toMatchObject({ workflows: [], showEmptyState: true });
        });
      });
    });
  });

  describe('commit', () => {
    it('names the commit by its short SHA', () => {
      createComponent({ ids: '1,2', commitSha: '33a7ffb1c0ffee0123456789' });

      expect(findCommit().text()).toBe('Showing sessions for commit 33a7ffb1');
    });

    describe('without a commit', () => {
      beforeEach(() => {
        createComponent();
      });

      it('is not shown', () => {
        expect(findCommit().exists()).toBe(false);
      });
    });
  });

  describe('when the sessions fail to load', () => {
    const error = new Error('Network error');

    beforeEach(async () => {
      fetchCommitSessions.mockRejectedValue(error);
      createComponent();
      await waitForPromises();
    });

    it('shows an alert', () => {
      expect(createAlert).toHaveBeenCalledWith({
        message: 'Failed to fetch workflows',
        captureError: true,
        error,
      });
    });

    it('shows the empty state', () => {
      expect(findTab().props()).toMatchObject({ loading: false, showEmptyState: true });
      expect(findEmptyState().text()).toBe('No sessions to show for this commit');
    });
  });
});
