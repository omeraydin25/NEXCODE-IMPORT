import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useFakeDate } from 'helpers/fake_date';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import DapCreditsTooltip from 'ee/explore/analytics_dashboards/components/tooltip_templates/dap_credits_tooltip.vue';
import getAgentPlatformCreditsSyncedAtQuery from 'ee/explore/analytics_dashboards/graphql/get_agent_platform_credits_synced_at.query.graphql';

Vue.use(VueApollo);

describe('DapCreditsTooltip', () => {
  /** @type {import('helpers/vue_test_utils_helper').ExtendedWrapper} */
  let wrapper;

  useFakeDate('2026-11-05T12:00:00Z');

  const filters = { groups: ['gitlab-org'], projects: ['gitlab-com/www'] };

  const response = (syncedAt) => ({
    data: {
      organization: {
        id: 'gid://gitlab/Organizations::Organization/1',
        analytics: { agentPlatformCreditsSyncedAt: syncedAt },
      },
    },
  });

  const findStatus = () => wrapper.findByTestId('credits-sync-status');

  const createWrapper = ({
    handler = jest.fn().mockResolvedValue(response(null)),
    props = {},
  } = {}) => {
    wrapper = shallowMountExtended(DapCreditsTooltip, {
      apolloProvider: createMockApollo([[getAgentPlatformCreditsSyncedAtQuery, handler]]),
      propsData: { description: 'Credits consumed.', filters, ...props },
      stubs: { GlSprintf, TimeAgoTooltip },
    });

    return handler;
  };

  describe('description', () => {
    const findDescription = () => wrapper.findByTestId('credits-tooltip-description');

    it('renders the description in its own element', () => {
      createWrapper();

      expect(findDescription().text()).toBe('Credits consumed.');
    });
  });

  it('queries the sync time for the selected groups and projects', async () => {
    const handler = createWrapper();
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith({
      groupFullPaths: ['gitlab-org'],
      projectFullPaths: ['gitlab-com/www'],
    });
  });

  it('renders nothing while loading', () => {
    createWrapper();

    expect(findStatus().exists()).toBe(false);
  });

  it('shows when credits last synced with the timeago component', async () => {
    createWrapper({ handler: jest.fn().mockResolvedValue(response('2026-11-05T09:00:00Z')) });
    await waitForPromises();

    expect(findStatus().text()).toBe('Credits last synced 3 hours ago.');
    expect(findStatus().findComponent(TimeAgoTooltip).props('time')).toBe('2026-11-05T09:00:00Z');
  });

  it('shows the empty state when credits have not synced yet', async () => {
    createWrapper();
    await waitForPromises();

    expect(findStatus().text()).toBe("Credits haven't synced yet for this scope.");
  });

  describe('when the query fails', () => {
    const error = new Error('boom');

    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException');
      createWrapper({ handler: jest.fn().mockRejectedValue(error) });
      await waitForPromises();
    });

    it('renders nothing', () => {
      expect(findStatus().exists()).toBe(false);
    });

    it('reports the error', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(
        expect.objectContaining({ message: expect.stringContaining('boom') }),
      );
    });
  });

  describe('without a scope', () => {
    it('does not query and renders nothing', async () => {
      const handler = createWrapper({ props: { filters: {} } });
      await waitForPromises();

      expect(handler).not.toHaveBeenCalled();
      expect(findStatus().exists()).toBe(false);
    });
  });
});
