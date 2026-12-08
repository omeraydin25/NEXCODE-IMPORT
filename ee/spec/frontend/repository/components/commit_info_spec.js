import { GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import CommitInfo from '~/repository/components/commit_info.vue';
import CommitAttribution from 'ee/commit/components/commit_attribution.vue';
import CommitSessionRow from 'ee/commit/components/commit_session_row.vue';

describe('CommitInfo (EE)', () => {
  let wrapper;

  const commit = {
    sha: '1234567890abcdef',
    title: 'Commit title',
    titleHtml: 'Commit title html',
    message: 'Commit message',
    authoredDate: '2019-01-01',
    authorName: 'Test authorName',
    committerName: 'Jane Smith',
    author: { name: 'Test name', avatarUrl: 'https://test.com', webPath: '/test' },
  };

  const createComponent = ({ glFeatures = {}, routeName = 'treePath' } = {}) => {
    wrapper = shallowMountExtended(CommitInfo, {
      propsData: { commit },
      provide: { glFeatures },
      mocks: { $route: { name: routeName } },
      stubs: { GlSprintf },
    });
  };

  const findUserLink = () => wrapper.findByText(commit.author.name);
  const findAttribution = () => wrapper.findComponent(CommitAttribution);
  const findSessionRow = () => wrapper.findComponent(CommitSessionRow);

  describe('when the commitAgentSessions flag is off', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the author line', () => {
      expect(findUserLink().exists()).toBe(true);
      expect(findAttribution().exists()).toBe(false);
      expect(findSessionRow().exists()).toBe(false);
    });
  });

  describe('when the commitAgentSessions flag is on', () => {
    beforeEach(() => {
      createComponent({ glFeatures: { commitAgentSessions: true } });
    });

    it('renders the attribution and session row instead', () => {
      expect(findUserLink().exists()).toBe(false);
      expect(findAttribution().exists()).toBe(true);
      expect(findSessionRow().exists()).toBe(true);
    });

    it.each`
      routeName     | label
      ${'treePath'} | ${'repository_tree'}
      ${'blobPath'} | ${'blob'}
    `('labels session clicks $label on the $routeName route', ({ routeName, label }) => {
      createComponent({ glFeatures: { commitAgentSessions: true }, routeName });

      expect(findSessionRow().props('trackingLabel')).toBe(label);
    });

    it('passes the commit SHA, so the side panel can name the commit', () => {
      expect(findSessionRow().props('commitSha')).toBe(commit.sha);
    });

    it('wraps the line instead of truncating it, so the session row stays visible', () => {
      expect(wrapper.findByTestId('committer').classes()).not.toContain('gl-truncate');
    });
  });
});
