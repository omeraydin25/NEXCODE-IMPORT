import { GlIcon, GlSkeletonLoader, GlTruncate } from '@gitlab/ui';
import defaultAvatarUrl from 'images/no_avatar.png';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import CommitAttribution, { LAYOUT_STACKED } from 'ee/commit/components/commit_attribution.vue';
import CommitPopoverContent from 'ee/commit/components/commit_popover_content.vue';
import CommitSessionRow from 'ee/commit/components/commit_session_row.vue';

const commit = {
  title: 'Add the hello world script',
  shortId: 'a94a7ed9',
  webPath: '/acme/frontend/-/commit/a94a7ed9',
  authorName: 'Duo Developer',
  authorEmail: 'duo@example.com',
  authorGravatar: 'https://example.com/gravatar.png',
  authoredDate: '2026-07-01T10:00:00Z',
  author: {
    avatarUrl: 'https://example.com/duo.png',
    webPath: '/duo-developer',
    bot: true,
  },
  committerName: 'Jane Doe',
  committerEmail: 'jane@example.com',
  committedDate: '2026-07-02T10:00:00Z',
  agentSessions: { count: 1, nodes: [{ id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1' }] },
};

describe('CommitPopoverContent', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(CommitPopoverContent, {
      propsData: { commit, projectPath: 'acme/frontend', ...props },
    });
  };

  const findIcon = () => wrapper.findComponent(GlIcon);
  const findSkeletons = () => wrapper.findAllComponents(GlSkeletonLoader);
  const findTitleLink = () => wrapper.findByTestId('commit-title-link');
  const findReference = () => wrapper.findByTestId('commit-reference');
  const findSha = () => wrapper.findByTestId('commit-short-sha');
  const findAttribution = () => wrapper.findComponent(CommitAttribution);
  const findSessionRow = () => wrapper.findComponent(CommitSessionRow);

  describe('when loaded', () => {
    beforeEach(() => {
      createComponent({ trackingLabel: 'commit_reference' });
    });

    it('links the title to the commit', () => {
      expect(findTitleLink().attributes('href')).toBe(commit.webPath);
      expect(findTitleLink().findComponent(GlTruncate).props('text')).toBe(commit.title);
    });

    it('shows the project path and short SHA', () => {
      expect(findReference().findComponent(GlTruncate).props('text')).toBe('acme/frontend');
      expect(findReference().text()).toMatch(/@\s*a94a7ed9/);
    });

    it('shows the short SHA in bold', () => {
      expect(findSha().classes()).toContain('gl-font-bold');
    });

    it('shows the author with their avatar and the committer, stacked', () => {
      expect(findAttribution().props()).toEqual({
        layout: LAYOUT_STACKED,
        author: {
          name: 'Duo Developer',
          email: 'duo@example.com',
          date: commit.authoredDate,
          avatarUrl: commit.author.avatarUrl,
          webPath: undefined,
          userId: null,
        },
        committer: { name: 'Jane Doe', email: 'jane@example.com', date: commit.committedDate },
      });
    });

    it('does not link a human author to their profile', () => {
      createComponent({ commit: { ...commit, author: { ...commit.author, bot: false } } });

      expect(findAttribution().props('author').webPath).toBeUndefined();
    });

    it.each`
      case                                          | author           | authorGravatar           | avatarUrl
      ${'a GitLab user'}                            | ${commit.author} | ${commit.authorGravatar} | ${commit.author.avatarUrl}
      ${'someone without a GitLab account'}         | ${null}          | ${commit.authorGravatar} | ${commit.authorGravatar}
      ${'someone without an account or a Gravatar'} | ${null}          | ${null}                  | ${defaultAvatarUrl}
    `('shows the avatar of $case', ({ author, authorGravatar, avatarUrl }) => {
      createComponent({ commit: { ...commit, author, authorGravatar } });

      expect(findAttribution().props('author').avatarUrl).toBe(avatarUrl);
    });

    it('passes the sessions, commit and tracking label to the session row', () => {
      expect(findSessionRow().props()).toMatchObject({
        sessions: commit.agentSessions,
        commitSha: commit.shortId,
        trackingLabel: 'commit_reference',
        separated: false,
      });
    });

    it('renders no skeletons', () => {
      expect(findSkeletons()).toHaveLength(0);
    });
  });

  describe('when the project path is hidden', () => {
    beforeEach(() => {
      createComponent({ showProjectPath: false });
    });

    it('shows only the short SHA', () => {
      expect(findReference().findComponent(GlTruncate).exists()).toBe(false);
      expect(findReference().text()).toBe('a94a7ed9');
    });

    it('shows the short SHA in regular weight', () => {
      expect(findSha().classes()).not.toContain('gl-font-bold');
    });
  });

  describe('when loading', () => {
    beforeEach(() => {
      createComponent({ commit: {}, loading: true });
    });

    it('keeps the commit icon', () => {
      expect(findIcon().props('name')).toBe('commit');
    });

    it('renders skeletons for the header and the author and committer rows', () => {
      expect(findSkeletons()).toHaveLength(2);
    });

    it('renders no commit details', () => {
      expect(findTitleLink().exists()).toBe(false);
      expect(findAttribution().exists()).toBe(false);
      expect(findSessionRow().exists()).toBe(false);
    });
  });
});
