import getDiffWithCommit from 'test_fixtures/merge_request_diffs/with_commit.json';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import CommitItem from '~/diffs/components/commit_item.vue';
import CommitAttribution from 'ee/commit/components/commit_attribution.vue';
import CommitSessionRow from 'ee/commit/components/commit_session_row.vue';

describe('CommitItem (EE)', () => {
  let wrapper;

  const { commit } = getDiffWithCommit;
  const sessions = { count: 1, nodes: [{ id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1' }] };

  const createComponent = ({ glFeatures = {}, commitProps = {}, showAttribution = true } = {}) => {
    wrapper = shallowMountExtended(CommitItem, {
      propsData: { commit: { ...commit, ...commitProps }, showAttribution },
      provide: { glFeatures },
    });
  };

  const findCommitter = () => wrapper.find('.committer');
  const findAttribution = () => wrapper.findComponent(CommitAttribution);
  const findSessionRow = () => wrapper.findComponent(CommitSessionRow);

  describe('when the commitAgentSessions flag is off', () => {
    beforeEach(() => {
      createComponent({ commitProps: { agent_sessions: sessions } });
    });

    it('renders the author line', () => {
      expect(findCommitter().text()).toContain('authored');
      expect(findAttribution().exists()).toBe(false);
      expect(findSessionRow().exists()).toBe(false);
    });
  });

  describe('when the commitAgentSessions flag is on', () => {
    beforeEach(() => {
      createComponent({
        glFeatures: { commitAgentSessions: true },
        commitProps: { agent_sessions: sessions },
      });
    });

    it('passes the git author and committer to the attribution', () => {
      expect(findAttribution().props()).toMatchObject({
        author: {
          name: commit.author_name,
          email: commit.author_email,
          date: commit.authored_date,
          webPath: commit.author.path,
          userId: commit.author.id,
        },
        committer: {
          name: commit.committer_name,
          email: commit.committer_email,
          date: commit.committed_date,
        },
      });
    });

    it('does not link the committer, as the REST data has no committer profile', () => {
      expect(findAttribution().props('committer')).not.toHaveProperty('webPath');
    });

    it("passes the commit's sessions to a separated session row", () => {
      expect(findSessionRow().props()).toMatchObject({
        sessions,
        commitSha: commit.id,
        separated: true,
        trackingLabel: 'merge_request_changes',
      });
    });
  });

  describe('when the commitAgentSessions flag is on but the parent does not opt in', () => {
    beforeEach(() => {
      createComponent({
        glFeatures: { commitAgentSessions: true },
        commitProps: { agent_sessions: sessions },
        showAttribution: false,
      });
    });

    it('renders the author line, as in the add context commits modal', () => {
      expect(findCommitter().text()).toContain('authored');
      expect(findAttribution().exists()).toBe(false);
      expect(findSessionRow().exists()).toBe(false);
    });
  });

  describe('when the commitAgentSessions flag is on and the commit has no sessions', () => {
    beforeEach(() => {
      createComponent({ glFeatures: { commitAgentSessions: true } });
    });

    it('still renders the attribution, and the session row gets no sessions', () => {
      expect(findAttribution().exists()).toBe(true);
      expect(findSessionRow().props('sessions')).toBeNull();
    });
  });
});
