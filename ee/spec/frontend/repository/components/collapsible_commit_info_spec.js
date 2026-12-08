import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import CollapsibleCommitInfo from '~/repository/components/collapsible_commit_info.vue';
import CommitAttribution from 'ee/commit/components/commit_attribution.vue';
import CommitSessionRow from 'ee/commit/components/commit_session_row.vue';

describe('CollapsibleCommitInfo (EE)', () => {
  let wrapper;

  const commit = {
    sha: '1234567890abcdef',
    authorName: 'John Doe',
    authoredDate: '2023-06-01T12:00:00Z',
    committerName: 'Jane Smith',
    titleHtml: 'Initial commit',
    message: 'Commit message',
    descriptionHtml: '&#x000A;This is a commit description',
    webPath: '/commit/1234567890abcdef',
    author: {
      webPath: '/users/johndoe',
      avatarUrl: 'https://example.com/avatar.jpg',
      name: 'John Doe',
    },
  };

  const createComponent = async ({ glFeatures = {}, routeName = 'treePath' } = {}) => {
    wrapper = shallowMountExtended(CollapsibleCommitInfo, {
      propsData: { commit, historyUrl: '/project/history' },
      provide: { glFeatures },
      mocks: { $route: { name: routeName } },
    });
    wrapper.findComponentByTestId('text-expander').vm.$emit('click');
    await nextTick();
  };

  const findCommitterName = () => wrapper.findByText('John Doe');
  const findCommitterLine = () => wrapper.findByTestId('committer');
  const findAttribution = () => wrapper.findComponent(CommitAttribution);
  const findSessionRow = () => wrapper.findComponent(CommitSessionRow);

  describe('when the commitAgentSessions flag is off', () => {
    beforeEach(async () => {
      await createComponent();
    });

    it('renders the author line', () => {
      expect(findCommitterName().exists()).toBe(true);
      expect(findAttribution().exists()).toBe(false);
      expect(findSessionRow().exists()).toBe(false);
    });
  });

  describe('when the commitAgentSessions flag is on', () => {
    beforeEach(async () => {
      await createComponent({ glFeatures: { commitAgentSessions: true } });
    });

    it('renders the attribution and session row instead', () => {
      expect(findCommitterName().exists()).toBe(false);
      expect(findAttribution().exists()).toBe(true);
      expect(findSessionRow().exists()).toBe(true);
    });

    it.each`
      routeName     | label
      ${'treePath'} | ${'repository_tree'}
      ${'blobPath'} | ${'blob'}
    `('labels session clicks $label on the $routeName route', async ({ routeName, label }) => {
      await createComponent({ glFeatures: { commitAgentSessions: true }, routeName });

      expect(findSessionRow().props('trackingLabel')).toBe(label);
    });

    it('passes the commit SHA, so the side panel can name the commit', () => {
      expect(findSessionRow().props('commitSha')).toBe('1234567890abcdef');
    });

    it('wraps the line instead of truncating it, so the session row stays visible', () => {
      expect(findCommitterLine().classes()).not.toContain('gl-truncate');
    });

    it('shows the line in the subtle colour, like the desktop card', () => {
      expect(findCommitterLine().classes()).toContain('gl-text-subtle');
    });
  });
});
