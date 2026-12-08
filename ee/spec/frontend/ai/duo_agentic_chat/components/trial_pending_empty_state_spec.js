import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { refreshCurrentPage } from '~/lib/utils/url_utility';
import TrialPendingEmptyState from 'ee/ai/duo_agentic_chat/components/trial_pending_empty_state.vue';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  refreshCurrentPage: jest.fn(),
}));

describe('TrialPendingEmptyState', () => {
  let wrapper;

  const findHeading = () => wrapper.findByRole('heading', { name: 'Your trial is being set up' });
  const findEmptyStateText = () => wrapper.findByTestId('empty-state-text');
  const findRefreshButton = () => wrapper.findComponent(GlButton);

  beforeEach(() => {
    wrapper = shallowMountExtended(TrialPendingEmptyState);
  });

  it('renders the correct content', () => {
    expect(findHeading().exists()).toBe(true);
    expect(findEmptyStateText().text()).toBe(
      "This usually takes less than a minute. To use GitLab Duo, refresh the page. If your trial isn't ready yet, try again in a minute.",
    );
    expect(findRefreshButton().text()).toBe('Refresh page');
  });

  it('refreshes the page when the button is clicked', () => {
    findRefreshButton().vm.$emit('click');

    expect(refreshCurrentPage).toHaveBeenCalled();
  });

  it('gives the refresh button a static track id for the chat click catch-all', () => {
    expect(findRefreshButton().attributes('data-track-id')).toBe('trial-pending-refresh');
  });
});
