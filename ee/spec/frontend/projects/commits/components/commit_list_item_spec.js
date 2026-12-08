import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import CommitListItem from '~/projects/commits/components/commit_list_item.vue';
import CommitAttribution from 'ee/commit/components/commit_attribution.vue';
import CommitSessionRow from 'ee/commit/components/commit_session_row.vue';
import { mockCommit } from 'jest/projects/commits/components/mock_data';

describe('CommitListItem (EE)', () => {
  let wrapper;

  const createComponent = ({ glFeatures = {} } = {}) => {
    wrapper = shallowMountExtended(CommitListItem, {
      propsData: { commit: mockCommit },
      provide: { glFeatures },
    });
  };

  const findAuthorLink = () => wrapper.findByTestId('commit-author-link');
  const findAttribution = () => wrapper.findComponent(CommitAttribution);
  const findSessionRow = () => wrapper.findComponent(CommitSessionRow);

  describe('when the commitAgentSessions flag is off', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the author line', () => {
      expect(findAuthorLink().exists()).toBe(true);
      expect(findAttribution().exists()).toBe(false);
      expect(findSessionRow().exists()).toBe(false);
    });
  });

  describe('when the commitAgentSessions flag is on', () => {
    beforeEach(() => {
      createComponent({ glFeatures: { commitAgentSessions: true } });
    });

    it('renders the attribution and session row in place of the author line', () => {
      expect(findAuthorLink().exists()).toBe(false);
      expect(findAttribution().exists()).toBe(true);
      expect(findSessionRow().exists()).toBe(true);
    });

    it('passes the commits list label, so session link clicks are tracked', () => {
      expect(findSessionRow().props('trackingLabel')).toBe('repository_commits');
    });

    it('passes the commit SHA, so the side panel can name the commit', () => {
      expect(findSessionRow().props('commitSha')).toBe(mockCommit.sha);
    });
  });
});
